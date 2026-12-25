/* Optional MP3 (LAME) and OGG Vorbis encoders/decoders.
 * Symbols are declared weak-imported so the app still builds/works when the
 * static libraries are not bundled; availability is probed at runtime. */

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include "mu_encoders.h"

#if defined(__APPLE__)
#define WEAK __attribute__((weak_import))
#else
#define WEAK
#endif

/* ------------------------------------------------------------------ */
/* LAME                                                               */
/* ------------------------------------------------------------------ */
typedef void *lame_t;

extern lame_t lame_init(void) WEAK;
extern int lame_set_in_samplerate(lame_t, int) WEAK;
extern int lame_set_out_samplerate(lame_t, int) WEAK;
extern int lame_set_num_channels(lame_t, int) WEAK;
extern int lame_set_brate(lame_t, int) WEAK;
extern int lame_set_VBR(lame_t, int) WEAK;
extern int lame_set_mode(lame_t, int) WEAK;
extern int lame_set_quality(lame_t, int) WEAK;
extern int lame_init_params(lame_t) WEAK;
extern int lame_encode_buffer_interleaved(lame_t, short int[], int, unsigned char *, int) WEAK;
extern int lame_encode_buffer(lame_t, const short int[], const short int[], int, unsigned char *, int) WEAK;
extern int lame_encode_flush(lame_t, unsigned char *, int) WEAK;
extern int lame_close(lame_t) WEAK;

int mu_mp3_available(void) {
    return !((const void *)lame_init == NULL || (const void *)lame_init_params == NULL ||
             (const void *)lame_encode_flush == NULL || (const void *)lame_close == NULL);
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
    e->gfp = lame_init();
    if (!e->gfp) { free(e); return NULL; }
    e->channels = channels;
    e->fp = fopen(path, "wb");
    if (!e->fp) { lame_close(e->gfp); free(e); return NULL; }
    lame_set_in_samplerate(e->gfp, sample_rate);
    lame_set_out_samplerate(e->gfp, sample_rate);
    lame_set_num_channels(e->gfp, channels);
    lame_set_brate(e->gfp, bitrate_kbps > 0 ? bitrate_kbps : 320);
    lame_set_VBR(e->gfp, 0); /* vbr_off */
    lame_set_mode(e->gfp, channels == 1 ? 3 : 1); /* mono / joint stereo */
    lame_set_quality(e->gfp, 2);
    if (lame_init_params(e->gfp) < 0) {
        fclose(e->fp); lame_close(e->gfp); free(e);
        return NULL;
    }
    e->outbuf_size = 65536;
    e->outbuf = (unsigned char *)malloc((size_t)e->outbuf_size);
    e->pcm_cap = 8192;
    e->pcm = (short *)malloc(e->pcm_cap * (size_t)(channels > 1 ? 2 : 1) * sizeof(short));
    if (!e->outbuf || !e->pcm) {
        free(e->outbuf); free(e->pcm); fclose(e->fp); lame_close(e->gfp); free(e);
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
    /* Grow buffer if needed */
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
        n = lame_encode_buffer(e->gfp, e->pcm, e->pcm, frames, e->outbuf, e->outbuf_size);
    } else {
        n = lame_encode_buffer_interleaved(e->gfp, e->pcm, frames, e->outbuf, e->outbuf_size);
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
        int n = lame_encode_flush(e->gfp, e->outbuf, e->outbuf_size);
        if (n > 0) fwrite(e->outbuf, 1, (size_t)n, e->fp);
    }
    fflush(e->fp);
    fclose(e->fp);
    lame_close(e->gfp);
    free(e->outbuf);
    free(e->pcm);
    free(e);
    return rc;
}

/* ------------------------------------------------------------------ */
/* libogg / libvorbis                                                 */
/* ------------------------------------------------------------------ */
extern void ogg_stream_init(void *, int) WEAK;
extern int ogg_stream_clear(void *) WEAK;
extern int ogg_stream_packetin(void *, void *) WEAK;
extern int ogg_stream_flush(void *, void *) WEAK;
extern int ogg_stream_pageout(void *, void *) WEAK;

