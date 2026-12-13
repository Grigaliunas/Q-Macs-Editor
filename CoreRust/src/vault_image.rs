//! Portable vault image v3. All fields are fixed by the format, including the
//! Argon2id parameters. The only public length is the total file size.
//! See docs/TECHNICAL_SPECIFICATION.md for byte layout and trust boundaries.
use crate::{derive_key, validate_password, MAX_PASSWORD_BYTES};
use chacha20poly1305::{aead::AeadInPlace, KeyInit, Tag, XChaCha20Poly1305, XNonce};
use hkdf::Hkdf;
use ml_kem::{ml_kem_1024::Ciphertext, Decapsulate, DecapsulationKey1024, Encapsulate, Seed};
use rand_core::{OsRng, RngCore};
use sha2::Sha256;
use zeroize::{Zeroize, Zeroizing};

const IMAGE: &[u8; 8] = b"QMACSIV3";
const DRAFT_KEY: &[u8; 8] = b"QMACSDK3";
const DRAFT_BYTES: usize = 2048;
const MIB: usize = 1024 * 1024;
const SALT: std::ops::Range<usize> = 12..28;
const WRAP_NONCE: std::ops::Range<usize> = 28..52;
const BODY_NONCE: std::ops::Range<usize> = 52..76;
const KEM_CT: std::ops::Range<usize> = 76..1644;
const WRAPPED_SEED: std::ops::Range<usize> = 1644..1708;
const HEADER: usize = 1724;
const TAG: usize = 16;
const LENGTH: usize = 4;
const OVERHEAD: usize = HEADER + LENGTH + TAG;

fn magic(size: usize) -> Option<&'static [u8; 8]> {
    match size {
        DRAFT_BYTES => Some(DRAFT_KEY),
        n if (MIB..=32 * MIB).contains(&n) && n.is_power_of_two() => Some(IMAGE),
        _ => None,
    }
}

// Use distinct keys for the private seed and the payload. Even compromise of
// the ML-KEM shared secret alone would not reveal the payload key.
fn cipher(root: &[u8; 32], secret: Option<&[u8]>) -> Result<XChaCha20Poly1305, ()> {
    let (kdf, label): (_, &[u8]) = match secret {
        None => (Hkdf::<Sha256>::new(None, root), b"qmacs-v3-seed"),
        Some(ss) => (Hkdf::<Sha256>::new(Some(root), ss), b"qmacs-v3-content"),
    };
    let mut key = Zeroizing::new([0u8; 32]);
    kdf.expand(label, key.as_mut()).map_err(|_| ())?;
    Ok(XChaCha20Poly1305::new((&*key).into()))
}

fn seal(bytes: &mut [u8], len: usize, password: &str) -> Result<usize, ()> {
    let size = bytes.len();
    let kind = magic(size).ok_or(())?;
    if len == 0 || len > size - OVERHEAD || (kind == DRAFT_KEY && len != 32) {
        return Err(());
    }

    // The caller supplies initialized, writable storage. Move the payload once
    // and encrypt the entire remaining area, including every unused byte.
    bytes.copy_within(..len, HEADER + LENGTH);
    let (header, rest) = bytes.split_at_mut(HEADER);
    let (body, tag) = rest.split_at_mut(rest.len() - TAG);
    body[..LENGTH].copy_from_slice(&(len as u32).to_le_bytes());
    body[LENGTH + len..].fill(0);
    header[..8].copy_from_slice(kind);
    header[8..12].copy_from_slice(&(size as u32).to_le_bytes());
    OsRng
        .try_fill_bytes(&mut header[12..KEM_CT.start])
        .map_err(|_| ())?;
    let root = Zeroizing::new(derive_key(password, &header[SALT]).map_err(|_| ())?);
    let mut seed = Zeroizing::new(Seed::default());
    OsRng.try_fill_bytes(seed.as_mut_slice()).map_err(|_| ())?;
    let dk = DecapsulationKey1024::from_seed(*seed);
    let (ct, ss) = dk.encapsulation_key().encapsulate();
    let secret = Zeroizing::new(ss);
    header[KEM_CT].copy_from_slice(&ct);

    let wrap_tag = cipher(&root, None)?
        .encrypt_in_place_detached(
            XNonce::from_slice(&header[WRAP_NONCE]),
            &header[..WRAPPED_SEED.start],
            seed.as_mut_slice(),
        )
        .map_err(|_| ())?;
    header[WRAPPED_SEED].copy_from_slice(&seed);
    header[WRAPPED_SEED.end..].copy_from_slice(&wrap_tag);
    let body_tag = cipher(&root, Some(&secret))?
        .encrypt_in_place_detached(XNonce::from_slice(&header[BODY_NONCE]), header, body)
        .map_err(|_| ())?;
    tag.copy_from_slice(&body_tag);
    Ok(size)
}

