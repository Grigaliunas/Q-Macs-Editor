use std::ffi::{CStr, CString};
use std::os::raw::c_char;

use argon2::{Algorithm, Argon2, Params, Version};
use base64::{engine::general_purpose::STANDARD as BASE64, Engine as _};
use chacha20poly1305::aead::{Aead, KeyInit};
use chacha20poly1305::{Key, XChaCha20Poly1305, XNonce};
use rand_core::{OsRng, RngCore};
use serde::{Deserialize, Serialize};
use serde_json::json;
use zeroize::{Zeroize, Zeroizing};

mod vault_image;

const CORE_VERSION: &str = env!("CARGO_PKG_VERSION");
const BUFFER_AAD: &[u8] = b"qmacs-buffer-v1";
const PASSWORD_VERIFIER_AAD: &[u8] = b"qmacs-master-password-verifier-v1";
const PASSWORD_VERIFIER_PAYLOAD: &[u8] = b"qmacs-master-password-verifier:v1";
const MFA_SECRET_AAD: &[u8] = b"qmacs-mfa-secret-v1";
const SYMMETRIC_ALGORITHM: &str = "XChaCha20-Poly1305";
const KDF_ALGORITHM: &str = "Argon2id(m=64MiB,t=3,p=1)";
const MAX_PAYLOAD_BYTES: usize = 16 * 1024 * 1024;
const MAX_FFI_INPUT_BYTES: usize = 32 * 1024 * 1024;
const MAX_PASSWORD_BYTES: usize = 4096;
const MAX_SCRIPT_BYTES: usize = 256 * 1024;
const MAX_TOKENS: usize = 65_536;
const MAX_PARSE_DEPTH: usize = 128;

#[derive(Serialize)]
struct FfiResult {
    ok: bool,
    value: Option<String>,
    error: Option<String>,
}

#[derive(Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct AlgorithmSuite {
    symmetric: String,
    kdf: String,
    aad: String,
}

#[derive(Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct EncryptionEnvelope {
    version: u8,
    algorithms: AlgorithmSuite,
    salt: String,
    nonce: String,
    ciphertext: String,
}

#[derive(Deserialize)]
struct LispContext {
    buffers: Vec<LispBuffer>,
}

#[derive(Deserialize)]
struct LispBuffer {
    title: String,
    text: String,
    tags: Vec<String>,
}

#[derive(Serialize)]
struct RqmodValidation {
    valid: bool,
    audit_name: Option<String>,
    sections: Vec<String>,
    outputs: Vec<String>,
    artifacts: Vec<String>,
    warnings: Vec<String>,
}

#[derive(Clone, Debug, PartialEq)]
enum Expr {
    List(Vec<Expr>),
    Atom(String),
    Str(String),
    Num(f64),
}

#[derive(Clone, Debug, PartialEq)]
enum LispValue {
    Number(f64),
    String(String),
    List(Vec<LispValue>),
}

impl LispValue {
    fn render(&self) -> String {
        match self {
            LispValue::Number(value) => {
                if value.fract() == 0.0 {
                    format!("{}", *value as i64)
                } else {
                    value.to_string()
                }
            }
            LispValue::String(value) => value.clone(),
            LispValue::List(values) => values
                .iter()
                .map(LispValue::render)
                .collect::<Vec<_>>()
                .join("\n"),
        }
    }
}

#[no_mangle]
pub extern "C" fn qmacs_core_version() -> *mut c_char {
    to_c_string(CORE_VERSION.to_string())
}

#[no_mangle]
pub extern "C" fn qmacs_core_crypto_manifest_json() -> *mut c_char {
    to_c_string(
        json!({
            "core_version": CORE_VERSION,
            "symmetric": "XChaCha20-Poly1305",
            "kdf": "Argon2id, m=64 MiB, t=3, p=1",
            "kem": "ML-KEM-1024 for v3 vault images",
            "signatures": "ML-DSA verification gate reserved",
            "storage": "Fixed-size v3 images and legacy encrypted archives",
            "passwords": "Master password is never stored; Argon2id verifier and XChaCha20-Poly1305 vault rewrap active",
            "lisp_core": "Embedded Rust Lisp evaluator active",
            "rqmod": "RQmod syntax validator active",
            "enforcement": "ML-KEM is required for v3 images. Legacy vaults use password encryption.",
            "production_ready": false
        })
        .to_string(),
    )
}

#[no_mangle]
pub extern "C" fn qmacs_core_encrypt_buffer(
    plaintext: *const c_char,
    password: *const c_char,
) -> *mut c_char {
    let result = read_cstr(plaintext)
        .and_then(|plain| read_cstr(password).map(|pass| (plain, pass)))
        .and_then(|(plain, pass)| encrypt_buffer(plain.as_bytes(), &pass));

    to_c_string(ffi_result(result))
}

#[no_mangle]
pub extern "C" fn qmacs_core_decrypt_buffer(
    envelope_json: *const c_char,
    password: *const c_char,
) -> *mut c_char {
    let result = read_cstr(envelope_json)
        .and_then(|envelope| read_cstr(password).map(|pass| (envelope, pass)))
        .and_then(|(envelope, pass)| decrypt_buffer(&envelope, &pass));

    to_c_string(ffi_result(result))
}

