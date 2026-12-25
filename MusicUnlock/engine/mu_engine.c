/* MusicUnlock core engine: NCM / QMC(v1,v2) / KGM / KWM decoders in portable C.
 * Ported from the Python reference project music-geshizhuanhuan (MIT).
 * Only uses libc (no external dependencies). */

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <ctype.h>
#include <math.h>
#include <errno.h>
#include <sys/stat.h>
#ifdef __APPLE__
#include <sys/mman.h>
#include <fcntl.h>
#include <unistd.h>
#endif

#include "mu_engine.h"
#include "mu_aes.h"

/* ------------------------------------------------------------------ */
/* small helpers                                                      */
/* ------------------------------------------------------------------ */

static uint32_t rd_le32(const uint8_t *p) {
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}
static uint32_t rd_be32(const uint8_t *p) {
    return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) | ((uint32_t)p[2] << 8) | (uint32_t)p[3];
}
static uint64_t rd_be64(const uint8_t *p) {
    return ((uint64_t)rd_be32(p) << 32) | (uint64_t)rd_be32(p + 4);
}
static void wr_be64(uint8_t *p, uint64_t v) {
    for (int i = 7; i >= 0; i--) { p[i] = (uint8_t)(v & 0xff); v >>= 8; }
}

static int ends_with(const uint8_t *buf, size_t len, const char *suffix, size_t slen) {
    if (len < slen) return 0;
    return memcmp(buf + len - slen, suffix, slen) == 0;
}

static void set_err(mu_result *r, const char *fmt, const char *a) {
    if (!r) return;
    if (a) snprintf(r->error, sizeof(r->error), fmt, a);
    else snprintf(r->error, sizeof(r->error), "%s", fmt);
}

/* base64 decode. returns decoded length, or -1 on invalid input. */
static long b64_decode(const uint8_t *in, size_t inlen, uint8_t *out, size_t outcap) {
    static int8_t tbl[256];
    static int ready = 0;
    if (!ready) {
        for (int i = 0; i < 256; i++) tbl[i] = -1;
        const char *A = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
        for (int i = 0; i < 64; i++) tbl[(unsigned char)A[i]] = (int8_t)i;
        ready = 1;
    }
    size_t o = 0;
    int acc = 0, bits = 0;
    int pad = 0;
    for (size_t i = 0; i < inlen; i++) {
        unsigned char c = in[i];
        if (c == '=') { pad++; continue; }
        if (pad) return -1; /* data after padding */
        int v = tbl[c];
        if (v < 0) return -1;
        acc = (acc << 6) | v;
        bits += 6;
        if (bits >= 8) {
            bits -= 8;
            if (o >= outcap) return -1;
            out[o++] = (uint8_t)((acc >> bits) & 0xff);
        }
    }
    return (long)o;
}

static int is_b64_text(const uint8_t *s, size_t len) {
    if (len == 0) return 0;
    for (size_t i = 0; i < len; i++) {
        unsigned char c = s[i];
        if (!(isalnum(c) || c == '+' || c == '/' || c == '=')) return 0;
    }
    return 1;
}

/* ------------------------------------------------------------------ */
/* sniffing                                                           */
/* ------------------------------------------------------------------ */

const char *mu_sniff_container(const unsigned char *head, size_t len) {
    if (len >= 4 && memcmp(head, "fLaC", 4) == 0) return "flac";
    if (len >= 4 && memcmp(head, "OggS", 4) == 0) return "ogg";
    if (len >= 3 && memcmp(head, "ID3", 3) == 0) return "mp3";
    if (len >= 12 && memcmp(head, "RIFF", 4) == 0) {
        if (memcmp(head + 8, "WAVE", 4) == 0) return "wav";
    }
    if (len >= 8 && memcmp(head + 4, "ftyp", 4) == 0) return "m4a";
    if (len >= 2 && head[0] == 0xFF && (head[1] & 0xE0) == 0xE0) return "mp3";
    return "bin";
}

/* ------------------------------------------------------------------ */
/* Tencent TEA (tweaked CBC)                                          */
/* ------------------------------------------------------------------ */

static uint32_t tea_mix(uint32_t v, uint32_t s, uint32_t k1, uint32_t k2) {
    return ((v << 4) + k1) ^ ((v >> 5) + k2) ^ (s + v);
}

static uint64_t tea_decrypt_block(uint64_t block, const uint32_t k[4]) {
    uint32_t hi = (uint32_t)(block >> 32);
    uint32_t lo = (uint32_t)block;
    uint32_t s = 0x9E3779B9u * 16u;
    for (int i = 0; i < 16; i++) {
        lo -= tea_mix(hi, s, k[2], k[3]);
        hi -= tea_mix(lo, s, k[0], k[1]);
        s -= 0x9E3779B9u;
    }
    return ((uint64_t)hi << 32) | (uint64_t)lo;
}

/* returns malloc'ed plaintext, or NULL. */
static uint8_t *tea_cbc_decrypt(const uint8_t *cipher, size_t clen, const uint8_t key16[16], size_t *outlen) {
    if (clen < 10 || (clen % 8) != 0) return NULL;
    uint32_t k[4];
    for (int i = 0; i < 4; i++) k[i] = rd_be32(key16 + i * 4);
    uint8_t *plain = (uint8_t *)malloc(clen);
    if (!plain) return NULL;
    uint64_t iv_prev = 0, iv_cur = 0;
    for (size_t i = 0; i < clen; i += 8) {
        uint64_t block = rd_be64(cipher + i);
        uint64_t mixed = block ^ iv_cur;
        uint64_t next_iv = tea_decrypt_block(mixed, k);
        uint64_t chunk = next_iv ^ iv_prev;
        wr_be64(plain + i, chunk);
        iv_prev = block;
        iv_cur = next_iv;
    }
    size_t body_end = clen - 7;
    for (size_t i = body_end; i < clen; i++) {
        if (plain[i] != 0) { free(plain); return NULL; }
    }
    size_t pad = plain[0] & 7;
    size_t body_start = 1 + pad + 2;
    if (body_start > body_end) { free(plain); return NULL; }
    size_t n = body_end - body_start;
    uint8_t *res = (uint8_t *)malloc(n ? n : 1);
    if (!res) { free(plain); return NULL; }
    if (n) memcpy(res, plain + body_start, n);
    free(plain);
    *outlen = n;
    return res;
}

/* ------------------------------------------------------------------ */
/* QMC v1 static transform                                            */
/* ------------------------------------------------------------------ */

static void xor_keystream(uint8_t *data, size_t len, const uint8_t *key, size_t klen, size_t phase) {
    for (size_t i = 0; i < len; i++) data[i] ^= key[(phase + i) % klen];
}

