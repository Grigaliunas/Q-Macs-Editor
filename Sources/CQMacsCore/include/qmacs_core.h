#ifndef QMACS_CORE_H
#define QMACS_CORE_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

char *qmacs_core_version(void);
char *qmacs_core_crypto_manifest_json(void);
/* In-place v3 binary envelope. Supply non-overlapping initialized writable
 * storage and a borrowed UTF-8 password. A positive payload_len seals that
 * prefix, 0 opens. Returns result size, -2 for capacity, -1 on failure. */
ptrdiff_t qmacs_core_vault_image(uint8_t *data, size_t size, size_t payload_len,
                                 const uint8_t *password, size_t password_len);
char *qmacs_core_encrypt_buffer(const char *plaintext, const char *password);
char *qmacs_core_decrypt_buffer(const char *envelope_json, const char *password);
char *qmacs_core_create_password_verifier(const char *password);
char *qmacs_core_verify_password(const char *verifier_json, const char *password);
char *qmacs_core_encrypt_mfa_secret(const char *secret, const char *password);
char *qmacs_core_decrypt_mfa_secret(const char *envelope_json, const char *password);
char *qmacs_core_eval_lisp(const char *script, const char *context_json);
char *qmacs_core_validate_rqmod(const char *source);

/* UTF-8 ABI: pointers are borrowed for this call and must cover the supplied
 * length. A NULL pointer is accepted only for length 0. Returned JSON strings
 * are owned by the core and must be released with qmacs_core_free_string.
 * Passwords containing NUL are rejected; document text may contain NUL. */
char *qmacs_core_encrypt_buffer_utf8(const uint8_t *plaintext, size_t plaintext_len, const uint8_t *password, size_t password_len);
char *qmacs_core_decrypt_buffer_utf8(const uint8_t *envelope, size_t envelope_len, const uint8_t *password, size_t password_len);
char *qmacs_core_create_password_verifier_utf8(const uint8_t *password, size_t password_len);
char *qmacs_core_verify_password_utf8(const uint8_t *verifier, size_t verifier_len, const uint8_t *password, size_t password_len);
char *qmacs_core_encrypt_mfa_secret_utf8(const uint8_t *secret, size_t secret_len, const uint8_t *password, size_t password_len);
char *qmacs_core_decrypt_mfa_secret_utf8(const uint8_t *envelope, size_t envelope_len, const uint8_t *password, size_t password_len);
char *qmacs_core_eval_lisp_utf8(const uint8_t *script, size_t script_len, const uint8_t *context, size_t context_len);
char *qmacs_core_validate_rqmod_utf8(const uint8_t *source, size_t source_len);
void qmacs_core_free_string(char *ptr);

#ifdef __cplusplus
}
#endif

#endif