#[no_mangle]
pub extern "C" fn qmacs_core_create_password_verifier(password: *const c_char) -> *mut c_char {
    let result = read_cstr(password).and_then(|pass| create_password_verifier(&pass));

    to_c_string(ffi_result(result))
}

#[no_mangle]
pub extern "C" fn qmacs_core_verify_password(
    verifier_json: *const c_char,
    password: *const c_char,
) -> *mut c_char {
    let result = read_cstr(verifier_json)
        .and_then(|verifier| read_cstr(password).map(|pass| (verifier, pass)))
        .and_then(|(verifier, pass)| verify_password(&verifier, &pass));

    to_c_string(ffi_result(result))
}

#[no_mangle]
pub extern "C" fn qmacs_core_encrypt_mfa_secret(
    secret: *const c_char,
    password: *const c_char,
) -> *mut c_char {
    let result = read_cstr(secret)
        .and_then(|secret| read_cstr(password).map(|pass| (secret, pass)))
        .and_then(|(secret, pass)| encrypt_mfa_secret(&secret, &pass));

    to_c_string(ffi_result(result))
}

#[no_mangle]
pub extern "C" fn qmacs_core_decrypt_mfa_secret(
    envelope_json: *const c_char,
    password: *const c_char,
) -> *mut c_char {
    let result = read_cstr(envelope_json)
        .and_then(|envelope| read_cstr(password).map(|pass| (envelope, pass)))
        .and_then(|(envelope, pass)| decrypt_mfa_secret(&envelope, &pass));

    to_c_string(ffi_result(result))
}

#[no_mangle]
pub extern "C" fn qmacs_core_eval_lisp(
    script: *const c_char,
    context_json: *const c_char,
) -> *mut c_char {
    let result = read_cstr(script)
        .and_then(|source| read_cstr(context_json).map(|context| (source, context)))
        .and_then(|(source, context)| eval_lisp(&source, &context));

    to_c_string(ffi_result(result))
}

#[no_mangle]
pub extern "C" fn qmacs_core_validate_rqmod(source: *const c_char) -> *mut c_char {
    let result = read_cstr(source).and_then(|source| validate_rqmod(&source));

    to_c_string(ffi_result(result))
}

// Length-aware UTF-8 entry points preserve embedded NUL in document text. The
// legacy C-string exports remain available for existing clients, but new clients
// must use these exports for every caller-controlled string.
#[no_mangle]
pub extern "C" fn qmacs_core_encrypt_buffer_utf8(
    plaintext: *const u8,
    plaintext_len: usize,
    password: *const u8,
    password_len: usize,
) -> *mut c_char {
    let result = read_utf8(plaintext, plaintext_len)
        .and_then(|plain| read_utf8(password, password_len).map(|pass| (plain, pass)))
        .and_then(|(plain, pass)| encrypt_buffer(plain.as_bytes(), &pass));
    to_c_string(ffi_result(result))
}

#[no_mangle]
pub extern "C" fn qmacs_core_decrypt_buffer_utf8(
    envelope: *const u8,
    envelope_len: usize,
    password: *const u8,
    password_len: usize,
) -> *mut c_char {
    let result = read_utf8(envelope, envelope_len)
        .and_then(|value| read_utf8(password, password_len).map(|pass| (value, pass)))
        .and_then(|(value, pass)| decrypt_buffer(&value, &pass));
    to_c_string(ffi_result(result))
}

#[no_mangle]
pub extern "C" fn qmacs_core_create_password_verifier_utf8(
    password: *const u8,
    password_len: usize,
) -> *mut c_char {
    let result = read_utf8(password, password_len).and_then(|pass| create_password_verifier(&pass));
    to_c_string(ffi_result(result))
}

#[no_mangle]
pub extern "C" fn qmacs_core_verify_password_utf8(
    verifier: *const u8,
    verifier_len: usize,
    password: *const u8,
    password_len: usize,
) -> *mut c_char {
    let result = read_utf8(verifier, verifier_len)
        .and_then(|value| read_utf8(password, password_len).map(|pass| (value, pass)))
        .and_then(|(value, pass)| verify_password(&value, &pass));
    to_c_string(ffi_result(result))
}

#[no_mangle]
pub extern "C" fn qmacs_core_encrypt_mfa_secret_utf8(
    secret: *const u8,
    secret_len: usize,
    password: *const u8,
    password_len: usize,
) -> *mut c_char {
    let result = read_utf8(secret, secret_len)
        .and_then(|value| read_utf8(password, password_len).map(|pass| (value, pass)))
        .and_then(|(value, pass)| encrypt_mfa_secret(&value, &pass));
    to_c_string(ffi_result(result))
}

#[no_mangle]
pub extern "C" fn qmacs_core_decrypt_mfa_secret_utf8(
    envelope: *const u8,
    envelope_len: usize,
    password: *const u8,
    password_len: usize,
) -> *mut c_char {
    let result = read_utf8(envelope, envelope_len)
        .and_then(|value| read_utf8(password, password_len).map(|pass| (value, pass)))
        .and_then(|(value, pass)| decrypt_mfa_secret(&value, &pass));
    to_c_string(ffi_result(result))
}

