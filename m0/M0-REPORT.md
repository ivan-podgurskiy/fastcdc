# FastCDC M0 — partial technical spike

Date: 2026-12-19. Status: **closed as a spike**, superseded by the library in the project root (tests, `bench/README.md`, CI). This report is not release validation.

## Verified on this machine

- Downloaded the exact crates.io `fastcdc` 5.0.0 crate and built the oracle with its checked lockfile. Its v2020 source declares the same size limits as the PRD: min 64–1,048,576; average 256–4,194,304; max 1,024–16,777,216 bytes. Even sizes and the ranges are enforced there with debug assertions, so the wrapper must validate in all builds. Source also returns fingerprint zero for remaining input **equal to** min_size as well as below it; its method documentation describes the latter only.
- Compared the crate's whole-input iterator with freshly constructed, max-sized window calls, including offset, length and fingerprint. **1,620 cases passed**: five profiles including equal-size and non-power-of-two sizes, four normalization levels, seeds 0/1/u64::MAX, boundary lengths around min and max, and deterministic pseudorandom, zero and repeated-byte input. This is sampled evidence, not exhaustive proof, a fragmentation test or a cross-architecture fixture suite. The oracle and window path use the same crate, although independently exercised APIs.
- A minimal Rustler 0.38.0 DirtyCpu NIF using `fastcdc` 5.0.0 compiled and loaded on Apple Silicon with Rust 1.96.1, Elixir 1.18.4 and OTP 27.3.4.12. Smoke-tested inputs of 0, 1, 16,384, 262,144 and 262,145 bytes. The spike hard-caps the inspected window; it is not the PRD interface, does not implement validation/errors, and must not be used as a production NIF.
- Official [Elixir compatibility guidance](https://elixir.hexdocs.pm/compatibility-and-deprecations.html) lists baseline pairs 1.15/OTP 26, 1.18/OTP 27, 1.19/OTP 28 and 1.20/OTP 29. These are candidate test pairs, not verified package support; patch-level exceptions and actual Rustler/NIF ABI compatibility still require checks.

## Preliminary performance observation

One optimized run over 16 MiB deterministic pseudorandom input, comparing the direct iterator with repeated window construction (milliseconds; no NIF, hashing, file I/O or streaming):

| min / avg / max | seed | chunks | direct | windows |
|---|---:|---:|---:|---:|
| 64 / 256 / 1024 | 0 | 53,936 | 7.700 | 8.706 |
| 64 / 256 / 1024 | 1 | 53,962 | 7.232 | 20.362 |
| 16384 / 65536 / 262144 | 0 | 206 | 6.820 | 6.828 |
| 16384 / 65536 / 262144 | 1 | 207 | 6.787 | 6.595 |

This single run is exploratory, not a benchmark or statistically defensible claim. The upstream source says nonzero seed setup allocates tables; frequent construction is worth investigating at small chunk sizes. Do not generalize to end-to-end performance or other machines.

## Lazy cursor prototype

`cursor-probe/` holds an Elixir-only cursor (`cursor.exs`) with 12 ExUnit tests (`elixir cursor_test.exs`), run on Elixir 1.18.3 / OTP 27. The cut function is a content-dependent stand-in, not the NIF.

- Covered: parity with eager chunking across fragmentations (including one-byte and empty fragments), max-sized non-final windows, sources that deliver their last element together with halt (`Stream.take`), fresh cursor per enumeration, `Enum.take` 0 and 1, consumer and upstream exceptions, invalid and oversized fragments, invalid cut results, retention of emitted data and of large parents.
- Design: one upstream pull or one cut per `Stream.resource` step; buffer is a single appended binary filled from below `max_size` up to `2 * max_size`; failures are re-raised from the cleanup callback so a stale continuation is never halted.
- Observed: `:binary.referenced_byte_size/1` over-reports heap binaries (<= 64 B) eightfold on OTP 27.

One `memory.exs` run, default sizes, trivial max-size cut, sampled at each emitted chunk (BEAM memory only, not OS RSS):

| input | fragment | peak process KiB | peak binary (whole VM) KiB | ms |
|---|---:|---:|---:|---:|
| 64 MiB | 64 KiB | 454 | 2788 | 33 |
| 1 GiB | 64 KiB | 384 | 2777 | 475 |
| 4 MiB | 1 B | 225 | 1886 | 676 |
| 16 MiB | 1 B | 230 | 1886 | 2739 |

Peak memory did not grow with input size. One-byte fragments run at about 6 MiB/s.

Not covered: the real NIF behind the cursor, closing of a real `File.stream!` handle, OS RSS.

## Cursor over the NIF

`nif-probe` now exports `cut(window, min, avg, max, level, seed)` and rejects out-of-range parameters and window sizes with `ArgumentError`. This replaces the fixed one-argument smoke NIF described above. `nif-probe/test/parity_test.exs` (3 tests, passing) checks:

- offsets, lengths and fingerprints from `File.stream!` through the cursor and the NIF against the upstream Rust iterator (`oracle file min avg max level seed`): six profiles (levels 0-3, seeds 0/1/7/u64::MAX), four files up to 3 MiB, read sizes 977 B and 64 KiB; returned data reassembles each file;
- invalid parameters are rejected;
- the `File.stream!` handle is open during enumeration and closed after an early halt (observed with `lsof`).

`ORACLE=<built oracle binary> mix test`, with `ASDF_RUST_VERSION=1.96.1`.

OS memory, one run each of `rss.exs` under `/usr/bin/time -l` (in-memory 64 KiB reads of random data, default profile, chunks discarded). The 0 MiB run is the baseline:

| input MiB | max RSS MiB | ms |
|---:|---:|---:|
| 0 | 113 | 2 |
| 64 | 111 | 48 |
| 1024 | 116 | 719 |
| 4096 | 119 | 2757 |

RSS rose by at most 6 MiB over the baseline at 4 GiB.

## Scheduler, duration and cancellation

One run of `nif-probe/sched.exs` on an Apple M1 Max (10 schedulers, 10 dirty CPU). The machine was **not quiet** (load average about 17, mostly a virtual machine), so treat tails as noisy.

Single call, 200 samples each, including the dirty scheduler hop, microseconds:

| profile (16K/64K/256K or 1M/4M/16M) | input | p50 | p99 | max |
|---|---|---:|---:|---:|
| default | zeros (256 KiB forced cut) | 129 | 168 | 168 |
| default, seed 1 | zeros | 129 | 162 | 207 |
| largest | zeros (16 MiB forced cut) | 7964 | 12871 | 16630 |
| largest, seed 1 | zeros | 7985 | 26152 | 26947 |

Lateness of a 1 ms `receive after` timer in an ordinary process (value includes about 1000 us of timer granularity), 3 s per row, callers cutting all-zero windows in a loop:

| load | p50 | p99 | max |
|---|---:|---:|---:|
| idle | 998 | 6123 | 14606 |
| default, 32 callers | 1046 | 5371 | 11167 |
| largest, 4 callers | 997 | 7620 | 20810 |
| largest, 16 callers | 1432 | 15750 | 22239 |
| largest, 32 callers | 1695 | 11484 | 24770 |

No sign of ordinary schedulers being blocked. With more 16 MiB callers than cores, the median heartbeat was up to 0.7 ms later.

Killing a caller inside a 16 MiB cut (50 of 50 confirmed inside the NIF): `DOWN` arrived after p50 5 us, max 325 us, against about 9.6 ms for a full call. The process exits at once; the native call itself is not interrupted, so it keeps its dirty scheduler until it returns (Erlang NIF semantics, not measured here).

## Chunk digests

`cut/7` takes `:none`, `:sha256` or `:blake3` and returns `{{fingerprint, digest_or_nil}, length}`; the digest covers only the consumed chunk. The first pair is opaque to the cursor, which did not change. Added `sha2 =0.11.3` and `blake3 =1.8.9` (default features, no Rayon); exact transitive versions are in `Cargo.lock`. `nif-probe/test/hash_test.exs` checks a FIPS 180-2 SHA-256 vector, two official BLAKE3 vectors, SHA-256 of random chunks against `:crypto`, unchanged cuts across hash options and rejection of unknown algorithms.

On this machine (macOS, Darwin 27.3.0) the default stripped release library failed to load with `mis-aligned LINKEDIT string pool`; `strip = false` in the NIF's release profile fixed it. Check this before release packaging.

One 16 MiB forced cut, 100 samples, microseconds: none p50 7722 / max 8369; sha256 p50 20521 / max 25392; blake3 p50 17854 / max 20192.

Cursor plus NIF, 1 GiB of seeded random data, default profile, 13,825 chunks in every mode, milliseconds (background load average 7-19):

| hash | three alternating runs |
|---|---|
| none | 939, 877, 718 |
| sha256 | 1542, 1278, 1392 |
| blake3 | 1460, 1379, 1487 |

One earlier BLAKE3 run took 5103 ms while the load average was rising and did not reproduce. These numbers do not rank SHA-256 against BLAKE3.

## Golden fixtures

`test/fixtures/golden-v2020.txt (in the project root)` (108 cases: nine profiles, random and all-zero inputs around min/max and up to 8 × max) is generated by the upstream iterator with `oracle golden`, not by the wrapper. `golden_test.exs` compares the cursor plus NIF against it and needs no oracle binary; the live parity test is skipped unless `ORACLE` is set. Only run on aarch64 macOS so far. The maximum size limits (16 MiB) are not in the fixtures.

## Remaining work before M0 closes

- Validate high-size extremes, more random profiles, and the golden fixtures on other architectures. Confirm one-window parity more broadly.
- Repeat the scheduler measurements on a quiet machine. Test public option validation; choose compatible RustlerPrecompiled/NIF ABI and verify supported Elixir/OTP pairs, including minimum versions.
- Run repeated controlled seeded and unseeded measurements and record hardware details; establish an actual streaming memory budget.
- Validate artifact packaging, no-Rust installation, source fallback and checksum workflow during release preparation.

## Reproduction

`oracle/` contains the Rust test executable and lockfile. Run `env ASDF_RUST_VERSION=1.96.1 cargo run --release --offline --locked` in that directory after obtaining the dependency. `nif-probe/` contains only the local exploratory NIF source and lockfile; its Mix dependencies are absolute paths to this machine's existing simdutf research project and must be adjusted elsewhere. Compiled outputs and dependency trees are intentionally not included.