static void qmc1_transform(uint8_t *data, size_t len, const uint8_t key[128], size_t offset_start) {
    size_t pos = offset_start, i = 0;
    while (i < len) {
        size_t take, phase;
        if (pos <= 0x7FFF) {
            take = 0x8000 - pos;
            if (take > len - i) take = len - i;
            phase = pos % 128;
        } else {
            size_t r = pos % 0x7FFF;
            take = 0x7FFF - r;
            if (take > len - i) take = len - i;
            phase = r % 128;
        }
        xor_keystream(data + i, take, key, 128, phase);
        i += take;
        pos += take;
    }
}

/* ------------------------------------------------------------------ */
/* EKey -> master key                                                 */
/* ------------------------------------------------------------------ */

static const uint8_t EKEY_V2_PREFIX[24] = "UVFNdXNpYyBFbmNWMixLZXk6";
static const uint8_t EKEY_V2_KEY1[16] = {
    0x33,0x38,0x36,0x5A,0x4A,0x59,0x21,0x40,0x23,0x2A,0x24,0x25,0x5E,0x26,0x29,0x28
};
static const uint8_t EKEY_V2_KEY2[16] = {
    0x2A,0x2A,0x23,0x21,0x28,0x23,0x24,0x25,0x26,0x5E,0x61,0x31,0x63,0x5A,0x2C,0x54
};

static void simple_key_8(uint8_t out[8]) {
    for (int i = 0; i < 8; i++) {
        float v = (float)i * 0.1f;      /* f32(i * f32(0.1)) */
        float a = 106.0f + v;           /* f32(106.0 + v) */
        float t = fabsf(tanf(a));
        float q = t * 100.0f;           /* f32(f32(value) * 100.0) */
        int n = (int)q;
        if (n < 0) n = 0;
        if (n > 255) n = 255;
        out[i] = (uint8_t)n;
    }
}

/* returns malloc'ed master key or NULL. */
static uint8_t *ekey_v1(const uint8_t *ekey, size_t eklen, size_t *outlen) {
    /* EKey base64 length can be ~2x master key; cap generously. */
    size_t cap = eklen + 16;
    uint8_t *decoded = (uint8_t *)malloc(cap);
    if (!decoded) return NULL;
    long dl = b64_decode(ekey, eklen, decoded, cap);
    if (dl < 8) { free(decoded); return NULL; }
    size_t dlen = (size_t)dl;
    uint8_t header[8];
    memcpy(header, decoded, 8);
    uint8_t sk[8];
    simple_key_8(sk);
    uint8_t tea_key[16];
    for (int i = 0; i < 8; i++) {
        tea_key[i * 2] = sk[i];
        tea_key[i * 2 + 1] = header[i];
    }
    size_t plen = 0;
    uint8_t *plain = tea_cbc_decrypt(decoded + 8, dlen - 8, tea_key, &plen);
    free(decoded);
    if (!plain) return NULL;
    uint8_t *master = (uint8_t *)malloc(8 + plen);
    if (!master) { free(plain); return NULL; }
    memcpy(master, header, 8);
    if (plen) memcpy(master + 8, plain, plen);
    free(plain);
    *outlen = 8 + plen;
    return master;
}

static uint8_t *derive_master_key(const uint8_t *ekey, size_t eklen, size_t *outlen) {
    if (eklen >= 24 && memcmp(ekey, EKEY_V2_PREFIX, 24) == 0) {
        const uint8_t *b64 = ekey + 24;
        size_t b64len = eklen - 24;
        uint8_t *buf = (uint8_t *)malloc(b64len + 16);
        if (!buf) return NULL;
        long n = b64_decode(b64, b64len, buf, b64len + 16);
        if (n < 0) { free(buf); return NULL; }
        size_t l1 = 0, l2 = 0;
        uint8_t *p1 = tea_cbc_decrypt(buf, (size_t)n, EKEY_V2_KEY1, &l1);
        free(buf);
        if (!p1) return NULL;
        uint8_t *p2 = tea_cbc_decrypt(p1, l1, EKEY_V2_KEY2, &l2);
        free(p1);
        if (!p2) return NULL;
        /* truncate at first NUL */
        for (size_t i = 0; i < l2; i++) {
            if (p2[i] == 0) { l2 = i; break; }
        }
        uint8_t *master = ekey_v1(p2, l2, outlen);
        free(p2);
        return master;
    }
    return ekey_v1(ekey, eklen, outlen);
}

/* ------------------------------------------------------------------ */
/* QMC v2 stream ciphers                                              */
/* ------------------------------------------------------------------ */

static uint32_t qmc2_hash(const uint8_t *key, size_t n) {
    uint32_t h = 1;
    for (size_t i = 0; i < n; i++) {
        uint8_t v = key[i];
        if (v == 0) continue;
        uint32_t nxt = (uint32_t)((uint64_t)h * (uint64_t)v);
        if (nxt == 0 || nxt <= h) break;
        h = nxt;
    }
    return h;
}

static long long segment_key(size_t seg_id, uint32_t seed, double h) {
    if (seed == 0) return 0;
    uint64_t denom = (uint64_t)(seg_id + 1) * (uint64_t)seed;
    return (long long)(h / (double)denom * 100.0);
}

typedef struct {
    uint8_t *key;
    size_t n;
    uint8_t *state;
    double hash;
    uint8_t stream[5632];
} rc4_stream_t;

static int rc4_init(rc4_stream_t *s, const uint8_t *key, size_t n) {
    memset(s, 0, sizeof(*s));
    s->key = (uint8_t *)malloc(n);
    s->state = (uint8_t *)malloc(n);
    if (!s->key || !s->state) { free(s->key); free(s->state); return -1; }
    memcpy(s->key, key, n);
    s->n = n;
    for (size_t i = 0; i < n; i++) s->state[i] = (uint8_t)(i & 0xff);
    size_t j = 0;
    for (size_t i = 0; i < n; i++) {
        j = (j + s->state[i] + s->key[i % n]) % n;
        uint8_t t = s->state[i]; s->state[i] = s->state[j]; s->state[j] = t;
    }
    s->hash = (double)qmc2_hash(key, n);
    size_t ii = 0, jj = 0;
    for (size_t k = 0; k < 5632; k++) {
        ii = (ii + 1) % n;
        jj = (jj + s->state[ii]) % n;
        uint8_t t = s->state[ii]; s->state[ii] = s->state[jj]; s->state[jj] = t;
        s->stream[k] = s->state[(s->state[ii] + s->state[jj]) % n];
    }
    return 0;
}

static void rc4_free(rc4_stream_t *s) { free(s->key); free(s->state); }

static void rc4_decrypt(rc4_stream_t *s, uint8_t *data, size_t total, size_t offset) {
    size_t n = s->n;
    size_t pos = offset, start = 0;
    if (pos < 0x80) {
        size_t take = 0x80 - pos;
        if (take > total) take = total;
        for (size_t j = 0; j < take; j++) {
            size_t p = pos + j;
            long long sk = segment_key(p, s->key[p % n], s->hash);
            data[j] ^= s->key[(size_t)sk % n];
        }
        start += take;
        pos += take;
    }
    while (start < total) {
        size_t seg_id = pos / 0x1400;
        size_t block_off = pos % 0x1400;
        uint32_t seed = s->key[seg_id % n];
        size_t skip = (size_t)((unsigned long long)segment_key(seg_id, seed, s->hash) & 0x1FFULL);
        size_t take = 0x1400 - block_off;
        if (take > total - start) take = total - start;
        xor_keystream(data + start, take, s->stream + skip + block_off, 5632, 0);
        start += take;
        pos += take;
    }
}