#[no_mangle]
pub extern "C" fn qmacs_core_eval_lisp_utf8(
    script: *const u8,
    script_len: usize,
    context: *const u8,
    context_len: usize,
) -> *mut c_char {
    let result = read_utf8(script, script_len)
        .and_then(|value| read_utf8(context, context_len).map(|context| (value, context)))
        .and_then(|(value, context)| eval_lisp(&value, &context));
    to_c_string(ffi_result(result))
}

#[no_mangle]
pub extern "C" fn qmacs_core_validate_rqmod_utf8(
    source: *const u8,
    source_len: usize,
) -> *mut c_char {
    let result = read_utf8(source, source_len).and_then(|value| validate_rqmod(&value));
    to_c_string(ffi_result(result))
}

#[no_mangle]
/// Release an owned JSON/result string allocated by this core.
///
/// # Safety
/// `ptr` must be null or an unmodified pointer returned by a `qmacs_core_*`
/// function. A nonnull allocation must be released exactly once and must not be
/// read after this call. Pointers allocated by the caller are not accepted.
pub unsafe extern "C" fn qmacs_core_free_string(ptr: *mut c_char) {
    if !ptr.is_null() {
        unsafe {
            // Decryption results can contain plaintext. Wipe the owned allocation
            // before releasing it; the caller must only pass pointers from this ABI.
            let mut bytes = CString::from_raw(ptr).into_bytes_with_nul();
            bytes.zeroize();
        }
    }
}

fn encrypt_buffer(plaintext: &[u8], password: &str) -> Result<String, String> {
    encrypt_payload(plaintext, password, BUFFER_AAD, "qmacs-buffer-v1")
}

fn decrypt_buffer(envelope_json: &str, password: &str) -> Result<String, String> {
    decrypt_payload(envelope_json, password, BUFFER_AAD)
}

fn create_password_verifier(password: &str) -> Result<String, String> {
    encrypt_payload(
        PASSWORD_VERIFIER_PAYLOAD,
        password,
        PASSWORD_VERIFIER_AAD,
        "qmacs-master-password-verifier-v1",
    )
}

fn verify_password(verifier_json: &str, password: &str) -> Result<String, String> {
    let plaintext = decrypt_payload(verifier_json, password, PASSWORD_VERIFIER_AAD)?;
    if plaintext.as_bytes() == PASSWORD_VERIFIER_PAYLOAD {
        Ok("verified".to_string())
    } else {
        Err("password verifier mismatch".to_string())
    }
}

fn encrypt_mfa_secret(secret: &str, password: &str) -> Result<String, String> {
    encrypt_payload(
        secret.as_bytes(),
        password,
        MFA_SECRET_AAD,
        "qmacs-mfa-secret-v1",
    )
}

fn decrypt_mfa_secret(envelope_json: &str, password: &str) -> Result<String, String> {
    decrypt_payload(envelope_json, password, MFA_SECRET_AAD)
}

fn encrypt_payload(
    plaintext: &[u8],
    password: &str,
    aad: &[u8],
    aad_label: &str,
) -> Result<String, String> {
    validate_password(password)?;
    if plaintext.len() > MAX_PAYLOAD_BYTES {
        return Err("payload exceeds the 16 MiB limit".to_string());
    }

    let mut salt = [0_u8; 16];
    let mut nonce = [0_u8; 24];
    OsRng.fill_bytes(&mut salt);
    OsRng.fill_bytes(&mut nonce);

    let key = Zeroizing::new(derive_key(password, &salt)?);
    let cipher = XChaCha20Poly1305::new(Key::from_slice(key.as_ref()));
    let ciphertext = cipher
        .encrypt(
            XNonce::from_slice(&nonce),
            chacha20poly1305::aead::Payload {
                msg: plaintext,
                aad,
            },
        )
        .map_err(|_| "encryption failed".to_string())?;

    let envelope = EncryptionEnvelope {
        version: 1,
        algorithms: AlgorithmSuite {
            symmetric: SYMMETRIC_ALGORITHM.to_string(),
            kdf: KDF_ALGORITHM.to_string(),
            aad: aad_label.to_string(),
        },
        salt: BASE64.encode(salt),
        nonce: BASE64.encode(nonce),
        ciphertext: BASE64.encode(ciphertext),
    };

    serde_json::to_string_pretty(&envelope).map_err(|error| error.to_string())
}

