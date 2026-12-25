/* Optional MP3 (LAME) and OGG Vorbis encoders/decoders.
 * The libraries are statically linked (force_load) when available; symbols are
 * resolved lazily with dlsym so the app still builds and runs without them. */

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <dlfcn.h>
#include "mu_encoders.h"

/* ------------------------------------------------------------------ */
/* LAME                                                               */
/* ------------------------------------------------------------------ */
typedef void *lame_t;
typedef lame_t (*fn_lame_init)(void);
typedef int (*fn_lame_set_i)(lame_t, int);
typedef int (*fn_lame_init_params)(lame_t);
typedef int (*fn_lame_encode_interleaved)(lame_t, short int[], int, unsigned char *, int);
typedef int (*fn_lame_encode_buf)(lame_t, const short int[], const short int[], int, unsigned char *, int);
typedef int (*fn_lame_encode_flush)(lame_t, unsigned char *, int);
typedef int (*fn_lame_close)(lame_t);

static struct {
    int tried, ok;
    fn_lame_init init;
    fn_lame_set_i set_in_samplerate;
    fn_lame_set_i set_out_samplerate;
    fn_lame_set_i set_num_channels;
    fn_lame_set_i set_brate;
    fn_lame_set_i set_VBR;
    fn_lame_set_i set_mode;
    fn_lame_set_i set_quality;
    fn_lame_init_params init_params;
    fn_lame_encode_interleaved encode_interleaved;
    fn_lame_encode_buf encode_buf;
    fn_lame_encode_flush encode_flush;
    fn_lame_close close;
} L;

static void load_lame(void) {
    if (L.tried) return;
    L.tried = 1;
    L.init = (fn_lame_init)dlsym(RTLD_DEFAULT, "lame_init");
    L.set_in_samplerate = (fn_lame_set_i)dlsym(RTLD_DEFAULT, "lame_set_in_samplerate");
    L.set_out_samplerate = (fn_lame_set_i)dlsym(RTLD_DEFAULT, "lame_set_out_samplerate");
    L.set_num_channels = (fn_lame_set_i)dlsym(RTLD_DEFAULT, "lame_set_num_channels");
    L.set_brate = (fn_lame_set_i)dlsym(RTLD_DEFAULT, "lame_set_brate");
    L.set_VBR = (fn_lame_set_i)dlsym(RTLD_DEFAULT, "lame_set_VBR");
    L.set_mode = (fn_lame_set_i)dlsym(RTLD_DEFAULT, "lame_set_mode");
    L.set_quality = (fn_lame_set_i)dlsym(RTLD_DEFAULT, "lame_set_quality");
    L.init_params = (fn_lame_init_params)dlsym(RTLD_DEFAULT, "lame_init_params");
    L.encode_interleaved = (fn_lame_encode_interleaved)dlsym(RTLD_DEFAULT, "lame_encode_buffer_interleaved");
    L.encode_buf = (fn_lame_encode_buf)dlsym(RTLD_DEFAULT, "lame_encode_buffer");
    L.encode_flush = (fn_lame_encode_flush)dlsym(RTLD_DEFAULT, "lame_encode_flush");
    L.close = (fn_lame_close)dlsym(RTLD_DEFAULT, "lame_close");
    L.ok = L.init && L.set_in_samplerate && L.set_out_samplerate && L.set_num_channels && L.set_brate &&
           L.set_VBR && L.set_mode && L.set_quality && L.init_params && L.encode_interleaved &&
           L.encode_buf && L.encode_flush && L.close;
}

int mu_mp3_available(void) {
    load_lame();
    return L.ok;
}

typedef struct {
    lame_t gfp;
    FILE *fp;
    int channels;
    short *pcm;
    size_t pcm_cap;
    unsigned char *outbuf;
    int outbuf_size;
    int failed;
} mp3_enc_t;