static uint8_t *compress_key(const uint8_t *long_key, size_t n, uint8_t out[128]) {
    if (n == 0) return NULL;
    for (size_t i = 0; i < 128; i++) {
        size_t idx = (i * i + 71214) % n;
        unsigned shift = (unsigned)((idx + 4) % 8);
        uint8_t v = long_key[idx];
        out[i] = (uint8_t)(((v << shift) | (v >> shift)) & 0xff);
    }
    return out;
}

/* decrypt buffer of master key (map if <=300 bytes, rc4 otherwise) */
static int qmc2_decrypt_buffer(const uint8_t *master, size_t mlen, uint8_t *buf, size_t len) {
    if (mlen == 0) return -1;
    if (mlen <= 300) {
        uint8_t key[128];
        compress_key(master, mlen, key);
        qmc1_transform(buf, len, key, 0);
        return 0;
    }
    rc4_stream_t s;
    if (rc4_init(&s, master, mlen) != 0) return -1;
    rc4_decrypt(&s, buf, len, 0);
    rc4_free(&s);
    return 0;
}

/* ------------------------------------------------------------------ */
/* NCM                                                                */
/* ------------------------------------------------------------------ */

static const uint8_t NCM_MAGIC[8] = { 'C','T','E','N','F','D','A','M' };
static const uint8_t NCM_CORE_KEY[16] = "hzHRAmso5kInbaxW";
static const uint8_t NCM_META_KEY[16] = { '#','1','4','l','j','k','_','!','\\',']','&','0','U','<','\'','(' };
static const char NCM_META_PREFIX[] = "163 key(Don't modify):";

static void ncm_stream_bytes(const uint8_t *key, size_t klen, uint8_t box[256]) {
    uint8_t sbox[256];
    for (int i = 0; i < 256; i++) sbox[i] = (uint8_t)i;
    uint8_t j = 0;
    for (int i = 0; i < 256; i++) {
        j = (uint8_t)(j + sbox[i] + key[i % klen]);
        uint8_t t = sbox[i]; sbox[i] = sbox[j]; sbox[j] = t;
    }
    for (int i = 0; i < 256; i++) {
        box[i] = sbox[(sbox[i] + sbox[(i + sbox[i]) & 0xff]) & 0xff];
    }
}

static void ncm_decrypt_audio(uint8_t *data, size_t len, const uint8_t box[256]) {
    for (size_t i = 0; i < len; i++) data[i] ^= box[(i + 1) % 256];
}

/* strip PKCS7 padding in place; returns new length or -1 */
static long pkcs7_unpad(const uint8_t *buf, size_t len) {
    if (len == 0 || (len % 16) != 0) return -1;
    uint8_t p = buf[len - 1];
    if (p < 1 || p > 16 || p > len) return -1;
    for (size_t i = len - p; i < len; i++) {
        if (buf[i] != p) return -1;
    }
    return (long)(len - p);
}

/* find a JSON string field value: returns malloc'ed value or NULL */
static char *json_get_string(const char *json, const char *key) {
    if (!json) return NULL;
    char pat[128];
    snprintf(pat, sizeof(pat), "\"%s\"", key);
    const char *p = strstr(json, pat);
    if (!p) return NULL;
    p += strlen(pat);
    while (*p == ' ' || *p == '\t' || *p == '\n' || *p == '\r' || *p == ':') p++;
    if (*p != '"') return NULL;
    p++;
    size_t cap = 256, n = 0;
    char *out = (char *)malloc(cap);
    if (!out) return NULL;
    while (*p && *p != '"') {
        if (*p == '\\' && p[1]) {
            p++;
            char c = *p;
            if (c == 'n') c = '\n';
            else if (c == 't') c = '\t';
            if (n + 2 >= cap) { cap *= 2; out = (char *)realloc(out, cap); if (!out) return NULL; }
            out[n++] = c;
            p++;
        } else {
            if (n + 2 >= cap) { cap *= 2; out = (char *)realloc(out, cap); if (!out) return NULL; }
            out[n++] = *p++;
        }
    }
    out[n] = 0;
    return out;
}