fn decrypt_payload(
    envelope_json: &str,
    password: &str,
    expected_aad: &[u8],
) -> Result<String, String> {
    validate_password(password)?;
    if envelope_json.len() > MAX_FFI_INPUT_BYTES {
        return Err("envelope exceeds the size limit".to_string());
    }

    let envelope: EncryptionEnvelope =
        serde_json::from_str(envelope_json).map_err(|error| error.to_string())?;
    if envelope.version != 1 {
        return Err("unsupported envelope version".to_string());
    }
    if envelope.algorithms.symmetric != SYMMETRIC_ALGORITHM
        || envelope.algorithms.kdf != KDF_ALGORITHM
        || envelope.algorithms.aad.as_bytes() != expected_aad
    {
        return Err("unsupported or mismatched envelope algorithms".to_string());
    }

    let salt = BASE64
        .decode(envelope.salt)
        .map_err(|error| error.to_string())?;
    let nonce = BASE64
        .decode(envelope.nonce)
        .map_err(|error| error.to_string())?;
    let ciphertext = BASE64
        .decode(envelope.ciphertext)
        .map_err(|error| error.to_string())?;

    if salt.len() != 16 {
        return Err("invalid salt length".to_string());
    }
    if nonce.len() != 24 {
        return Err("invalid nonce length".to_string());
    }
    if ciphertext.len() < 16 || ciphertext.len() > MAX_PAYLOAD_BYTES + 16 {
        return Err("invalid ciphertext length".to_string());
    }

    let key = Zeroizing::new(derive_key(password, &salt)?);
    let cipher = XChaCha20Poly1305::new(Key::from_slice(key.as_ref()));
    let plaintext = cipher
        .decrypt(
            XNonce::from_slice(&nonce),
            chacha20poly1305::aead::Payload {
                msg: ciphertext.as_slice(),
                aad: expected_aad,
            },
        )
        .map_err(|_| "decryption failed".to_string())?;

    String::from_utf8(plaintext).map_err(|error| error.to_string())
}

fn validate_password(password: &str) -> Result<(), String> {
    if password.is_empty() {
        return Err("master password is required".to_string());
    }
    if password.contains('\0') {
        return Err("password must not contain NUL characters".to_string());
    }
    if password.len() > MAX_PASSWORD_BYTES {
        return Err("password exceeds the 4096-byte limit".to_string());
    }
    Ok(())
}

fn derive_key(password: &str, salt: &[u8]) -> Result<[u8; 32], String> {
    let params = Params::new(64 * 1024, 3, 1, Some(32)).map_err(|error| error.to_string())?;
    let argon2 = Argon2::new(Algorithm::Argon2id, Version::V0x13, params);
    let mut key = Zeroizing::new([0_u8; 32]);
    argon2
        .hash_password_into(password.as_bytes(), salt, key.as_mut())
        .map_err(|error| error.to_string())?;
    Ok(*key)
}

fn eval_lisp(source: &str, context_json: &str) -> Result<String, String> {
    if source.len() > MAX_SCRIPT_BYTES || context_json.len() > MAX_PAYLOAD_BYTES {
        return Err("Lisp input exceeds the size limit".to_string());
    }
    let context: LispContext =
        serde_json::from_str(context_json).map_err(|error| format!("context: {error}"))?;
    let tokens = tokenize(source)?;
    let (expr, consumed) = parse_expr(&tokens, 0)?;
    if consumed != tokens.len() {
        return Err("unexpected tokens after expression".to_string());
    }
    eval_expr(&expr, &context).map(|value| value.render())
}

#[derive(Debug, PartialEq)]
enum RqToken {
    Word(String),
    StringLiteral(String),
    Symbol(char),
}

fn validate_rqmod(source: &str) -> Result<String, String> {
    if source.len() > MAX_SCRIPT_BYTES {
        return Err("RQmod input exceeds the size limit".to_string());
    }
    let tokens = tokenize_rqmod(source)?;
    let audit_name = match tokens.as_slice() {
        [RqToken::Word(keyword), RqToken::StringLiteral(name), RqToken::Symbol('{'), ..]
            if keyword == "audit" && !name.trim().is_empty() =>
        {
            Some(name.clone())
        }
        _ => None,
    };
    let has_word = |needle: &str| {
        tokens
            .iter()
            .any(|token| matches!(token, RqToken::Word(word) if word == needle))
    };
    let targets = rq_has_declaration(&tokens, &["targets", "=", "["]);
    let layers = rq_has_declaration(&tokens, &["layers", "{"]);
    let score = rq_has_declaration(&tokens, &["score", "qars_ni", "{"]);
    let mut sections = Vec::new();
    let mut outputs = Vec::new();
    let mut artifacts = vec!["resilq-ir.json".to_string()];
    let mut warnings = Vec::new();

    for (needle, label) in [
        ("targets", "targets"),
        ("layers", "layers"),
        ("transit", "layer:transit"),
        ("use", "layer:use"),
        ("rest", "layer:rest"),
        ("score", "score"),
        ("qars_ni", "score:qars_ni"),
        ("mosca", "score:mosca"),
        ("backend", "backend"),
        ("quantum", "backend:quantum"),
        ("output", "output"),
    ] {
        if has_word(needle) {
            sections.push(label.to_string());
        }
    }
    for format in ["json", "cbom", "pdf", "qasm", "qasm2"] {
        if has_word(format) {
            outputs.push(format.to_string());
        }
    }
    if targets {
        artifacts.push("audit-job.json".to_string());
    }
    if score {
        artifacts.push("qars-input.json".to_string());
    }
    if has_word("cbom") {
        artifacts.push("cbom.json".to_string());
    }
    if has_word("qasm") || has_word("qasm2") {
        artifacts.push("spinq.qasm".to_string());
    }
    if has_word("output") || has_word("backend") {
        artifacts.push("manifest.json".to_string());
    }

    if audit_name.is_none() {
        warnings.push("missing `audit \"name\" { ... }` block".to_string());
    }
    if !targets {
        warnings.push("missing top-level `targets = [...]` declaration".to_string());
    }
    if !layers {
        warnings.push("missing top-level `layers { ... }` block".to_string());
    }
    if !score {
        warnings.push("missing top-level `score qars_ni { ... }` block".to_string());
    }
    if !has_word("output") {
        warnings.push("optional `output { formats = [...] }` block not declared".to_string());
    }

    let mut stack = Vec::new();
    let mut balanced = true;
    for (index, token) in tokens.iter().enumerate() {
        if let RqToken::Symbol(symbol) = token {
            match symbol {
                '{' | '[' | '(' => {
                    stack.push(*symbol);
                    if stack.len() > MAX_PARSE_DEPTH {
                        return Err("RQmod nesting exceeds the depth limit".to_string());
                    }
                }
                '}' | ']' | ')' => {
                    let expected = match symbol {
                        '}' => '{',
                        ']' => '[',
                        _ => '(',
                    };
                    if stack.pop() != Some(expected) {
                        balanced = false;
                        break;
                    }
                    if stack.is_empty() && index + 1 != tokens.len() {
                        balanced = false;
                        warnings.push("content outside the audit block".to_string());
                        break;
                    }
                }
                _ => (),
            }
        }
    }
    balanced &= stack.is_empty();
    if !balanced {
        warnings.push("unbalanced or out-of-order delimiters".to_string());
    }
    let valid = audit_name.is_some() && targets && layers && score && balanced;
    serde_json::to_string_pretty(&RqmodValidation {
        valid,
        audit_name,
        sections,
        outputs,
        artifacts,
        warnings,
    })
    .map_err(|error| error.to_string())
}