void *mu_mp3_open(const char *path, int channels, int sample_rate, int bitrate_kbps) {
    if (!mu_mp3_available()) return NULL;
    mp3_enc_t *e = (mp3_enc_t *)calloc(1, sizeof(mp3_enc_t));
    if (!e) return NULL;
    e->gfp = L.init();
    if (!e->gfp) { free(e); return NULL; }
    e->channels = channels;
    e->fp = fopen(path, "wb");
    if (!e->fp) { L.close(e->gfp); free(e); return NULL; }
    L.set_in_samplerate(e->gfp, sample_rate);
    L.set_out_samplerate(e->gfp, sample_rate);
    L.set_num_channels(e->gfp, channels);
    L.set_brate(e->gfp, bitrate_kbps > 0 ? bitrate_kbps : 320);
    L.set_VBR(e->gfp, 0); /* vbr_off */
    L.set_mode(e->gfp, channels == 1 ? 3 : 1); /* mono / joint stereo */
    L.set_quality(e->gfp, 2);
    if (L.init_params(e->gfp) < 0) {
        fclose(e->fp); L.close(e->gfp); free(e);
        return NULL;
    }
    e->outbuf_size = 65536;
    e->outbuf = (unsigned char *)malloc((size_t)e->outbuf_size);
    e->pcm_cap = (size_t)8192 * (size_t)(channels > 1 ? 2 : 1);
    e->pcm = (short *)malloc(e->pcm_cap * sizeof(short));
    if (!e->outbuf || !e->pcm) {
        free(e->outbuf); free(e->pcm); fclose(e->fp); L.close(e->gfp); free(e);
        return NULL;
    }
    return e;
}

static short f2s(float v) {
    float x = v * 32767.0f;
    if (x > 32767.0f) x = 32767.0f;
    if (x < -32767.0f) x = -32767.0f;
    return (short)x;
}

int mu_mp3_write(void *enc, const float *interleaved, int frames) {
    mp3_enc_t *e = (mp3_enc_t *)enc;
    if (!e || e->failed) return -1;
    if (frames <= 0) return 0;
    int ch = e->channels;
    size_t need = (size_t)frames * (size_t)ch;
    if (need > e->pcm_cap) {
        size_t ncap = need * 2;
        short *np = (short *)realloc(e->pcm, ncap * sizeof(short));
        if (!np) { e->failed = 1; return -1; }
        e->pcm = np;
        e->pcm_cap = ncap;
    }
    for (size_t i = 0; i < need; i++) e->pcm[i] = f2s(interleaved[i]);

    int n = 0;
    if (ch == 1) {
        n = L.encode_buf(e->gfp, e->pcm, e->pcm, frames, e->outbuf, e->outbuf_size);
    } else {
        n = L.encode_interleaved(e->gfp, e->pcm, frames, e->outbuf, e->outbuf_size);
    }
    if (n < 0) { e->failed = 1; return -1; }
    if (n > 0 && fwrite(e->outbuf, 1, (size_t)n, e->fp) != (size_t)n) { e->failed = 1; return -1; }
    return 0;
}

int mu_mp3_close(void *enc) {
    mp3_enc_t *e = (mp3_enc_t *)enc;
    if (!e) return -1;
    int rc = e->failed ? -1 : 0;
    if (!e->failed) {
        int n = L.encode_flush(e->gfp, e->outbuf, e->outbuf_size);
        if (n > 0) fwrite(e->outbuf, 1, (size_t)n, e->fp);
    }
    fflush(e->fp);
    fclose(e->fp);
    L.close(e->gfp);
    free(e->outbuf);
    free(e->pcm);
    free(e);
    return rc;
}

/* ------------------------------------------------------------------ */
/* libogg / libvorbis                                                 */
/* ------------------------------------------------------------------ */
typedef int (*fn_oss_init)(void *, int);
typedef int (*fn_oss_clear)(void *);
typedef int (*fn_oss_packetin)(void *, void *);
typedef int (*fn_oss_flush)(void *, void *);
typedef int (*fn_oss_pageout)(void *, void *);
typedef void (*fn_vi_init)(void *);
typedef void (*fn_vi_clear)(void *);
typedef int (*fn_ve_init_vbr)(void *, long, long, float);
typedef void (*fn_vc_init)(void *);
typedef void (*fn_vc_clear)(void *);
typedef int (*fn_vb_init)(void *, void *);
typedef int (*fn_vb_clear)(void *);
typedef int (*fn_vd_init)(void *, void *);
typedef float **(*fn_vd_buffer)(void *, int);
typedef int (*fn_vd_wrote)(void *, int);
typedef int (*fn_vd_blockout)(void *, void *);
typedef int (*fn_va_analysis)(void *, void *);
typedef int (*fn_va_addblock)(void *);
typedef int (*fn_va_flushpacket)(void *, void *);
typedef int (*fn_vd_clear)(void *);
typedef int (*fn_va_headerout)(void *, void *, void *, void *, void *);