static int decode_ncm(const uint8_t *data, size_t len, mu_result *out) {
    if (len < 0x2C || memcmp(data, NCM_MAGIC, 8) != 0) {
        set_err(out, "不是合法的 NCM 文件", NULL);
        return MU_ERR_FORMAT;
    }
    size_t pos = 10;
    uint32_t key_len = rd_le32(data + pos);
    pos += 4;
    if (pos + key_len > len || key_len == 0 || (key_len % 16) != 0) {
        set_err(out, "NCM 密钥区损坏", NULL);
        return MU_ERR_FORMAT;
    }
    uint8_t *key_blob = (uint8_t *)malloc(key_len);
    if (!key_blob) return MU_ERR_GENERIC;
    for (uint32_t i = 0; i < key_len; i++) key_blob[i] = data[pos + i] ^ 0x64;
    pos += key_len;
    if (mu_aes128_ecb_decrypt(NCM_CORE_KEY, key_blob, key_len) != 0) {
        free(key_blob);
        set_err(out, "NCM 密钥区解密失败", NULL);
        return MU_ERR_FORMAT;
    }
    long kplain_len = pkcs7_unpad(key_blob, key_len);
    if (kplain_len < 17) {
        free(key_blob);
        set_err(out, "NCM 密钥区解密失败", NULL);
        return MU_ERR_FORMAT;
    }
    const uint8_t *rc4_key = key_blob + 17;
    size_t rc4_key_len = (size_t)kplain_len - 17;

    if (pos + 4 > len) { free(key_blob); set_err(out, "NCM 元数据区损坏", NULL); return MU_ERR_FORMAT; }
    uint32_t meta_len = rd_le32(data + pos);
    pos += 4;
    if (meta_len) {
        if (pos + meta_len > len) { free(key_blob); set_err(out, "NCM 元数据区损坏", NULL); return MU_ERR_FORMAT; }
        static const size_t psize = sizeof(NCM_META_PREFIX) - 1;
        uint8_t *meta_xor = (uint8_t *)malloc(meta_len);
        if (meta_xor) {
            for (size_t i = 0; i < meta_len; i++) meta_xor[i] = data[pos + i] ^ 0x63;
            if (meta_len > psize && memcmp(meta_xor, NCM_META_PREFIX, psize) == 0) {
                /* base64 then AES then JSON */
                size_t b64len = meta_len - psize;
                uint8_t *tmp = (uint8_t *)malloc(b64len + 16);
                if (tmp) {
                    long n = b64_decode(meta_xor + psize, b64len, tmp, b64len + 16);
                    if (n > 0 && mu_aes128_ecb_decrypt(NCM_META_KEY, tmp, (size_t)n) == 0) {
                        long plen = pkcs7_unpad(tmp, (size_t)n);
                        if (plen > 6 && memcmp(tmp, "music:", 6) == 0) {
                            char *json = (char *)malloc((size_t)plen - 6 + 1);
                            if (json) {
                                memcpy(json, tmp + 6, (size_t)plen - 6);
                                json[(size_t)plen - 6] = 0;
                                out->meta_json = json;
                            }
                        }
                    }
                    free(tmp);
                }
            }
            free(meta_xor);
        }
        pos += meta_len;
    }

    pos += 5;
    if (pos + 8 <= len) {
        uint32_t image_space = rd_le32(data + pos);
        pos += 4;
        uint32_t image_size = rd_le32(data + pos);
        pos += 4;
        if (image_size && pos + image_size <= len) {
            out->cover = (uint8_t *)malloc(image_size);
            if (out->cover) {
                memcpy(out->cover, data + pos, image_size);
                out->cover_len = image_size;
            }
        }
        if (pos + (size_t)image_space <= len) pos += image_space;
        else pos = len;
    }
    if (pos > len) pos = len;

    size_t audio_len = len - pos;
    uint8_t *audio = (uint8_t *)malloc(audio_len ? audio_len : 1);
    if (!audio) { free(key_blob); return MU_ERR_GENERIC; }
    if (audio_len) memcpy(audio, data + pos, audio_len);
    uint8_t box[256];
    ncm_stream_bytes(rc4_key, rc4_key_len, box);
    ncm_decrypt_audio(audio, audio_len, box);
    free(key_blob);

    out->payload = audio;
    out->payload_len = audio_len;

    char *fmt = json_get_string(out->meta_json, "format");
    if (fmt) {
        const char *sniffed = mu_sniff_container(audio, audio_len < 64 ? audio_len : 64);
        if (strcmp(fmt, "mp3") == 0 || strcmp(fmt, "flac") == 0 || strcmp(fmt, "m4a") == 0 ||
            strcmp(fmt, "wav") == 0 || strcmp(fmt, "ogg") == 0) {
            snprintf(out->container, sizeof(out->container), "%s", fmt);
        } else {
            snprintf(out->container, sizeof(out->container), "%s", strcmp(sniffed, "bin") == 0 ? "mp3" : sniffed);
        }
        free(fmt);
    } else {
        const char *sniffed = mu_sniff_container(audio, audio_len < 64 ? audio_len : 64);
        snprintf(out->container, sizeof(out->container), "%s", strcmp(sniffed, "bin") == 0 ? "mp3" : sniffed);
    }
    snprintf(out->source, sizeof(out->source), "ncm");
    return MU_OK;
}

/* ------------------------------------------------------------------ */
/* QMC footer parsing                                                 */
/* ------------------------------------------------------------------ */

#define PF_NONE        1
#define PF_FORMAT     -2
#define PF_UNSUPPORTED -4

typedef struct {
    size_t size;
    char ekey[0x800];
    int has_ekey;
    char kind[16];
    char resource_id[32];
    char mid[160];
    char media_filename[256];
} footer_t;

static int split3(const uint8_t *s, size_t len, char *p0, size_t c0, char *p1, size_t c1, char *p2, size_t c2) {
    size_t c = 0, start = 0;
    for (size_t i = 0; i <= len; i++) {
        if (i == len || s[i] == ',') {
            const uint8_t *f = s + start;
            size_t fl = i - start;
            if (c == 0) { if (fl >= c0) return -1; memcpy(p0, f, fl); p0[fl] = 0; }
            else if (c == 1) { if (fl >= c1) return -1; memcpy(p1, f, fl); p1[fl] = 0; }
            else if (c == 2) { if (fl >= c2) return -1; memcpy(p2, f, fl); p2[fl] = 0; }
            else return -1;
            c++;
            start = i + 1;
        }
    }
    return c == 3 ? 0 : -1;
}

static int all_digits(const char *s) {
    if (!*s) return 0;
    for (const char *p = s; *p; p++) if (!isdigit((unsigned char)*p)) return 0;
    return 1;
}

static void read_utf16le(const uint8_t *data, size_t len, char *out, size_t outcap) {
    size_t o = 0;
    for (size_t i = 0; i + 1 < len; i += 2) {
        uint8_t lo = data[i], hi = data[i + 1];
        if (lo == 0 && hi == 0) break;
        if (hi == 0 && lo > 0 && lo < 128) {
            if (o + 1 >= outcap) break;
            out[o++] = (char)lo;
        } else break;
    }
    out[o] = 0;
}