fn rq_has_declaration(tokens: &[RqToken], pattern: &[&str]) -> bool {
    let mut depth = 0_i32;
    for (index, token) in tokens.iter().enumerate() {
        if depth == 1
            && tokens
                .get(index..index + pattern.len())
                .is_some_and(|candidate| {
                    candidate
                        .iter()
                        .zip(pattern)
                        .all(|(token, expected)| match token {
                            RqToken::Word(word) => word == expected,
                            RqToken::Symbol(symbol) => {
                                expected.len() == 1 && expected.starts_with(*symbol)
                            }
                            RqToken::StringLiteral(_) => false,
                        })
                })
        {
            return true;
        }
        if matches!(token, RqToken::Symbol('{')) {
            depth += 1;
        }
        if matches!(token, RqToken::Symbol('}')) {
            depth -= 1;
        }
    }
    false
}

fn tokenize_rqmod(source: &str) -> Result<Vec<RqToken>, String> {
    let mut tokens = Vec::new();
    let mut chars = source.chars().peekable();
    while let Some(ch) = chars.next() {
        match ch {
            ch if ch.is_whitespace() => (),
            '#' => {
                for ch in chars.by_ref() {
                    if ch == '\n' {
                        break;
                    }
                }
            }
            '/' if chars.peek() == Some(&'/') => {
                chars.next();
                for ch in chars.by_ref() {
                    if ch == '\n' {
                        break;
                    }
                }
            }
            '/' if chars.peek() == Some(&'*') => {
                chars.next();
                let mut closed = false;
                while let Some(ch) = chars.next() {
                    if ch == '*' && chars.peek() == Some(&'/') {
                        chars.next();
                        closed = true;
                        break;
                    }
                }
                if !closed {
                    return Err("unterminated RQmod comment".to_string());
                }
            }
            '"' => {
                let mut value = String::new();
                let mut closed = false;
                while let Some(ch) = chars.next() {
                    match ch {
                        '"' => {
                            closed = true;
                            break;
                        }
                        '\\' => {
                            let escaped = chars
                                .next()
                                .ok_or_else(|| "unterminated RQmod escape".to_string())?;
                            value.push(match escaped {
                                'n' => '\n',
                                'r' => '\r',
                                't' => '\t',
                                '"' | '\\' => escaped,
                                _ => return Err("unsupported RQmod escape".to_string()),
                            });
                        }
                        _ => value.push(ch),
                    }
                }
                if !closed {
                    return Err("unterminated RQmod string".to_string());
                }
                tokens.push(RqToken::StringLiteral(value));
            }
            ch if ch.is_alphanumeric() || matches!(ch, '_' | '-' | '.') => {
                let mut word = ch.to_string();
                while chars
                    .peek()
                    .is_some_and(|ch| ch.is_alphanumeric() || matches!(ch, '_' | '-' | '.'))
                {
                    word.push(chars.next().expect("peeked a character"));
                }
                tokens.push(RqToken::Word(word));
            }
            '\0' => return Err("RQmod source contains NUL".to_string()),
            other => tokens.push(RqToken::Symbol(other)),
        }
        if tokens.len() > MAX_TOKENS {
            return Err("too many RQmod tokens".to_string());
        }
    }
    Ok(tokens)
}