static struct {
    int tried, ok;
    fn_oss_init oss_init;
    fn_oss_clear oss_clear;
    fn_oss_packetin oss_packetin;
    fn_oss_flush oss_flush;
    fn_oss_pageout oss_pageout;
    fn_vi_init vi_init;
    fn_vi_clear vi_clear;
    fn_ve_init_vbr ve_init_vbr;
    fn_vc_init vc_init;
    fn_vc_clear vc_clear;
    fn_vb_init vb_init;
    fn_vb_clear vb_clear;
    fn_vd_init vd_init;
    fn_vd_buffer vd_buffer;
    fn_vd_wrote vd_wrote;
    fn_vd_blockout vd_blockout;
    fn_va_analysis va_analysis;
    fn_va_addblock va_addblock;
    fn_va_flushpacket va_flushpacket;
    fn_vd_clear vd_clear;
    fn_va_headerout va_headerout;
} O;

static void load_vorbis(void) {
    if (O.tried) return;
    O.tried = 1;
#define LOADV(field, name) O.field = (void *)dlsym(RTLD_DEFAULT, name)
    O.oss_init = (fn_oss_init)dlsym(RTLD_DEFAULT, "ogg_stream_init");
    O.oss_clear = (fn_oss_clear)dlsym(RTLD_DEFAULT, "ogg_stream_clear");
    O.oss_packetin = (fn_oss_packetin)dlsym(RTLD_DEFAULT, "ogg_stream_packetin");
    O.oss_flush = (fn_oss_flush)dlsym(RTLD_DEFAULT, "ogg_stream_flush");
    O.oss_pageout = (fn_oss_pageout)dlsym(RTLD_DEFAULT, "ogg_stream_pageout");
    O.vi_init = (fn_vi_init)dlsym(RTLD_DEFAULT, "vorbis_info_init");
    O.vi_clear = (fn_vi_clear)dlsym(RTLD_DEFAULT, "vorbis_info_clear");
    O.ve_init_vbr = (fn_ve_init_vbr)dlsym(RTLD_DEFAULT, "vorbis_encode_init_vbr");
    O.vc_init = (fn_vc_init)dlsym(RTLD_DEFAULT, "vorbis_comment_init");
    O.vc_clear = (fn_vc_clear)dlsym(RTLD_DEFAULT, "vorbis_comment_clear");
    O.vb_init = (fn_vb_init)dlsym(RTLD_DEFAULT, "vorbis_block_init");
    O.vb_clear = (fn_vb_clear)dlsym(RTLD_DEFAULT, "vorbis_block_clear");
    O.vd_init = (fn_vd_init)dlsym(RTLD_DEFAULT, "vorbis_analysis_init");
    O.vd_buffer = (fn_vd_buffer)dlsym(RTLD_DEFAULT, "vorbis_analysis_buffer");
    O.vd_wrote = (fn_vd_wrote)dlsym(RTLD_DEFAULT, "vorbis_analysis_wrote");
    O.vd_blockout = (fn_vd_blockout)dlsym(RTLD_DEFAULT, "vorbis_analysis_blockout");
    O.va_analysis = (fn_va_analysis)dlsym(RTLD_DEFAULT, "vorbis_analysis");
    O.va_addblock = (fn_va_addblock)dlsym(RTLD_DEFAULT, "vorbis_bitrate_addblock");
    O.va_flushpacket = (fn_va_flushpacket)dlsym(RTLD_DEFAULT, "vorbis_bitrate_flushpacket");
    O.vd_clear = (fn_vd_clear)dlsym(RTLD_DEFAULT, "vorbis_dsp_clear");
    O.va_headerout = (fn_va_headerout)dlsym(RTLD_DEFAULT, "vorbis_analysis_headerout");
#undef LOADV
    O.ok = O.oss_init && O.oss_clear && O.oss_packetin && O.oss_flush && O.oss_pageout && O.vi_init &&
           O.vi_clear && O.ve_init_vbr && O.vc_init && O.vc_clear && O.vb_init && O.vb_clear &&
           O.vd_init && O.vd_buffer && O.vd_wrote && O.vd_blockout && O.va_analysis && O.va_addblock &&
           O.va_flushpacket && O.vd_clear && O.va_headerout;
}

