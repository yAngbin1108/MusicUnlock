#ifndef MU_ENCODERS_H
#define MU_ENCODERS_H

#ifdef __cplusplus
extern "C" {
#endif

/* ---- MP3 (LAME) ---- */
int mu_mp3_available(void);
void *mu_mp3_open(const char *path, int channels, int sample_rate, int bitrate_kbps);
int mu_mp3_write(void *enc, const float *interleaved, int frames);
int mu_mp3_close(void *enc);

/* ---- OGG Vorbis encode ---- */
int mu_ogg_available(void);
void *mu_ogg_open(const char *path, int channels, int sample_rate, float quality);
int mu_ogg_write(void *enc, const float *interleaved, int frames);
int mu_ogg_close(void *enc);

/* ---- OGG Vorbis decode ---- */
int mu_ogg_decode_available(void);
void *mu_ogg_decode_open(const char *path, int *channels, int *sample_rate);
long mu_ogg_decode_read(void *dec, float *interleaved, long max_frames);
void mu_ogg_decode_close(void *dec);

#ifdef __cplusplus
}
#endif

#endif