extern void vorbis_info_init(void *) WEAK;
extern void vorbis_info_clear(void *) WEAK;
extern int vorbis_encode_init_vbr(void *, long, long, float) WEAK;
extern void vorbis_comment_init(void *) WEAK;
extern void vorbis_comment_clear(void *) WEAK;
extern void vorbis_block_init(void *, void *) WEAK;
extern int vorbis_block_clear(void *) WEAK;
extern int vorbis_analysis_init(void *, void *) WEAK;
extern int vorbis_analysis_wrote(void *, int) WEAK;
extern int vorbis_analysis_blockout(void *, void *) WEAK;
extern int vorbis_analysis(void *, void *) WEAK;
extern int vorbis_bitrate_addblock(void *) WEAK;
extern int vorbis_bitrate_flushpacket(void *, void *) WEAK;
extern int vorbis_dsp_clear(void *) WEAK;
extern int vorbis_analysis_headerout(void *, void *, void *, void *, void *) WEAK;

typedef struct {
    unsigned char *header;
    long header_len;
    unsigned char *body;
    long body_len;
} mu_ogg_page_t;

/* Separate block to avoid symbol-type conflict for vorbis_analysis_buffer */
extern float **vorbis_analysis_buffer_real(void *, int) WEAK __asm__("vorbis_analysis_buffer");

int mu_ogg_available(void) {
    return !((const void *)vorbis_encode_init_vbr == NULL || (const void *)vorbis_analysis_init == NULL ||
             (const void *)ogg_stream_init == NULL || (const void *)vorbis_analysis_buffer_real == NULL);
}

typedef struct {
    FILE *fp;
    int channels;
    int serial;
    int inited_vi, inited_vc, inited_vd, inited_vb, inited_os;
    void *vi, *vc, *vd, *vb, *os;
    void *op;          /* ogg_packet scratch */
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

    vorbis_info_init(e->vi);
    e->inited_vi = 1;
    if (vorbis_encode_init_vbr(e->vi, channels, sample_rate, quality) != 0) goto fail;
    vorbis_comment_init(e->vc);
    e->inited_vc = 1;
    if (vorbis_analysis_init(e->vd, e->vi) != 0) goto fail;
    vorbis_block_init(e->vd, e->vb);
    e->inited_vb = 1;
    if (ogg_stream_init(e->os, e->serial) != 0) goto fail;
    e->inited_os = 1;

    /* headers */
    void *h1 = calloc(1, 256), *h2 = calloc(1, 256), *h3 = calloc(1, 256);
    if (!h1 || !h2 || !h3) { free(h1); free(h2); free(h3); goto fail; }
    if (vorbis_analysis_headerout(e->vd, e->vc, h1, h2, h3) != 0) {
        free(h1); free(h2); free(h3); goto fail;
    }
    ogg_stream_packetin(e->os, h1);
    ogg_stream_packetin(e->os, h2);
    ogg_stream_packetin(e->os, h3);
    free(h1); free(h2); free(h3);
    while (ogg_stream_flush(e->os, &e->og)) {
        if (e->og.header && e->og.header_len > 0) fwrite(e->og.header, 1, (size_t)e->og.header_len, e->fp);
        if (e->og.body && e->og.body_len > 0) fwrite(e->og.body, 1, (size_t)e->og.body_len, e->fp);
    }
    return e;

fail:
    mu_ogg_close(e);
    return NULL;
}