fn eval_expr(expr: &Expr, context: &LispContext) -> Result<LispValue, String> {
    match expr {
        Expr::Num(value) => Ok(LispValue::Number(*value)),
        Expr::Str(value) => Ok(LispValue::String(value.clone())),
        Expr::Atom(value) => Err(format!("unbound symbol `{value}`")),
        Expr::List(items) => {
            let Some(Expr::Atom(symbol)) = items.first() else {
                return Err("list must start with a symbol".to_string());
            };
            if matches!(
                symbol.as_str(),
                "count-buffers" | "list-titles" | "word-count" | "crypto-status"
            ) && items.len() != 1
            {
                return Err(format!("{symbol} expects no arguments"));
            }
            if symbol == "find-tag" && items.len() != 2 {
                return Err("find-tag expects one string argument".to_string());
            }

            match symbol.as_str() {
                "+" | "-" | "*" | "/" => eval_arithmetic(symbol, &items[1..], context),
                "count-buffers" => Ok(LispValue::Number(context.buffers.len() as f64)),
                "list-titles" => Ok(LispValue::List(
                    context
                        .buffers
                        .iter()
                        .map(|buffer| LispValue::String(buffer.title.clone()))
                        .collect(),
                )),
                "word-count" => {
                    let total = context
                        .buffers
                        .iter()
                        .map(|buffer| buffer.text.split_whitespace().count())
                        .sum::<usize>();
                    Ok(LispValue::Number(total as f64))
                }
                "find-tag" => {
                    let tag = expect_string(items.get(1), "find-tag")?;
                    Ok(LispValue::List(
                        context
                            .buffers
                            .iter()
                            .filter(|buffer| buffer.tags.iter().any(|candidate| candidate == &tag))
                            .map(|buffer| LispValue::String(buffer.title.clone()))
                            .collect(),
                    ))
                }
                "crypto-status" => Ok(LispValue::String(
                    "Argon2id + XChaCha20-Poly1305, ML-KEM-1024 for v3 images".to_string(),
                )),
                other => Err(format!("unknown function `{other}`")),
            }
        }
    }
}

fn eval_arithmetic(
    symbol: &str,
    args: &[Expr],
    context: &LispContext,
) -> Result<LispValue, String> {
    let mut values = args
        .iter()
        .map(|expr| match eval_expr(expr, context)? {
            LispValue::Number(value) => Ok(value),
            _ => Err("arithmetic expects numbers".to_string()),
        })
        .collect::<Result<Vec<_>, _>>()?;

    if values.is_empty() {
        return Err("arithmetic expects at least one number".to_string());
    }

    let first = values.remove(0);
    let value = match symbol {
        "+" => values.into_iter().fold(first, |acc, value| acc + value),
        "-" => values.into_iter().fold(first, |acc, value| acc - value),
        "*" => values.into_iter().fold(first, |acc, value| acc * value),
        "/" => values.into_iter().try_fold(first, |acc, value| {
            if value == 0.0 {
                Err("division by zero".to_string())
            } else {
                Ok(acc / value)
            }
        })?,
        _ => unreachable!(),
    };

    if !value.is_finite() {
        return Err("arithmetic result must be finite".to_string());
    }
    Ok(LispValue::Number(value))
}

fn expect_string(value: Option<&Expr>, function_name: &str) -> Result<String, String> {
    match value {
        Some(Expr::Str(value)) => Ok(value.clone()),
        _ => Err(format!("{function_name} expects a string argument")),
    }
}

fn tokenize(source: &str) -> Result<Vec<String>, String> {
    let mut tokens = Vec::new();
    let mut current = String::new();
    let mut chars = source.chars().peekable();

    while let Some(ch) = chars.next() {
        match ch {
            '(' | ')' => {
                flush_token(&mut current, &mut tokens);
                tokens.push(ch.to_string());
            }
            '"' => {
                flush_token(&mut current, &mut tokens);
                let mut value = String::new();
                let mut closed = false;
                while let Some(next) = chars.next() {
                    match next {
                        '"' => {
                            closed = true;
                            break;
                        }
                        '\\' => {
                            let escaped = chars
                                .next()
                                .ok_or_else(|| "unterminated string escape".to_string())?;
                            value.push(match escaped {
                                'n' => '\n',
                                'r' => '\r',
                                't' => '\t',
                                '"' | '\\' => escaped,
                                _ => return Err("unsupported string escape".to_string()),
                            });
                        }
                        _ => value.push(next),
                    }
                }
                if !closed {
                    return Err("unterminated string".to_string());
                }
                tokens.push(format!("\"{value}\""));
            }
            ch if ch.is_whitespace() => flush_token(&mut current, &mut tokens),
            _ => current.push(ch),
        }
        if tokens.len() > MAX_TOKENS {
            return Err("too many Lisp tokens".to_string());
        }
    }

    flush_token(&mut current, &mut tokens);
    Ok(tokens)
}

fn flush_token(current: &mut String, tokens: &mut Vec<String>) {
    if !current.is_empty() {
        tokens.push(std::mem::take(current));
    }
}

fn parse_expr(tokens: &[String], index: usize) -> Result<(Expr, usize), String> {
    parse_expr_at_depth(tokens, index, 0)
}