static int parse_footer(const uint8_t *tail, size_t tlen, footer_t *f) {
    memset(f, 0, sizeof(*f));
    if (tlen < 8) return PF_NONE;

    if (ends_with(tail, tlen, "STag", 4)) {
        const uint8_t *payload = tail;
        size_t plen_avail = tlen - 8;
        uint32_t payload_len = rd_be32(tail + tlen - 8);
        if (payload_len > plen_avail) return PF_FORMAT;
        const uint8_t *csv = payload + plen_avail - payload_len;
        char a[64], b[64], c[512];
        if (split3(csv, payload_len, a, sizeof(a), b, sizeof(b), c, sizeof(c)) != 0) return PF_FORMAT;
        if (strcmp(b, "2") != 0 || !all_digits(a)) return PF_FORMAT;
        f->size = (size_t)payload_len + 8;
        f->has_ekey = 0;
        snprintf(f->kind, sizeof(f->kind), "STag");
        snprintf(f->resource_id, sizeof(f->resource_id), "%s", a);
        snprintf(f->mid, sizeof(f->mid), "%s", c);
        return MU_OK;
    }

    if (ends_with(tail, tlen, "QTag", 4)) {
        size_t plen_avail = tlen - 8;
        uint32_t payload_len = rd_be32(tail + tlen - 8);
        if (payload_len > plen_avail) return PF_FORMAT;
        const uint8_t *csv = tail + plen_avail - payload_len;
        /* split manually because ekey may be longer than 512 */
        size_t c1 = 0, c2 = 0;
        for (size_t i = 0; i < payload_len; i++) {
            if (csv[i] == ',') { if (c1 == 0) c1 = i; else if (c2 == 0) c2 = i; else return PF_FORMAT; }
        }
        if (c1 == 0 || c2 == 0) return PF_FORMAT;
        size_t ekey_len = c1;
        if (ekey_len >= sizeof(f->ekey)) return PF_FORMAT;
        memcpy(f->ekey, csv, ekey_len);
        f->ekey[ekey_len] = 0;
        if (!is_b64_text((const uint8_t *)f->ekey, ekey_len)) return PF_FORMAT;
        char res[64], last[64];
        size_t rlen = c2 - c1 - 1, llen = payload_len - c2 - 1;
        if (rlen >= sizeof(res) || llen >= sizeof(last)) return PF_FORMAT;
        memcpy(res, csv + c1 + 1, rlen); res[rlen] = 0;
        memcpy(last, csv + c2 + 1, llen); last[llen] = 0;
        if (strcmp(last, "2") != 0 || !all_digits(res)) return PF_FORMAT;
        f->has_ekey = 1;
        f->size = payload_len + 8;
        snprintf(f->kind, sizeof(f->kind), "QTag");
        snprintf(f->resource_id, sizeof(f->resource_id), "%s", res);
        return MU_OK;
    }

    if (ends_with(tail, tlen, "musicex\x00", 8)) {
        if (tlen - 8 < 4) return PF_FORMAT;
        const uint8_t *payload = tail;
        size_t plen = tlen - 8;
        uint32_t version = rd_le32(tail + tlen - 12);
        if (version != 1) return PF_UNSUPPORTED;
        if (plen < 4 + 4) return PF_FORMAT;
        const uint8_t *data = payload; /* [data][version] */
        size_t data_len = plen - 4;
        if (data_len < 4) return PF_FORMAT;
        uint32_t payload_len = rd_le32(data + data_len - 4);
        if (payload_len != 0xC0) return PF_FORMAT;
        const uint8_t *inner_src = data;
        size_t inner_src_len = data_len - 4;
        if (inner_src_len < (size_t)(payload_len - 0x10)) return PF_FORMAT;
        const uint8_t *inner = inner_src + inner_src_len - (payload_len - 0x10);
        read_utf16le(inner + 12, 60, f->mid, sizeof(f->mid));
        read_utf16le(inner + 12 + 60, 100, f->media_filename, sizeof(f->media_filename));
        f->has_ekey = 0;
        f->size = 0xC0 + 12;
        snprintf(f->kind, sizeof(f->kind), "MusicEx");
        return MU_OK;
    }

    /* PcV1Legacy */
    uint32_t payload_len = rd_le32(tail + tlen - 4);
    if (payload_len > 0x500) return PF_NONE;
    size_t plen_avail = tlen - 4;
    if (payload_len > plen_avail) return PF_FORMAT;
    const uint8_t *ek = tail + plen_avail - payload_len;
    size_t eklen = payload_len;
    for (size_t i = 0; i < eklen; i++) {
        if (ek[i] == 0) { eklen = i; break; }
    }
    if (eklen >= sizeof(f->ekey)) return PF_FORMAT;
    if (!is_b64_text(ek, eklen)) return PF_FORMAT;
    memcpy(f->ekey, ek, eklen);
    f->ekey[eklen] = 0;
    f->has_ekey = 1;
    f->size = payload_len + 4;
    snprintf(f->kind, sizeof(f->kind), "PcV1Legacy");
    return MU_OK;
}

/* ------------------------------------------------------------------ */
/* QMC decoder                                                        */
/* ------------------------------------------------------------------ */

static const uint8_t QMC_V1_STATIC_KEY[128] = {
    0xC3,0x4A,0xD6,0xCA,0x90,0x67,0xF7,0x52,0xD8,0xA1,0x66,0x62,0x9F,0x5B,0x09,0x00,
    0xC3,0x5E,0x95,0x23,0x9F,0x13,0x11,0x7E,0xD8,0x92,0x3F,0xBC,0x90,0xBB,0x74,0x0E,
    0xC3,0x47,0x74,0x3D,0x90,0xAA,0x3F,0x51,0xD8,0xF4,0x11,0x84,0x9F,0xDE,0x95,0x1D,
    0xC3,0xC6,0x09,0xD5,0x9F,0xFA,0x66,0xF9,0xD8,0xF0,0xF7,0xA0,0x90,0xA1,0xD6,0xF3,
    0xC3,0xF3,0xD6,0xA1,0x90,0xA0,0xF7,0xF0,0xD8,0xF9,0x66,0xFA,0x9F,0xD5,0x09,0xC6,
    0xC3,0x1D,0x95,0xDE,0x9F,0x84,0x11,0xF4,0xD8,0x51,0x3F,0xAA,0x90,0x3D,0x74,0x47,
    0xC3,0x0E,0x74,0xBB,0x90,0xBC,0x3F,0x92,0xD8,0x7E,0x11,0x13,0x9F,0x23,0x95,0x5E,
    0xC3,0x00,0x09,0x5B,0x9F,0x62,0x66,0xA1,0xD8,0x52,0xF7,0x67,0x90,0xCA,0xD6,0x4A
};

static const char *V1_EXTS[] = {
    ".tkm", ".bkcmp3", ".bkcm4a", ".bkcflac", ".bkcwav", ".bkcape", ".bkcogg", ".bkcwma",
    ".666c6163", ".6d7033", ".6f6767", ".6d3461", ".776176", NULL
};
static const char *V2_EXTS[] = {
    ".mflac", ".mflac0", ".mgg", ".mgg0", ".mgg1", ".mggl", ".mmp4",
    ".qmcflac", ".qmcogg", ".qmc0", ".qmc2", ".qmc3", ".qmc4", ".qmc6", ".qmc8", NULL
};

static int ext_in_list(const char *ext, const char **list) {
    for (int i = 0; list[i]; i++) if (strcmp(ext, list[i]) == 0) return 1;
    return 0;
}

static void lower_ext(const char *path, char *out, size_t outcap) {
    const char *slash = strrchr(path, '/');
    const char *base = slash ? slash + 1 : path;
    const char *dot = strrchr(base, '.');
    out[0] = 0;
    if (!dot) return;
    snprintf(out, outcap, "%s", dot);
    for (char *p = out; *p; p++) *p = (char)tolower((unsigned char)*p);
}