typedef struct {
    unsigned char *header;
    long header_len;
    unsigned char *body;
    long body_len;
} mu_ogg_page_t;

int mu_ogg_available(void) {
    load_vorbis();
    return O.ok;
}

typedef struct {
    FILE *fp;
    int channels;
    int serial;
    int inited_vi, inited_vc, inited_vd, inited_vb, inited_os;
    void *vi, *vc, *vd, *vb, *os;
    void *op;
    mu_ogg_page_t og;
    int failed;
} ogg_enc_t;

#define SCRATCH_BYTES 16384

void *mu_ogg_open(const char *path, int channels, int sample_rate, float quality) {
    if (!mu_ogg_available()) return NULL;
    ogg_enc_t *e = (ogg_enc_t *)calloc(1, sizeof(ogg_enc_t));
    if (!e) return NULL;
    e->channels = channels;
    e->serial = (int)((unsigned)(uintptr_t)e + 12345);
    e->fp = fopen(path, "wb");
    if (!e->fp) { free(e); return NULL; }
    e->vi = calloc(1, SCRATCH_BYTES);
    e->vc = calloc(1, SCRATCH_BYTES);
    e->vd = calloc(1, SCRATCH_BYTES);
    e->vb = calloc(1, SCRATCH_BYTES);
    e->os = calloc(1, SCRATCH_BYTES);
    e->op = calloc(1, 128);
    if (!e->vi || !e->vc || !e->vd || !e->vb || !e->os || !e->op) goto fail;

    O.vi_init(e->vi);
    e->inited_vi = 1;
    if (O.ve_init_vbr(e->vi, channels, sample_rate, quality) != 0) goto fail;
    O.vc_init(e->vc);
    e->inited_vc = 1;
    if (O.vd_init(e->vd, e->vi) != 0) goto fail;
    O.vb_init(e->vd, e->vb);
    e->inited_vb = 1;
    if (O.oss_init(e->os, e->serial) != 0) goto fail;
    e->inited_os = 1;

    void *h1 = calloc(1, 256), *h2 = calloc(1, 256), *h3 = calloc(1, 256);
    if (!h1 || !h2 || !h3) { free(h1); free(h2); free(h3); goto fail; }
    if (O.va_headerout(e->vd, e->vc, h1, h2, h3) != 0) {
        free(h1); free(h2); free(h3); goto fail;
    }
    O.oss_packetin(e->os, h1);
    O.oss_packetin(e->os, h2);
    O.oss_packetin(e->os, h3);
    free(h1); free(h2); free(h3);
    while (O.oss_flush(e->os, &e->og)) {
        if (e->og.header && e->og.header_len > 0) fwrite(e->og.header, 1, (size_t)e->og.header_len, e->fp);
        if (e->og.body && e->og.body_len > 0) fwrite(e->og.body, 1, (size_t)e->og.body_len, e->fp);
    }
    return e;

fail:
    mu_ogg_close(e);
    return NULL;
}

static void ogg_drain(ogg_enc_t *e) {
    void *op = e->op;
    while (O.vd_blockout(e->vd, e->vb) == 1) {
        O.va_analysis(e->vb, NULL);
        O.va_addblock(e->vb);
        while (O.va_flushpacket(e->vd, op)) {
            O.oss_packetin(e->os, op);
            for (;;) {
                int r = O.oss_pageout(e->os, &e->og);
                if (r == 0) break;
                if (e->og.header && e->og.header_len > 0) fwrite(e->og.header, 1, (size_t)e->og.header_len, e->fp);
                if (e->og.body && e->og.body_len > 0) fwrite(e->og.body, 1, (size_t)e->og.body_len, e->fp);
            }
        }
    }
}

int mu_ogg_write(void *enc, const float *interleaved, int frames) {
    ogg_enc_t *e = (ogg_enc_t *)enc;
    if (!e || e->failed) return -1;
    if (frames <= 0) return 0;
    int done = 0;
    while (done < frames) {
        int n = frames - done;
        if (n > 4096) n = 4096;
        float **buffer = O.vd_buffer(e->vd, n);
        if (!buffer) { e->failed = 1; return -1; }
        for (int c = 0; c < e->channels; c++) {
            for (int i = 0; i < n; i++) buffer[c][i] = interleaved[(size_t)(done + i) * (size_t)e->channels + (size_t)c];
        }
        O.vd_wrote(e->vd, n);
        ogg_drain(e);
        done += n;
    }
    return 0;
}