fn parse_expr_at_depth(
    tokens: &[String],
    index: usize,
    depth: usize,
) -> Result<(Expr, usize), String> {
    if depth > MAX_PARSE_DEPTH {
        return Err("Lisp nesting exceeds the depth limit".to_string());
    }
    let Some(token) = tokens.get(index) else {
        return Err("unexpected end of input".to_string());
    };

    if token == "(" {
        let mut items = Vec::new();
        let mut cursor = index + 1;
        while let Some(next) = tokens.get(cursor) {
            if next == ")" {
                return Ok((Expr::List(items), cursor + 1));
            }
            let (expr, next_cursor) = parse_expr_at_depth(tokens, cursor, depth + 1)?;
            items.push(expr);
            cursor = next_cursor;
        }
        Err("unclosed list".to_string())
    } else if token == ")" {
        Err("unexpected closing paren".to_string())
    } else if token.starts_with('"') && token.ends_with('"') {
        Ok((Expr::Str(token[1..token.len() - 1].to_string()), index + 1))
    } else if let Ok(value) = token.parse::<f64>() {
        if !value.is_finite() {
            return Err("numbers must be finite".to_string());
        }
        Ok((Expr::Num(value), index + 1))
    } else {
        Ok((Expr::Atom(token.clone()), index + 1))
    }
}

fn read_cstr(ptr: *const c_char) -> Result<Zeroizing<String>, String> {
    if ptr.is_null() {
        return Err("null pointer".to_string());
    }

    let cstr = unsafe { CStr::from_ptr(ptr) };
    if cstr.to_bytes().len() > MAX_FFI_INPUT_BYTES {
        return Err("FFI input exceeds the size limit".to_string());
    }
    cstr.to_str()
        .map(|value| Zeroizing::new(value.to_string()))
        .map_err(|error| error.to_string())
}

fn read_utf8(ptr: *const u8, len: usize) -> Result<Zeroizing<String>, String> {
    if len > MAX_FFI_INPUT_BYTES {
        return Err("FFI input exceeds the size limit".to_string());
    }
    if len == 0 {
        return Ok(Zeroizing::new(String::new()));
    }
    if ptr.is_null() {
        return Err("null pointer for nonempty UTF-8 input".to_string());
    }
    // The ABI requires a valid allocation containing at least len bytes. It is
    // borrowed only for this call, then copied into an owned, zeroizing string.
    let bytes = unsafe { std::slice::from_raw_parts(ptr, len) };
    std::str::from_utf8(bytes)
        .map(|value| Zeroizing::new(value.to_string()))
        .map_err(|error| error.to_string())
}

fn ffi_result(result: Result<String, String>) -> String {
    let mut payload = match result {
        Ok(value) => FfiResult {
            ok: true,
            value: Some(value),
            error: None,
        },
        Err(error) => FfiResult {
            ok: false,
            value: None,
            error: Some(error),
        },
    };

    let serialized = serde_json::to_string(&payload).unwrap_or_else(|error| {
        format!(
            "{{\"ok\":false,\"value\":null,\"error\":\"failed to serialize result: {}\"}}",
            error
        )
    });
    if let Some(value) = payload.value.as_mut() {
        value.zeroize();
    }
    serialized
}