static int decode_qmc(const uint8_t *data, size_t len, const char *ext,
                      const char *ekey_arg, mu_result *out) {
    if (ext_in_list(ext, V1_EXTS)) {
        uint8_t *payload = (uint8_t *)malloc(len ? len : 1);
        if (!payload) return MU_ERR_GENERIC;
        if (len) memcpy(payload, data, len);
        qmc1_transform(payload, len, QMC_V1_STATIC_KEY, 0);
        out->payload = payload;
        out->payload_len = len;
        snprintf(out->container, sizeof(out->container), "%s",
                 mu_sniff_container(payload, len < 64 ? len : 64));
        snprintf(out->source, sizeof(out->source), "qmc-v1");
        return MU_OK;
    }

    footer_t footer;
    size_t tail_len = len < 1024 ? len : 1024;
    int fr = parse_footer(data + len - tail_len, tail_len, &footer);
    int have_footer = (fr == MU_OK);
    if (fr == PF_UNSUPPORTED) {
        set_err(out, "MusicEx 版本不支持", NULL);
        return MU_ERR_UNSUPPORTED;
    }
    if (fr != MU_OK) fr = PF_NONE;

    if (!have_footer) {
        /* maybe a renamed v1 file: try static key */
        uint8_t probe[64];
        size_t plen = len < 64 ? len : 64;
        memcpy(probe, data, plen);
        qmc1_transform(probe, plen, QMC_V1_STATIC_KEY, 0);
        if (strcmp(mu_sniff_container(probe, plen), "bin") != 0) {
            uint8_t *payload = (uint8_t *)malloc(len ? len : 1);
            if (!payload) return MU_ERR_GENERIC;
            memcpy(payload, data, len);
            qmc1_transform(payload, len, QMC_V1_STATIC_KEY, 0);
            out->payload = payload;
            out->payload_len = len;
            snprintf(out->container, sizeof(out->container), "%s",
                     mu_sniff_container(payload, len < 64 ? len : 64));
            snprintf(out->source, sizeof(out->source), "qmc-v1");
            return MU_OK;
        }
        set_err(out, "未找到 QMC 尾包或静态密钥特征", NULL);
        return MU_ERR_FORMAT;
    }

    const char *ekey = footer.has_ekey ? footer.ekey : NULL;
    if (!ekey && ekey_arg && ekey_arg[0]) ekey = ekey_arg;
    if (!ekey) {
        snprintf(out->footer_kind, sizeof(out->footer_kind), "%s", footer.kind);
        snprintf(out->mid, sizeof(out->mid), "%s", footer.mid);
        snprintf(out->media_filename, sizeof(out->media_filename), "%s", footer.media_filename);
        snprintf(out->resource_id, sizeof(out->resource_id), "%s", footer.resource_id);
        set_err(out, "%s 类型无内嵌密钥，需要提供 EKey 或密钥库（player_process_db）", footer.kind);
        return MU_ERR_NEED_EKEY;
    }

    size_t mlen = 0;
    uint8_t *master = derive_master_key((const uint8_t *)ekey, strlen(ekey), &mlen);
    if (!master) {
        set_err(out, "EKey 解析失败（密钥无效或已损坏）", NULL);
        return MU_ERR_KEY;
    }
    if (len < footer.size) { free(master); set_err(out, "QMC 文件损坏", NULL); return MU_ERR_FORMAT; }
    size_t payload_len = len - footer.size;
    uint8_t *payload = (uint8_t *)malloc(payload_len ? payload_len : 1);
    if (!payload) { free(master); return MU_ERR_GENERIC; }
    if (payload_len) memcpy(payload, data, payload_len);
    int rc = qmc2_decrypt_buffer(master, mlen, payload, payload_len);
    free(master);
    if (rc != 0) { free(payload); set_err(out, "QMC 密钥无效", NULL); return MU_ERR_KEY; }

    out->payload = payload;
    out->payload_len = payload_len;
    snprintf(out->container, sizeof(out->container), "%s",
             mu_sniff_container(payload, payload_len < 64 ? payload_len : 64));
    snprintf(out->source, sizeof(out->source), "qmc-v2:%s", footer.kind);
    return MU_OK;
}

/* ------------------------------------------------------------------ */
/* KGM / VPR                                                          */
/* ------------------------------------------------------------------ */

static const uint8_t KGM_MAGIC[16] = {
    0x7C,0xD5,0x32,0xEB,0x86,0x02,0x7F,0x4B,0xA8,0xAF,0xA6,0x8E,0x0F,0xFF,0x99,0x14
};
static const uint8_t VPR_MAGIC[16] = {
    0x05,0x28,0xBC,0x96,0xE9,0xE4,0x5A,0x43,0x91,0xAA,0xBD,0xD0,0x7A,0xF5,0x36,0x31
};
static const uint8_t KGM_MEND[272] = {
    0xB8,0xD5,0x3D,0xB2,0xE9,0xAF,0x78,0x8C,0x83,0x33,0x71,0x51,0x76,0xA0,0xCD,0x37,
    0x2F,0x3E,0x35,0x8D,0xA9,0xBE,0x98,0xB7,0xE7,0x8C,0x22,0xCE,0x5A,0x61,0xDF,0x68,
    0x69,0x89,0xFE,0xA5,0xB6,0xDE,0xA9,0x77,0xFC,0xC8,0xBD,0xBD,0xE5,0x6D,0x3E,0x5A,
    0x36,0xEF,0x69,0x4E,0xBE,0xE1,0xE9,0x66,0x1C,0xF3,0xD9,0x02,0xB6,0xF2,0x12,0x9B,
    0x44,0xD0,0x6F,0xB9,0x35,0x89,0xB6,0x46,0x6D,0x73,0x82,0x06,0x69,0xC1,0xED,0xD7,
    0x85,0xC2,0x30,0xDF,0xA2,0x62,0xBE,0x79,0x2D,0x62,0x62,0x3D,0x0D,0x7E,0xBE,0x48,
    0x89,0x23,0x02,0xA0,0xE4,0xD5,0x75,0x51,0x32,0x02,0x53,0xFD,0x16,0x3A,0x21,0x3B,
    0x16,0x0F,0xC3,0xB2,0xBB,0xB3,0xE2,0xBA,0x3A,0x3D,0x13,0xEC,0xF6,0x01,0x45,0x84,
    0xA5,0x70,0x0F,0x93,0x49,0x0C,0x64,0xCD,0x31,0xD5,0xCC,0x4C,0x07,0x01,0x9E,0x00,
    0x1A,0x23,0x90,0xBF,0x88,0x1E,0x3B,0xAB,0xA6,0x3E,0xC4,0x73,0x47,0x10,0x7E,0x3B,
    0x5E,0xBC,0xE3,0x00,0x84,0xFF,0x09,0xD4,0xE0,0x89,0x0F,0x5B,0x58,0x70,0x4F,0xFB,
    0x65,0xD8,0x5C,0x53,0x1B,0xD3,0xC8,0xC6,0xBF,0xEF,0x98,0xB0,0x50,0x4F,0x0F,0xEA,
    0xE5,0x83,0x58,0x8C,0x28,0x2C,0x84,0x67,0xCD,0xD0,0x9E,0x47,0xDB,0x27,0x50,0xCA,
    0xF4,0x63,0x63,0xE8,0x97,0x7F,0x1B,0x4B,0x0C,0xC2,0xC1,0x21,0x4C,0xCC,0x58,0xF5,
    0x94,0x52,0xA3,0xF3,0xD3,0xE0,0x68,0xF4,0x00,0x23,0xF3,0x5E,0x0A,0x7B,0x93,0xDD,
    0xAB,0x12,0xB2,0x13,0xE8,0x84,0xD7,0xA7,0x9F,0x0F,0x32,0x4C,0x55,0x1D,0x04,0x36,
    0x52,0xDC,0x03,0xF3,0xF9,0x4E,0x42,0xE9,0x3D,0x61,0xEF,0x7C,0xB6,0xB3,0x93,0x50
};