int mu_ogg_close(void *enc) {
    ogg_enc_t *e = (ogg_enc_t *)enc;
    if (!e) return -1;
    int rc = e->failed ? -1 : 0;
    if (e->fp && !e->failed && O.ok && e->inited_vi && e->inited_vc && e->inited_vd && e->inited_vb && e->inited_os) {
        O.vd_wrote(e->vd, 0);
        ogg_drain(e);
    }
    if (e->fp) fflush(e->fp);
    if (e->os && e->inited_os) O.oss_clear(e->os);
    if (e->vb && e->inited_vb) O.vb_clear(e->vb);
    if (e->vd) O.vd_clear(e->vd);
    if (e->vc && e->inited_vc) O.vc_clear(e->vc);
    if (e->vi && e->inited_vi) O.vi_clear(e->vi);
    if (e->fp) fclose(e->fp);
    free(e->vi); free(e->vc); free(e->vd); free(e->vb); free(e->os); free(e->op);
    free(e);
    return rc;
}

/* ------------------------------------------------------------------ */
/* OGG Vorbis decode (libvorbisfile)                                  */
/* ------------------------------------------------------------------ */
typedef int (*fn_ov_fopen)(const char *, void *);
typedef void *(*fn_ov_info)(void *, int);
typedef long (*fn_ov_read_float)(void *, float ***, int, int *);
typedef int (*fn_ov_clear)(void *);

static struct {
    int tried, ok;
    fn_ov_fopen fopen_;
    fn_ov_info info;
    fn_ov_read_float read_float;
    fn_ov_clear clear;
} VF;

static void load_vorbisfile(void) {
    if (VF.tried) return;
    VF.tried = 1;
    VF.fopen_ = (fn_ov_fopen)dlsym(RTLD_DEFAULT, "ov_fopen");
    VF.info = (fn_ov_info)dlsym(RTLD_DEFAULT, "ov_info");
    VF.read_float = (fn_ov_read_float)dlsym(RTLD_DEFAULT, "ov_read_float");
    VF.clear = (fn_ov_clear)dlsym(RTLD_DEFAULT, "ov_clear");
    VF.ok = VF.fopen_ && VF.info && VF.read_float && VF.clear;
}

int mu_ogg_decode_available(void) {
    load_vorbisfile();
    return VF.ok;
}

typedef struct {
    int version;
    int channels;
    long rate;
    long bitrate_upper;
    long bitrate_nominal;
    long bitrate_lower;
    long bitrate_window;
    void *codec_setup;
} mu_vorbis_info_t;

void *mu_ogg_decode_open(const char *path, int *channels, int *sample_rate) {
    if (!mu_ogg_decode_available()) return NULL;
    void *vf = calloc(1, 32768);
    if (!vf) return NULL;
    if (VF.fopen_(path, vf) != 0) { free(vf); return NULL; }
    mu_vorbis_info_t *vi = (mu_vorbis_info_t *)VF.info(vf, -1);
    if (!vi) { VF.clear(vf); free(vf); return NULL; }
    if (channels) *channels = vi->channels;
    if (sample_rate) *sample_rate = (int)vi->rate;
    return vf;
}

long mu_ogg_decode_read(void *dec, float *interleaved, long max_frames) {
    if (!dec) return -1;
    float **pcm = NULL;
    int bs = -1;
    long n = VF.read_float(dec, &pcm, (int)max_frames, &bs);
    if (n <= 0) return n;
    mu_vorbis_info_t *vi = (mu_vorbis_info_t *)VF.info(dec, bs < 0 ? -1 : bs);
    int ch = vi ? vi->channels : 1;
    for (long i = 0; i < n; i++) {
        for (int c = 0; c < ch; c++) interleaved[i * ch + c] = pcm[c][i];
    }
    return n;
}

void mu_ogg_decode_close(void *dec) {
    if (!dec) return;
    if (VF.ok) VF.clear(dec);
    free(dec);
}
