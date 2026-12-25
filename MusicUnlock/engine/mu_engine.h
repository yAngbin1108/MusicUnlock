#ifndef MU_ENGINE_H
#define MU_ENGINE_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* Error codes */
#define MU_OK              0
#define MU_ERR_GENERIC     1
#define MU_ERR_FORMAT      2
#define MU_ERR_NEED_EKEY   3
#define MU_ERR_UNSUPPORTED 4
#define MU_ERR_KEY         5

typedef struct mu_result {
    unsigned char *payload;      /* decrypted audio bytes (malloc) */
    size_t payload_len;
    unsigned char *cover;        /* embedded cover image bytes (malloc) or NULL */
    size_t cover_len;
    char container[8];           /* flac/mp3/ogg/m4a/wav/bin */
    char source[64];             /* e.g. "ncm", "qmc-v2:QTag" */
    char *meta_json;             /* NCM metadata JSON (malloc) or NULL */
    char footer_kind[16];        /* QTag/STag/MusicEx/PcV1Legacy */
    char mid[160];
    char media_filename[256];
    char resource_id[32];
    char error[512];             /* human readable message (UTF-8) */
} mu_result;

void mu_result_init(mu_result *r);
void mu_result_free(mu_result *r);

/* Sniff audio container from a few leading bytes. Returns one of
   "flac","ogg","mp3","wav","m4a","bin". */
const char *mu_sniff_container(const unsigned char *head, size_t len);

/* Decode one encrypted music file.
   path:          file path
   ekey_b64:      optional manual QMC EKey (base64 string) or NULL
   kgm_key_path:  path to decompressed kugou public key (raw bytes) or NULL
   Returns MU_OK on success. On MU_ERR_NEED_EKEY the footer info fields
   (footer_kind / mid / media_filename / resource_id) are filled so the
   caller can resolve an EKey and retry.
*/
int mu_decode_file(const char *path, const char *ekey_b64,
                   const char *kgm_key_path, mu_result *out);

/* Returns 1 if the file's leading/trailing bytes look like a supported
   encrypted format (used for drag-and-drop filtering). */
int mu_is_supported_file(const char *path);

#ifdef __cplusplus
}
#endif

#endif