static inline uint8_t kgm_scramble(uint8_t v) {
    return (uint8_t)(v ^ ((v & 0x0F) << 4));
}

static int decode_kgm(const uint8_t *data, size_t len, const char *kgm_key_path, mu_result *out) {
    if (len < 1024 + 16) { set_err(out, "文件过短", NULL); return MU_ERR_FORMAT; }
    const uint8_t *header = data;
    if (memcmp(header, KGM_MAGIC, 16) != 0 && memcmp(header, VPR_MAGIC, 16) != 0) {
        set_err(out, "不是 KGM/VPR 文件", NULL);
        return MU_ERR_FORMAT;
    }
    uint32_t audio_offset = rd_le32(header + 0x10);
    uint32_t crypto_version = rd_le32(header + 0x14);
    if (crypto_version == 5) {
        set_err(out, "KGG(v5) 需要客户端密钥库，暂不支持", NULL);
        return MU_ERR_UNSUPPORTED;
    }
    if (audio_offset >= len) { set_err(out, "KGM 文件头损坏", NULL); return MU_ERR_FORMAT; }
    if (!kgm_key_path || !kgm_key_path[0]) {
        set_err(out, "缺少酷狗公钥文件（kugou_key）", NULL);
        return MU_ERR_GENERIC;
    }

    /* memory-map the public key */
    uint8_t *pub_key = NULL;
    size_t pub_len = 0;
#ifdef __APPLE__
    int fd = open(kgm_key_path, O_RDONLY);
    if (fd < 0) { set_err(out, "无法读取酷狗公钥文件", NULL); return MU_ERR_GENERIC; }
    struct stat st;
    if (fstat(fd, &st) != 0 || st.st_size <= 0) { close(fd); set_err(out, "酷狗公钥文件无效", NULL); return MU_ERR_GENERIC; }
    pub_len = (size_t)st.st_size;
    pub_key = (uint8_t *)mmap(NULL, pub_len, PROT_READ, MAP_PRIVATE, fd, 0);
    close(fd);
    if (pub_key == MAP_FAILED) { pub_key = NULL; set_err(out, "酷狗公钥映射失败", NULL); return MU_ERR_GENERIC; }
#else
    {
        FILE *fp = fopen(kgm_key_path, "rb");
        if (!fp) { set_err(out, "无法读取酷狗公钥文件", NULL); return MU_ERR_GENERIC; }
        fseek(fp, 0, SEEK_END);
        long sz = ftell(fp);
        fseek(fp, 0, SEEK_SET);
        if (sz <= 0) { fclose(fp); set_err(out, "酷狗公钥文件无效", NULL); return MU_ERR_GENERIC; }
        pub_len = (size_t)sz;
        pub_key = (uint8_t *)malloc(pub_len);
        if (!pub_key || fread(pub_key, 1, pub_len, fp) != pub_len) {
            fclose(fp); free(pub_key); set_err(out, "无法读取酷狗公钥文件", NULL); return MU_ERR_GENERIC;
        }
        fclose(fp);
    }
#endif

    uint8_t own_key[17];
    memcpy(own_key, header + 0x1C, 16);
    own_key[16] = 0;

    size_t audio_len = len - audio_offset;
    uint8_t *payload = (uint8_t *)malloc(audio_len ? audio_len : 1);
    if (!payload) {
#ifdef __APPLE__
        munmap(pub_key, pub_len);
#else
        free(pub_key);
#endif
        return MU_ERR_GENERIC;
    }
    const uint8_t *audio = data + audio_offset;
    size_t blocks = (audio_len + 15) / 16;
    int err = 0;
    for (size_t block_idx = 0; block_idx < blocks; block_idx++) {
        if (block_idx >= pub_len) { err = 1; break; }
        uint8_t pub_value = pub_key[block_idx];
        size_t base_idx = block_idx * 16;
        size_t end = base_idx + 16;
        if (end > audio_len) end = audio_len;
        for (size_t idx = base_idx; idx < end; idx++) {
            size_t own_idx = idx % 17;
            size_t pub_idx = idx % 272;
            uint8_t xormask = kgm_scramble((uint8_t)(pub_value ^ KGM_MEND[pub_idx]));
            payload[idx] = kgm_scramble((uint8_t)(audio[idx] ^ own_key[own_idx])) ^ xormask;
        }
    }
#ifdef __APPLE__
    munmap(pub_key, pub_len);
#else
    free(pub_key);
#endif
    if (err) {
        free(payload);
        set_err(out, "公钥耗尽（文件过大或损坏）", NULL);
        return MU_ERR_FORMAT;
    }
    out->payload = payload;
    out->payload_len = audio_len;
    snprintf(out->container, sizeof(out->container), "%s",
             mu_sniff_container(payload, audio_len < 64 ? audio_len : 64));
    snprintf(out->source, sizeof(out->source), "kgm-v%u", crypto_version);
    return MU_OK;
}

/* ------------------------------------------------------------------ */
/* KWM                                                                */
/* ------------------------------------------------------------------ */

/* Try a candidate key: XOR body[0..4096) with key, strip leading zeros, sniff. */
static void kwm_try_key(const uint8_t *body, size_t body_len, const uint8_t key[32], uint8_t out_probe[4096]) {
    size_t n = body_len < 4096 ? body_len : 4096;
    for (size_t i = 0; i < n; i++) out_probe[i] = body[i] ^ key[i & 31];
    /* caller sniffs after stripping zeros */
}

static const char *kwm_sniff_xor(const uint8_t *body, size_t body_len, const uint8_t key[32]) {
    static uint8_t probe[4096];
    kwm_try_key(body, body_len, key, probe);
    size_t n = body_len < 4096 ? body_len : 4096;
    size_t s = 0;
    while (s < n && probe[s] == 0) s++;
    return mu_sniff_container(probe + s, n - s < 64 ? n - s : 64);
}

