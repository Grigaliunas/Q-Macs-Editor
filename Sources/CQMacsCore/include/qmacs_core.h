#ifndef QMACS_CORE_H
#define QMACS_CORE_H

#ifdef __cplusplus
extern "C" {
#endif

char *qmacs_core_version(void);
char *qmacs_core_crypto_manifest_json(void);
char *qmacs_core_encrypt_buffer(const char *plaintext, const char *password);
char *qmacs_core_decrypt_buffer(const char *envelope_json, const char *password);
char *qmacs_core_create_password_verifier(const char *password);
char *qmacs_core_verify_password(const char *verifier_json, const char *password);
char *qmacs_core_encrypt_mfa_secret(const char *secret, const char *password);
char *qmacs_core_decrypt_mfa_secret(const char *envelope_json, const char *password);
char *qmacs_core_eval_lisp(const char *script, const char *context_json);
char *qmacs_core_validate_rqmod(const char *source);
void qmacs_core_free_string(char *ptr);

#ifdef __cplusplus
}
#endif

#endif