fn open(bytes: &mut [u8], password: &str) -> Result<usize, ()> {
    let size = bytes.len();
    let kind = magic(size).ok_or(())?;
    let (header, rest) = bytes.split_at_mut(HEADER);
    if &header[..8] != kind || header[8..12] != (size as u32).to_le_bytes() {
        return Err(());
    }
    let root = Zeroizing::new(derive_key(password, &header[SALT]).map_err(|_| ())?);
    let mut seed = Zeroizing::new(Seed::default());
    seed.copy_from_slice(&header[WRAPPED_SEED]);
    cipher(&root, None)?
        .decrypt_in_place_detached(
            XNonce::from_slice(&header[WRAP_NONCE]),
            &header[..WRAPPED_SEED.start],
            seed.as_mut_slice(),
            Tag::from_slice(&header[WRAPPED_SEED.end..]),
        )
        .map_err(|_| ())?;
    let dk = DecapsulationKey1024::from_seed(*seed);
    let ct = Ciphertext::try_from(&header[KEM_CT]).map_err(|_| ())?;
    let secret = Zeroizing::new(dk.decapsulate(&ct));
    let (body, tag) = rest.split_at_mut(rest.len() - TAG);
    cipher(&root, Some(&secret))?
        .decrypt_in_place_detached(
            XNonce::from_slice(&header[BODY_NONCE]),
            header,
            body,
            Tag::from_slice(tag),
        )
        .map_err(|_| ())?;

    // No parsing or release of plaintext before both authentications succeed.
    let len = u32::from_le_bytes(body[..LENGTH].try_into().map_err(|_| ())?) as usize;
    if len == 0 || len > size - OVERHEAD || (kind == DRAFT_KEY && len != 32) {
        return Err(());
    }
    bytes.copy_within(HEADER + LENGTH..HEADER + LENGTH + len, 0);
    bytes[len..].zeroize();
    Ok(len)
}

/// In-place binary ABI. A positive payload length seals, zero opens. Return the
/// resulting byte count, -2 for insufficient space, -1 for any other failure.
///
/// # Safety
/// The caller owns an initialized, exclusively writable allocation of `size`
/// bytes and a separate readable password buffer of `password_len` bytes for
/// this call. Neither pointer is retained.
#[no_mangle]
pub unsafe extern "C" fn qmacs_core_vault_image(
    data: *mut u8,
    size: usize,
    payload_len: usize,
    password: *const u8,
    password_len: usize,
) -> isize {
    if magic(size).is_none()
        || data.is_null()
        || password.is_null()
        || !(1..=MAX_PASSWORD_BYTES).contains(&password_len)
    {
        return -1;
    }
    let bytes = unsafe { std::slice::from_raw_parts_mut(data, size) };
    let pass = unsafe { std::slice::from_raw_parts(password, password_len) };
    let result = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
        let pass = std::str::from_utf8(pass).map_err(|_| ())?;
        validate_password(pass).map_err(|_| ())?;
        if payload_len == 0 {
            open(bytes, pass)
        } else {
            seal(bytes, payload_len, pass)
        }
    }));
    match result {
        Ok(Ok(len)) => len as isize,
        _ => {
            bytes.zeroize();
            if payload_len > size - OVERHEAD {
                -2
            } else {
                -1
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    const PASSWORD: &str = "Synthetic-v3-phrase";

    #[test]
    fn rejects_bad_lengths_and_domains() {
        for size in [0, 100, MIB - 1, 3 * MIB, 33 * MIB, usize::MAX] {
            assert!(magic(size).is_none());
        }
        let mut bytes = vec![0; MIB];
        assert!(seal(&mut bytes, MIB - OVERHEAD + 1, PASSWORD).is_err());
        let mut draft = vec![0; DRAFT_BYTES];
        assert!(seal(&mut draft, 33, PASSWORD).is_err());
        draft[..32].fill(42);
        seal(&mut draft, 32, PASSWORD).unwrap();
        assert_eq!(&draft[..8], DRAFT_KEY);
        let mut changed = draft.clone();
        changed[..8].copy_from_slice(IMAGE);
        assert!(open(&mut changed, PASSWORD).is_err());
        assert_eq!(open(&mut draft, PASSWORD), Ok(32));
        assert_eq!(&draft[..32], &[42; 32]);
    }

    #[test]
    fn binary_roundtrip_at_capacity_and_full_authentication() {
        let mut image = vec![0xab; MIB];
        let len = image.len() - OVERHEAD;
        assert_eq!(seal(&mut image, len, PASSWORD), Ok(MIB));
        assert_eq!(&image[..8], IMAGE);
        for pos in [
            0,
            8,
            SALT.start,
            WRAP_NONCE.start,
            BODY_NONCE.start,
            KEM_CT.start,
            WRAPPED_SEED.start,
            HEADER - 1,
            HEADER,
            MIB / 2,
            MIB - 1,
        ] {
            let mut changed = image.clone();
            changed[pos] ^= 1;
            assert!(open(&mut changed, PASSWORD).is_err());
        }
        assert!(open(&mut image.clone(), "wrong").is_err());
        assert_eq!(open(&mut image, PASSWORD), Ok(len));
        assert!(image[..len].iter().all(|&b| b == 0xab));
        assert!(image[len..].iter().all(|&b| b == 0));
    }
}