static int decode_kwm(const uint8_t *data, size_t len, mu_result *out) {
    if (len < 1024 + 64) { set_err(out, "文件过短", NULL); return MU_ERR_FORMAT; }
    const uint8_t *body = data + 1024;
    size_t body_len = len - 1024;

    /* candidates: identical adjacent 32-byte chunks (scan up to 2048 chunks) */
    uint8_t cand[2][32];
    int ncand = 0;
    const uint8_t *prev = body;
    size_t limit = body_len / 32;
    if (limit > 2048) limit = 2048;
    for (size_t i = 1; i < limit; i++) {
        const uint8_t *chunk = body + i * 32;
        if (memcmp(chunk, prev, 32) == 0) {
            if (ncand < 2) memcpy(cand[ncand++], chunk, 32);
        }
        prev = chunk;
    }
    /* fallback candidate: swap halves of last scanned chunk */
    if (ncand < 2) {
        for (int i = 0; i < 16; i++) {
            cand[ncand][i] = prev[16 + i];
            cand[ncand][16 + i] = prev[i];
        }
        ncand++;
    }

    int chosen = -1;
    for (int i = 0; i < ncand; i++) {
        if (strcmp(kwm_sniff_xor(body, body_len, cand[i]), "bin") != 0) { chosen = i; break; }
    }
    if (chosen < 0) {
        size_t lim = body_len / 32;
        if (lim > 64) lim = 64;
        for (size_t i = 0; i < lim; i++) {
            const uint8_t *k = body + i * 32;
            if (strcmp(kwm_sniff_xor(body, body_len, k), "bin") != 0) {
                memcpy(cand[0], k, 32);
                chosen = 0;
                break;
            }
        }
    }
    if (chosen < 0) chosen = 0;

    uint8_t *payload = (uint8_t *)malloc(body_len ? body_len : 1);
    if (!payload) return MU_ERR_GENERIC;
    for (size_t i = 0; i < body_len; i++) payload[i] = body[i] ^ cand[chosen][i & 31];

    out->payload = payload;
    out->payload_len = body_len;
    size_t s = 0;
    while (s < body_len && payload[s] == 0) s++;
    snprintf(out->container, sizeof(out->container), "%s",
             mu_sniff_container(payload + s, (body_len - s) < 64 ? (body_len - s) : 64));
    snprintf(out->source, sizeof(out->source), "kwm");
    return MU_OK;
}

/* ------------------------------------------------------------------ */
/* dispatch + public API                                              */
/* ------------------------------------------------------------------ */

static uint8_t *read_whole_file(const char *path, size_t *outlen) {
    FILE *fp = fopen(path, "rb");
    if (!fp) return NULL;
    if (fseek(fp, 0, SEEK_END) != 0) { fclose(fp); return NULL; }
    long sz = ftell(fp);
    if (sz < 0) { fclose(fp); return NULL; }
    if (fseek(fp, 0, SEEK_SET) != 0) { fclose(fp); return NULL; }
    size_t n = (size_t)sz;
    uint8_t *buf = (uint8_t *)malloc(n ? n : 1);
    if (!buf) { fclose(fp); return NULL; }
    if (n && fread(buf, 1, n, fp) != n) { fclose(fp); free(buf); return NULL; }
    fclose(fp);
    *outlen = n;
    return buf;
}

/* returns 0 = not supported, 1 = supported by name, 2 = supported by magic */
static int detect_format(const char *path, const uint8_t *data, size_t len, char *ext_out, size_t extcap) {
    char ext[32];
    lower_ext(path, ext, sizeof(ext));
    if (ext_out) snprintf(ext_out, extcap, "%s", ext);
    if (strcmp(ext, ".ncm") == 0) return 1;
    if (ext_in_list(ext, V1_EXTS) || ext_in_list(ext, V2_EXTS)) return 1;
    if (strcmp(ext, ".kgm") == 0 || strcmp(ext, ".kgma") == 0 || strcmp(ext, ".vpr") == 0) return 1;
    if (strcmp(ext, ".kwm") == 0) return 1;
    if (len >= 16) {
        if (memcmp(data, NCM_MAGIC, 8) == 0) return 2;
        if (memcmp(data, KGM_MAGIC, 16) == 0 || memcmp(data, VPR_MAGIC, 16) == 0) return 2;
        size_t tail_len = len < 1024 ? len : 1024;
        footer_t f;
        if (parse_footer(data + len - tail_len, tail_len, &f) == MU_OK) return 2;
        /* KWM magic: "yeelion-kuwo" header */
        if (len > 1024 && memcmp(data, "yeelion-kuwo", 12) == 0) return 2;
    }
    return 0;
}

int mu_decode_file(const char *path, const char *ekey_b64, const char *kgm_key_path, mu_result *out) {
    if (!out) return MU_ERR_GENERIC;
    memset(out, 0, sizeof(*out));
    snprintf(out->container, sizeof(out->container), "bin");

    size_t len = 0;
    uint8_t *data = read_whole_file(path, &len);
    if (!data) {
        set_err(out, "无法读取文件", NULL);
        return MU_ERR_GENERIC;
    }

    char ext[32];
    (void)detect_format(path, data, len, ext, sizeof(ext));
    int rc = MU_ERR_UNSUPPORTED;

    if (strcmp(ext, ".ncm") == 0 || (len >= 8 && memcmp(data, NCM_MAGIC, 8) == 0)) {
        rc = decode_ncm(data, len, out);
    } else if (ext_in_list(ext, V1_EXTS) || ext_in_list(ext, V2_EXTS)) {
        rc = decode_qmc(data, len, ext, ekey_b64, out);
    } else if (strcmp(ext, ".kgm") == 0 || strcmp(ext, ".kgma") == 0 || strcmp(ext, ".vpr") == 0) {
        rc = decode_kgm(data, len, kgm_key_path, out);
    } else if (strcmp(ext, ".kwm") == 0) {
        rc = decode_kwm(data, len, out);
    } else if (len >= 16 && (memcmp(data, KGM_MAGIC, 16) == 0 || memcmp(data, VPR_MAGIC, 16) == 0)) {
        rc = decode_kgm(data, len, kgm_key_path, out);
    } else if (len > 1024 && memcmp(data, "yeelion-kuwo", 12) == 0) {
        rc = decode_kwm(data, len, out);
    } else {
        size_t tail_len = len < 1024 ? len : 1024;
        footer_t f;
        int fr = parse_footer(data + len - tail_len, tail_len, &f);
        if (fr == MU_OK) {
            rc = decode_qmc(data, len, ".mflac", ekey_b64, out);
        } else if (fr == PF_UNSUPPORTED) {
            set_err(out, "MusicEx 版本不支持", NULL);
            rc = MU_ERR_UNSUPPORTED;
        } else if (ext[0]) {
            set_err(out, "无法识别的加密格式（扩展名 %s）", ext);
            rc = MU_ERR_UNSUPPORTED;
        } else {
            set_err(out, "无法识别的加密格式", NULL);
            rc = MU_ERR_UNSUPPORTED;
        }
    }

    free(data);
    if (rc != MU_OK) {
        /* free partial allocations but keep error + footer info */
        free(out->payload); out->payload = NULL; out->payload_len = 0;
        free(out->cover); out->cover = NULL; out->cover_len = 0;
        free(out->meta_json); out->meta_json = NULL;
    }
    return rc;
}

int mu_is_supported_file(const char *path) {
    size_t len = 0;
    uint8_t *data = read_whole_file(path, &len);
    if (!data) return 0;
    char ext[32];
    int kind = detect_format(path, data, len, ext, sizeof(ext));
    free(data);
    return kind ? 1 : 0;
}

void mu_result_init(mu_result *r) {
    if (r) memset(r, 0, sizeof(*r));
}

void mu_result_free(mu_result *r) {
    if (!r) return;
    free(r->payload);
    free(r->cover);
    free(r->meta_json);
    r->payload = NULL;
    r->cover = NULL;
    r->meta_json = NULL;
    r->payload_len = 0;
    r->cover_len = 0;
}