static int ogg_drain(ogg_enc_t *e) {
    void *op = e->op;
    while (vorbis_analysis_blockout(e->vd, e->vb) == 1) {
        vorbis_analysis(e->vb, NULL);
        vorbis_bitrate_addblock(e->vb);
        while (vorbis_bitrate_flushpacket(e->vd, op)) {
            ogg_stream_packetin(e->os, op);
            for (;;) {
                int r = ogg_stream_pageout(e->os, &e->og);
                if (r == 0) break;
                if (e->og.header && e->og.header_len > 0) fwrite(e->og.header, 1, (size_t)e->og.header_len, e->fp);
                if (e->og.body && e->og.body_len > 0) fwrite(e->og.body, 1, (size_t)e->og.body_len, e->fp);
            }
        }
    }
    return 0;
}

int mu_ogg_write(void *enc, const float *interleaved, int frames) {
    ogg_enc_t *e = (ogg_enc_t *)enc;
    if (!e || e->failed) return -1;
    if (frames <= 0) return 0;
    /* feed in chunks of 4096 frames to bound memory */
    int done = 0;
    while (done < frames) {
        int n = frames - done;
        if (n > 4096) n = 4096;
        float **buffer = vorbis_analysis_buffer_real(e->vd, n);
        if (!buffer) { e->failed = 1; return -1; }
        for (int c = 0; c < e->channels; c++) {
            for (int i = 0; i < n; i++) buffer[c][i] = interleaved[(size_t)(done + i) * (size_t)e->channels + (size_t)c];
        }
        vorbis_analysis_wrote(e->vd, n);
        ogg_drain(e);
        done += n;
    }
    return 0;
}

int mu_ogg_close(void *enc) {
    ogg_enc_t *e = (ogg_enc_t *)enc;
    if (!e) return -1;
    int rc = e->failed ? -1 : 0;
    if (e->fp && !e->failed && e->inited_vi && e->inited_vc && e->inited_vd && e->inited_vb && e->inited_os) {
        vorbis_analysis_wrote(e->vd, 0);
        ogg_drain(e);
    }
    if (e->fp) fflush(e->fp);
    if (e->os && e->inited_os) ogg_stream_clear(e->os);
    if (e->vb && e->inited_vb) vorbis_block_clear(e->vb);
    if (e->vd && e->inited_vd) vorbis_dsp_clear(e->vd);
    if (e->vc && e->inited_vc) vorbis_comment_clear(e->vc);
    if (e->vi && e->inited_vi) vorbis_info_clear(e->vi);
    if (e->fp) fclose(e->fp);
    free(e->vi); free(e->vc); free(e->vd); free(e->vb); free(e->os); free(e->op);
    free(e);
    return rc;
}

/* ------------------------------------------------------------------ */
/* OGG Vorbis decode (vorbisfile)                                     */
/* ------------------------------------------------------------------ */
extern int ov_fopen(const char *, void *) WEAK;
extern void *ov_info(void *, int) WEAK;
extern long ov_read_float(void *, void ***, int, int *) WEAK;
extern int ov_clear(void *) WEAK;

int mu_ogg_decode_available(void) {
    return !((const void *)ov_fopen == NULL || (const void *)ov_read_float == NULL || (const void *)ov_clear == NULL);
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
    if (ov_fopen(path, vf) != 0) { free(vf); return NULL; }
    mu_vorbis_info_t *vi = (mu_vorbis_info_t *)ov_info(vf, -1);
    if (!vi) { ov_clear(vf); free(vf); return NULL; }
    if (channels) *channels = vi->channels;
    if (sample_rate) *sample_rate = (int)vi->rate;
    return vf;
}

long mu_ogg_decode_read(void *dec, float *interleaved, long max_frames) {
    if (!dec) return -1;
    float **pcm = NULL;
    int bs = 0;
    long n = ov_read_float(dec, &pcm, (int)max_frames, &bs);
    if (n <= 0) return n;
    int ch = bs >= 0 ? ((mu_vorbis_info_t *)ov_info(dec, bs))->channels : 1;
    for (long i = 0; i < n; i++) {
        for (int c = 0; c < ch; c++) interleaved[i * ch + c] = pcm[c][i];
    }
    return n;
}

void mu_ogg_decode_close(void *dec) {
    if (!dec) return;
    ov_clear(dec);
    free(dec);
}