fn to_c_string(value: String) -> *mut c_char {
    match CString::new(value) {
        Ok(cstring) => cstring.into_raw(),
        Err(_) => CString::new("{\"ok\":false,\"error\":\"interior nul byte\"}")
            .expect("literal has no nul")
            .into_raw(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn decode_ffi(pointer: *mut c_char) -> serde_json::Value {
        assert!(!pointer.is_null());
        let result = unsafe { CStr::from_ptr(pointer) }
            .to_str()
            .unwrap()
            .to_string();
        unsafe { qmacs_core_free_string(pointer) };
        serde_json::from_str(&result).unwrap()
    }

    #[test]
    fn encrypts_and_decrypts_buffer() {
        let envelope = encrypt_buffer(b"quantum-safe notes", "correct horse").unwrap();
        let plaintext = decrypt_buffer(&envelope, "correct horse").unwrap();
        assert_eq!(plaintext, "quantum-safe notes");
    }

    #[test]
    fn verifies_master_password_without_storing_it() {
        let verifier = create_password_verifier("correct horse").unwrap();
        assert!(!verifier.contains("correct horse"));
        assert_eq!(
            verify_password(&verifier, "correct horse").unwrap(),
            "verified"
        );
        assert!(verify_password(&verifier, "wrong horse").is_err());
    }

    #[test]
    fn protects_mfa_secret_with_separate_aad() {
        let envelope = encrypt_mfa_secret("JBSWY3DPEHPK3PXP", "correct horse").unwrap();
        assert!(!envelope.contains("JBSWY3DPEHPK3PXP"));
        assert_eq!(
            decrypt_mfa_secret(&envelope, "correct horse").unwrap(),
            "JBSWY3DPEHPK3PXP"
        );
        assert!(decrypt_buffer(&envelope, "correct horse").is_err());
    }

    #[test]
    fn utf8_ffi_preserves_embedded_nul_in_document_text() {
        let plaintext = b"before\0after";
        let password = b"test-passphrase";
        let encrypted = decode_ffi(qmacs_core_encrypt_buffer_utf8(
            plaintext.as_ptr(),
            plaintext.len(),
            password.as_ptr(),
            password.len(),
        ));
        assert_eq!(encrypted["ok"], true);
        let envelope = encrypted["value"].as_str().unwrap();
        let decrypted = decode_ffi(qmacs_core_decrypt_buffer_utf8(
            envelope.as_ptr(),
            envelope.len(),
            password.as_ptr(),
            password.len(),
        ));
        assert_eq!(decrypted["value"], "before\0after");
    }

    #[test]
    fn rejects_nul_passwords_and_invalid_ffi_inputs() {
        assert!(create_password_verifier("x\0long-but-ignored-suffix").is_err());
        assert!(validate_password(&"x".repeat(MAX_PASSWORD_BYTES + 1)).is_err());
        let invalid_utf8 = [0xff];
        assert_eq!(
            decode_ffi(qmacs_core_validate_rqmod_utf8(invalid_utf8.as_ptr(), 1))["ok"],
            false
        );
        assert!(read_utf8(std::ptr::null(), 0).is_ok());
        assert!(read_utf8(std::ptr::null(), 1).is_err());
        assert!(read_utf8(std::ptr::null(), MAX_FFI_INPUT_BYTES + 1).is_err());
    }

    #[test]
    fn rejects_unsupported_crypto_metadata_and_invalid_lengths() {
        let envelope = encrypt_buffer(b"payload", "test-passphrase").unwrap();
        let original: serde_json::Value = serde_json::from_str(&envelope).unwrap();
        for field in ["symmetric", "kdf", "aad"] {
            let mut changed = original.clone();
            changed["algorithms"][field] = json!("unsupported");
            assert!(decrypt_buffer(&changed.to_string(), "test-passphrase").is_err());
        }
        for (field, bytes) in [
            ("salt", vec![0_u8; 8]),
            ("nonce", vec![0_u8; 12]),
            ("ciphertext", vec![0_u8; 15]),
        ] {
            let mut changed = original.clone();
            changed[field] = json!(BASE64.encode(bytes));
            assert!(decrypt_buffer(&changed.to_string(), "test-passphrase").is_err());
        }
        let mut changed = original.clone();
        changed["version"] = json!(2);
        assert!(decrypt_buffer(&changed.to_string(), "test-passphrase").is_err());
        changed = original;
        changed["unexpected"] = json!(true);
        assert!(decrypt_buffer(&changed.to_string(), "test-passphrase").is_err());
    }

    #[test]
    fn rejects_malformed_or_excessively_nested_lisp() {
        let context = r#"{"buffers":[]}"#;
        for source in [
            "\"unterminated",
            "(count-buffers 1)",
            "(find-tag \"x\" \"extra\")",
            "NaN",
            "(* 1e308 1e308)",
        ] {
            assert!(
                eval_lisp(source, context).is_err(),
                "unexpectedly accepted: {source}"
            );
        }
        assert_eq!(eval_lisp(r#""\"quoted\"""#, context).unwrap(), "\"quoted\"");
        let nested = format!(
            "{}1{}",
            "(".repeat(MAX_PARSE_DEPTH + 2),
            ")".repeat(MAX_PARSE_DEPTH + 2)
        );
        assert!(eval_lisp(&nested, context).is_err());
        assert!(eval_lisp(&"x".repeat(MAX_SCRIPT_BYTES + 1), context).is_err());
    }

    #[test]
    fn rqmod_ignores_comments_and_strings_and_rejects_bad_delimiters() {
        for source in [
            r#"audit "name" { note = "targets layers score qars_ni" }"#,
            "audit \"name\" { /* targets layers score qars_ni */ }",
            r#"audit "name" }{ targets=[] layers{} score qars_ni{}"#,
            r#"audit "name" { targets=[] layers{} score qars_ni{} } trailing"#,
            r#"audit "name" { targets=[) layers{} score qars_ni{} }"#,
        ] {
            let result: serde_json::Value =
                serde_json::from_str(&validate_rqmod(source).unwrap()).unwrap();
            assert_eq!(result["valid"], false, "unexpectedly accepted: {source}");
        }
        assert!(validate_rqmod("audit \"unterminated").is_err());
        assert!(validate_rqmod("/* unterminated").is_err());
    }

    #[test]
    fn lisp_queries_context() {
        let context = json!({
            "buffers": [
                { "title": "One", "text": "alpha beta", "tags": ["pqc"] },
                { "title": "Two", "text": "gamma", "tags": ["ops"] }
            ]
        })
        .to_string();

        assert_eq!(eval_lisp("(count-buffers)", &context).unwrap(), "2");
        assert_eq!(eval_lisp("(word-count)", &context).unwrap(), "3");
        assert_eq!(eval_lisp("(find-tag \"pqc\")", &context).unwrap(), "One");
    }

    #[test]
    fn validates_rqmod_source() {
        let source = r#"
audit "qmacs-vault-migration" {
  targets = ["vault.local", "sync-relay.internal"]
  layers {
    transit { tls, ssh, certs }
    use     { openssl, jwt, runtime }
    rest    { vault, backups, kms }
  }
  score qars_ni {
    mosca { t_protect="24mo"; t_data="10y"; t_quantum="96mo" }
  }
  backend quantum { provider = spinqit; emit = qasm2; max_width = 3 }
  output { formats = [json, cbom, qasm] }
}
"#;

        let validation = validate_rqmod(source).unwrap();
        assert!(validation.contains("\"valid\": true"));
        assert!(validation.contains("resilq-ir.json"));
        assert!(validation.contains("cbom.json"));
        assert!(validation.contains("spinq.qasm"));
    }
}
