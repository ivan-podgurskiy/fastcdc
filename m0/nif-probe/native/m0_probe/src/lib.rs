use fastcdc::v2020::{FastCDC, Normalization};
use rustler::{Atom, Binary, Env, Error, NewBinary, NifResult};
use sha2::{Digest, Sha256};

rustler::atoms! { none, sha256, blake3 }

/// Next cut of one window: ((fingerprint, digest of the chunk or nil), length). Spike only, see PRD 5.2.
/// The crate checks these ranges with debug assertions only, so they are checked here.
#[rustler::nif(schedule = "DirtyCpu")]
fn cut<'a>(
    env: Env<'a>,
    window: Binary<'a>,
    min: usize,
    avg: usize,
    max: usize,
    level: u8,
    seed: u64,
    hash: Atom,
) -> NifResult<((u64, Option<Binary<'a>>), usize)> {
    let level = match level {
        0 => Normalization::Level0,
        1 => Normalization::Level1,
        2 => Normalization::Level2,
        3 => Normalization::Level3,
        _ => return Err(Error::BadArg),
    };
    let ok = |n: usize, low: usize, high: usize| (low..=high).contains(&n) && n % 2 == 0;
    let valid = ok(min, 64, 1 << 20)
        && ok(avg, 256, 4 << 20)
        && ok(max, 1024, 16 << 20)
        && min <= avg
        && avg <= max
        && (1..=max).contains(&window.len())
        && [none(), sha256(), blake3()].contains(&hash);
    if !valid {
        return Err(Error::BadArg);
    }
    let (fingerprint, length) = FastCDC::with_level_and_seed(&window, min, avg, max, level, seed).cut(0, window.len());
    let chunk = window.get(..length).ok_or(Error::BadArg)?;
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
    Ok(((fingerprint, digest), length))
}
rustler::init!("Elixir.M0Probe");
