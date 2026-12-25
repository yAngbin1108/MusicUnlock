#ifndef MU_AES_H
#define MU_AES_H
#include <stdint.h>
#include <stddef.h>

void mu_aes128_expand_key(const uint8_t key[16], uint8_t rk[176]);
void mu_aes128_decrypt_block(const uint8_t rk[176], const uint8_t in[16], uint8_t out[16]);
int mu_aes128_ecb_decrypt(const uint8_t key[16], uint8_t *buf, size_t len);

#endif
