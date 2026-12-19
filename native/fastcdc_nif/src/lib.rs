//! Stateless bounded FastCDC v2020 cut. One call: one window, one chunk. No state, no I/O.
use fastcdc::v2020::{FastCDC, Normalization};
use rustler::{Atom, Binary, Env, NewBinary};
use sha2::{Digest, Sha256};

rustler::atoms! { none, sha256, blake3, invalid_profile, invalid_window, invalid_cut }

type Cut<'a> = (usize, u64, Option<Binary<'a>>);

/// Returns `{length, fingerprint, digest}` of the next chunk of `window`.
///
/// `eof` is a wrapper convention: a non-final window holds exactly `max` bytes, a final one 1..=max.
/// The crate checks its ranges with debug assertions only, so they are checked here.
#[allow(clippy::too_many_arguments)]
#[rustler::nif(schedule = "DirtyCpu")]
fn cut_window<'a>(
    env: Env<'a>,
    window: Binary<'a>,
    min: usize,
    avg: usize,
    max: usize,
    level: u64, // not u8: rustler would truncate 256 to 0
    seed: u64,
    hash: Atom,
    eof: bool,
) -> Result<Cut<'a>, Atom> {
    let level = match level {
        0 => Normalization::Level0,
        1 => Normalization::Level1,
        2 => Normalization::Level2,
        3 => Normalization::Level3,
        _ => return Err(invalid_profile()),
    };
    let ok = |n: usize, low: usize, high: usize| (low..=high).contains(&n) && n.is_multiple_of(2);
    let valid_profile = ok(min, 64, 1 << 20)
        && ok(avg, 256, 4 << 20)
        && ok(max, 1024, 16 << 20)
        && min <= avg
        && avg <= max
        && [none(), sha256(), blake3()].contains(&hash);
    if !valid_profile {
        return Err(invalid_profile());
    }
    if window.is_empty() || window.len() > max || (!eof && window.len() != max) {
        return Err(invalid_window());
    }

    let (fingerprint, length) =
        FastCDC::with_level_and_seed(&window, min, avg, max, level, seed).cut(0, window.len());
    if length == 0 || (!eof && length < min) {
        return Err(invalid_cut());
    }
    let chunk = window.get(..length).ok_or_else(invalid_cut)?;

    let digest: Option<[u8; 32]> = if hash == sha256() {
        Some(Sha256::digest(chunk).into())
    } else if hash == blake3() {
        Some(::blake3::hash(chunk).into())
    } else {
        None
    };
    let digest = digest.map(|bytes| {
        let mut binary = NewBinary::new(env, bytes.len());
        binary.as_mut_slice().copy_from_slice(&bytes);
        binary.into()
    });

    Ok((length, fingerprint, digest))
}

rustler::init!("Elixir.FastCDC.Native");
