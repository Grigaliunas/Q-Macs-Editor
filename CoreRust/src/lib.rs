use std::ffi::{CStr, CString};
use std::os::raw::c_char;

use argon2::{Algorithm, Argon2, Params, Version};
use base64::{engine::general_purpose::STANDARD as BASE64, Engine as _};
use chacha20poly1305::aead::{Aead, KeyInit};
use chacha20poly1305::{Key, XChaCha20Poly1305, XNonce};
use rand_core::{OsRng, RngCore};
use serde::{Deserialize, Serialize};
use serde_json::json;
use zeroize::Zeroize;

const CORE_VERSION: &str = "0.1.0";
const BUFFER_AAD: &[u8] = b"qmacs-buffer-v1";
const PASSWORD_VERIFIER_AAD: &[u8] = b"qmacs-master-password-verifier-v1";
const PASSWORD_VERIFIER_PAYLOAD: &[u8] = b"qmacs-master-password-verifier:v1";
const MFA_SECRET_AAD: &[u8] = b"qmacs-mfa-secret-v1";

#[derive(Serialize)]
struct FfiResult {
    ok: bool,
    value: Option<String>,
    error: Option<String>,
}

#[derive(Serialize, Deserialize)]
struct AlgorithmSuite {
    symmetric: String,
    kdf: String,
    aad: String,
}

#[derive(Serialize, Deserialize)]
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
            "kem": "Hybrid X25519 + ML-KEM interface reserved",
            "signatures": "ML-DSA verification gate reserved",
            "storage": "Encrypted file vault active; SQLCipher adapter pending",
            "passwords": "Master password is never stored; Argon2id verifier and XChaCha20-Poly1305 vault rewrap active",
            "lisp_core": "Embedded Rust Lisp evaluator active",
            "rqmod": "RQmod syntax validator active",
            "enforcement": "PQC-only sync/update policy modeled; production PQC provider pending",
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

#[no_mangle]
pub extern "C" fn qmacs_core_free_string(ptr: *mut c_char) {
    if !ptr.is_null() {
        unsafe {
            let _ = CString::from_raw(ptr);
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
    encrypt_payload(secret.as_bytes(), password, MFA_SECRET_AAD, "qmacs-mfa-secret-v1")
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
    if password.is_empty() {
        return Err("master password is required".to_string());
    }

    let mut salt = [0_u8; 16];
    let mut nonce = [0_u8; 24];
    OsRng.fill_bytes(&mut salt);
    OsRng.fill_bytes(&mut nonce);

    let mut key = derive_key(password, &salt)?;
    let cipher = XChaCha20Poly1305::new(Key::from_slice(&key));
    let ciphertext = cipher
        .encrypt(
            XNonce::from_slice(&nonce),
            chacha20poly1305::aead::Payload {
                msg: plaintext,
                aad,
            },
        )
        .map_err(|_| "encryption failed".to_string())?;

    key.zeroize();

    let envelope = EncryptionEnvelope {
        version: 1,
        algorithms: AlgorithmSuite {
            symmetric: "XChaCha20-Poly1305".to_string(),
            kdf: "Argon2id(m=64MiB,t=3,p=1)".to_string(),
            aad: aad_label.to_string(),
        },
        salt: BASE64.encode(salt),
        nonce: BASE64.encode(nonce),
        ciphertext: BASE64.encode(ciphertext),
    };

    serde_json::to_string_pretty(&envelope).map_err(|error| error.to_string())
}

fn decrypt_payload(envelope_json: &str, password: &str, expected_aad: &[u8]) -> Result<String, String> {
    if password.is_empty() {
        return Err("master password is required".to_string());
    }

    let envelope: EncryptionEnvelope =
        serde_json::from_str(envelope_json).map_err(|error| error.to_string())?;
    if envelope.version != 1 {
        return Err("unsupported envelope version".to_string());
    }

    let salt = BASE64.decode(envelope.salt).map_err(|error| error.to_string())?;
    let nonce = BASE64.decode(envelope.nonce).map_err(|error| error.to_string())?;
    let ciphertext = BASE64
        .decode(envelope.ciphertext)
        .map_err(|error| error.to_string())?;

    if nonce.len() != 24 {
        return Err("invalid nonce length".to_string());
    }

    let mut key = derive_key(password, &salt)?;
    let cipher = XChaCha20Poly1305::new(Key::from_slice(&key));
    let plaintext = cipher
        .decrypt(
            XNonce::from_slice(&nonce),
            chacha20poly1305::aead::Payload {
                msg: ciphertext.as_slice(),
                aad: expected_aad,
            },
        )
        .map_err(|_| "decryption failed".to_string())?;

    key.zeroize();

    String::from_utf8(plaintext).map_err(|error| error.to_string())
}

fn derive_key(password: &str, salt: &[u8]) -> Result<[u8; 32], String> {
    let params = Params::new(64 * 1024, 3, 1, Some(32)).map_err(|error| error.to_string())?;
    let argon2 = Argon2::new(Algorithm::Argon2id, Version::V0x13, params);
    let mut key = [0_u8; 32];
    argon2
        .hash_password_into(password.as_bytes(), salt, &mut key)
        .map_err(|error| error.to_string())?;
    Ok(key)
}

fn eval_lisp(source: &str, context_json: &str) -> Result<String, String> {
    let context: LispContext =
        serde_json::from_str(context_json).map_err(|error| format!("context: {error}"))?;
    let tokens = tokenize(source)?;
    let (expr, consumed) = parse_expr(&tokens, 0)?;
    if consumed != tokens.len() {
        return Err("unexpected tokens after expression".to_string());
    }
    eval_expr(&expr, &context).map(|value| value.render())
}

fn validate_rqmod(source: &str) -> Result<String, String> {
    let audit_name = extract_quoted_after(source, "audit");
    let mut sections = Vec::new();
    let mut outputs = Vec::new();
    let mut artifacts = vec!["resilq-ir.json".to_string()];
    let mut warnings = Vec::new();

    let section_specs = [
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
    ];

    for (needle, label) in section_specs {
        if contains_word(source, needle) {
            sections.push(label.to_string());
        }
    }

    for format in ["json", "cbom", "pdf", "qasm", "qasm2"] {
        if contains_word(source, format) {
            outputs.push(format.to_string());
        }
    }

    if contains_word(source, "targets") {
        artifacts.push("audit-job.json".to_string());
    }
    if contains_word(source, "qars_ni") || contains_word(source, "score") {
        artifacts.push("qars-input.json".to_string());
    }
    if contains_word(source, "cbom") {
        artifacts.push("cbom.json".to_string());
    }
    if contains_word(source, "qasm") || contains_word(source, "qasm2") {
        artifacts.push("spinq.qasm".to_string());
    }
    if contains_word(source, "output") || contains_word(source, "backend") {
        artifacts.push("manifest.json".to_string());
    }

    if audit_name.is_none() {
        warnings.push("missing `audit \"name\"` block".to_string());
    }
    if !contains_word(source, "targets") {
        warnings.push("missing `targets = [...]` declaration".to_string());
    }
    if !contains_word(source, "layers") {
        warnings.push("missing `layers { transit/use/rest }` block".to_string());
    }
    if !contains_word(source, "score") || !contains_word(source, "qars_ni") {
        warnings.push("missing `score qars_ni` block".to_string());
    }
    if !contains_word(source, "output") {
        warnings.push("optional `output { formats = [...] }` block not declared".to_string());
    }

    let balance = brace_balance(source);
    if balance > 0 {
        warnings.push(format!("unclosed block: {balance} unmatched opening brace(s)"));
    } else if balance < 0 {
        warnings.push(format!(
            "unexpected closing block: {} unmatched closing brace(s)",
            balance.abs()
        ));
    }

    let valid = audit_name.is_some()
        && contains_word(source, "targets")
        && contains_word(source, "layers")
        && contains_word(source, "score")
        && contains_word(source, "qars_ni")
        && balance == 0;

    let validation = RqmodValidation {
        valid,
        audit_name,
        sections,
        outputs,
        artifacts,
        warnings,
    };

    serde_json::to_string_pretty(&validation).map_err(|error| error.to_string())
}

fn contains_word(source: &str, needle: &str) -> bool {
    source
        .split(|ch: char| !(ch.is_alphanumeric() || ch == '_'))
        .any(|token| token == needle)
}

fn extract_quoted_after(source: &str, keyword: &str) -> Option<String> {
    let index = source.find(keyword)?;
    let tail = &source[index + keyword.len()..];
    let start = tail.find('"')? + 1;
    let rest = &tail[start..];
    let end = rest.find('"')?;
    Some(rest[..end].to_string())
}

fn brace_balance(source: &str) -> i32 {
    source.chars().fold(0, |balance, ch| match ch {
        '{' => balance + 1,
        '}' => balance - 1,
        _ => balance,
    })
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
                    "Argon2id + XChaCha20-Poly1305 active; PQC provider gates reserved".to_string(),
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
                while let Some(next) = chars.next() {
                    match next {
                        '"' => break,
                        '\\' => {
                            let escaped = chars
                                .next()
                                .ok_or_else(|| "unterminated string escape".to_string())?;
                            value.push(escaped);
                        }
                        _ => value.push(next),
                    }
                }
                tokens.push(format!("\"{value}\""));
            }
            ch if ch.is_whitespace() => flush_token(&mut current, &mut tokens),
            _ => current.push(ch),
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
            let (expr, next_cursor) = parse_expr(tokens, cursor)?;
            items.push(expr);
            cursor = next_cursor;
        }
        Err("unclosed list".to_string())
    } else if token == ")" {
        Err("unexpected closing paren".to_string())
    } else if token.starts_with('"') && token.ends_with('"') {
        Ok((Expr::Str(token.trim_matches('"').to_string()), index + 1))
    } else if let Ok(value) = token.parse::<f64>() {
        Ok((Expr::Num(value), index + 1))
    } else {
        Ok((Expr::Atom(token.clone()), index + 1))
    }
}

fn read_cstr(ptr: *const c_char) -> Result<String, String> {
    if ptr.is_null() {
        return Err("null pointer".to_string());
    }

    let cstr = unsafe { CStr::from_ptr(ptr) };
    cstr.to_str()
        .map(|value| value.to_string())
        .map_err(|error| error.to_string())
}

fn ffi_result(result: Result<String, String>) -> String {
    let payload = match result {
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

    serde_json::to_string(&payload).unwrap_or_else(|error| {
        format!(
            "{{\"ok\":false,\"value\":null,\"error\":\"failed to serialize result: {}\"}}",
            error
        )
    })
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
        assert_eq!(verify_password(&verifier, "correct horse").unwrap(), "verified");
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
