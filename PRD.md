# FastCDC for Elixir — Product Requirements Document

| Field | Value |
|---|---|
| Project | fastcdc |
| Package / OTP app | fastcdc (proposed; availability must be rechecked before publication) |
| Public namespace | FastCDC |
| Target release | 0.1.0 |
| Status | Draft — implementation-ready specification |
| Date | 2026-12-19 |
| Owner | Ivan Podgurskiy |
| License | MIT (including required upstream attribution) |
| Audience | Maintainers, implementation agents, reviewers and Elixir developers |

## 1. Executive summary

FastCDC is an Elixir-first library for deterministic content-defined chunking (CDC) of arbitrary binary data using the Rust FastCDC implementation through Rustler. It exposes a small, safe-by-default API for binary inputs and lazy enumerables, with optional cryptographic chunk digests.

Existing Elixir applications implement FastCDC internally as part of larger storage systems. The opportunity is an independent, reusable Hex library with stable chunking profiles, reliable streaming behavior, documented limits, and precompiled native artifacts.

The first release provides a storage primitive. It does not create a storage engine, backup product, data-transfer protocol, or file deduplication service.

## 2. Problem statement

Splitting large files into fixed-size blocks causes downstream boundaries to shift when bytes are inserted or deleted. Identical content may then appear in different blocks, reducing opportunities for reuse in content-addressed systems.

CDC chooses variable-length boundaries based on content. FastCDC provides an efficient way to calculate those boundaries. Consumers can reuse unchanged chunks across file versions after assigning them cryptographic digests.

BEAM developers currently need to integrate a native implementation themselves, use a subprocess, or build another CDC algorithm. A suitable package must also preserve BEAM responsiveness and avoid requiring the full file in memory.

## 3. Goals and success criteria

### P0 — required for 0.1.0

1. Deterministic FastCDC v2020 binary chunking conformant to a pinned upstream implementation.
2. Lazy, fragmentation-invariant, bounded-memory chunking of an Enumerable of byte-aligned binaries.
3. Streaming file convenience API using Elixir file I/O.
4. Configurable minimum, target and maximum sizes, normalization and seed.
5. Optional SHA-256 and BLAKE3 256-bit chunk digests, independent of the chunking fingerprint.
6. Strong input validation and stable documented error semantics.
7. No long work on ordinary BEAM schedulers; capped native calls and verified cleanup on early stream termination.
8. Precompiled artifacts for the initial support matrix, plus documented source-build fallback.
9. Golden fixtures, property tests, fuzz/robustness tests and reproducible benchmarks.
10. Complete HexDocs, README, security notes, examples and versioned profile semantics.

### P1 — desirable but not release blockers

- Extra benchmarks on representative versioned user artifacts.
- A standalone local content-addressed storage demo built on FastCDC, without adding storage to the core API.
- Linux musl and Windows targets after validated CI builds.
- Additional interoperability profiles, only if independently documented and justified.

### Non-goals

No CAS implementation, S3 adapter, database, Redb integration, filesystem crawler, synchronization protocol, compression, encryption, Merkle tree, multi-tenant deduplication service, semantic text chunking, image processing, mmap, direct native file I/O, GPU, Rattle, or formal verification. No daemon, GenServer or supervision tree required to call the API. No dedicated Erlang/Gleam wrappers in 0.1; the package is Elixir-first.

## 4. Target users and user stories

| Persona | Story |
|---|---|
| Storage/backend engineer | I can identify reusable byte chunks across file versions without a custom native bridge. |
| Backup/replication engineer | I can stream very large files, hash chunks and transfer only chunks absent from my storage. |
| Phoenix developer | I can process uploaded binary data with explicit resource limits and without taking down ordinary schedulers. |
| Build/IoT engineer | I can construct reproducible chunk manifests for deployment and synchronization. |
| Library maintainer | I can depend on deterministic profiles across upgrades, architectures, binary and stream inputs. |

Value hypothesis: low discovered direct competition on Hex and existing embedded FastCDC NIF usage in Atlas and NeonFS. Actual adoption and commercial demand remain unmeasured.

## 5. Architecture and technology choices

- Elixir: public API, types, options, errors, orchestration, lazy stream cursor, file I/O, bounded buffering, tests.
- Rust: thin NIF around fastcdc::v2020; boundary computation and optional hashing of the consumed chunk.
- Upstream: fastcdc crate =5.0.0 initially, exact Cargo.lock checked in. Verify the released crate's semantics during spike; do not conflate current upstream master with 5.0.0.
- Native packaging: Rustler + RustlerPrecompiled; compatible versions pinned after the toolchain spike.
- Hashing: sha2 and blake3 Rust crates, cryptographic digest only when requested; no async runtime or global worker pool. Minimal features; avoid Rayon unless separately justified.
- Compilation: Rust edition 2024; pin an actual supported Rust toolchain after compatibility checks; no native CPU-specific target flag for distributable artifacts.
- Interfaces: synchronous but bounded DirtyCpu NIF, stateless at the native boundary. No Rust state or file handles persist across calls in 0.1.
- Do not implement CDC from scratch unless a separate ADR demonstrates necessity. A pure Elixir reference may exist in tests or benchmark code, not as a mandatory runtime fallback.

### 5.1 Why stateless bounded NIFs?

Dirty schedulers prevent long CPU work from occupying ordinary schedulers, but dirty calls are not instantly cancelled if the calling process exits. A one-window/one-chunk native call provides a natural work unit and hands control back to the BEAM between chunks.

Each call borrows a byte-aligned binary no larger than the configured max_size, validates all parameters independently, computes **only the next chunk**, and optionally hashes that chunk. Native code returns metadata, not the complete payload. Elixir assembles outputs and controls source consumption.

The initial reference design deliberately favors deterministic behavior and testability. A batched or resource-backed design is a later optimization if benchmarks justify it; it must preserve the public contract.

### 5.2 Internal interfaces (not public API)

Suggested native function: cut_window(window, profile_fields, hash_algorithm, eof?) -> tagged result of {length, fingerprint, digest}. The eof? argument is a wrapper convention, not a claim that the upstream v2020 API accepts an EOF flag. M0 must verify this windowing contract against the pinned upstream iterator before it is relied upon.

- Non-final windows must contain exactly max_size bytes.
- EOF windows contain 1..max_size bytes, or no call for empty input.
- Calculate the first cut using the pinned v2020 implementation, not a substitute rolling hash.
- Result length must be in 1..byte_size(window). Non-final length must satisfy min_size..max_size.
- If a result is invalid, return a typed error; do not loop, call unsafe indexing or advance an invalid offset.
- Hash exactly bytes [0, length) of the returned chunk, not the entire input window.
- No retained Env/Term/Binary references beyond the NIF call. No native file access or global mutable state.
- Validate the NIF itself even though FastCDC.Native is not advertised as public API. Public callers can still call exported module functions.
- A panic or native crash is not recoverable as a universal BEAM safety guarantee; no unjustified “crash-proof” claim. Avoid unwrap/expect on externally controlled data and unchecked arithmetic.

## 6. Public API (normative)

### 6.1 Module and signatures

~~~elixir
@spec profile(keyword()) :: {:ok, FastCDC.Profile.t()} | {:error, FastCDC.Error.t()}

@spec chunk(binary(), keyword()) ::
  {:ok, [FastCDC.Chunk.t()]} | {:error, FastCDC.Error.t()}

@spec stream(Enumerable.t(), keyword()) :: Enumerable.t()

@spec file_stream(Path.t(), keyword()) :: Enumerable.t()
~~~

All functions have default options. Calling chunk/2 without options produces metadata only; stream/2 and file_stream/2 return chunk data by default. For chunk/2, validate options first, then input type, then input size; if more than one is invalid, return the first error in that order. A non-Enumerable stream source retains the Enumerable protocol error during enumeration. Invalid file paths and file access failures retain the standard Elixir/File semantics; options are validated first when file_stream/2 is called.

All library-created errors use FastCDC.Error with a stable atom code plus diagnostic details. Eager chunk/2 and profile/1 return tagged errors for invalid public inputs. Lazy functions validate options when called and raise FastCDC.Error on invalid configuration or library-detected input errors; errors encountered while reading the user-provided source occur during enumeration. Exceptions emitted by the upstream Enumerable or File.stream! retain their original semantics; do not silently swallow or reinterpret I/O failures. A native library load failure must be clearly reported with installation guidance; VM-level native crashes are not in the recoverable contract.

### 6.2 Boundary profile

~~~elixir
%FastCDC.Profile{
  algorithm: "fastcdc-v2020-rs/1",
  min_size: 16_384,
  avg_size: 65_536,
  max_size: 262_144,
  normalization: 1,
  seed: 0
}
~~~

| Option | Default | Accepted values |
|---|---:|---|
| min_size | 16 KiB | Even integer 64 B..1 MiB |
| avg_size | 64 KiB | Even integer 256 B..4 MiB |
| max_size | 256 KiB | Even integer 1 KiB..16 MiB |
| normalization | 1 | Integer 0..3 |
| seed | 0 | Integer 0..2^64−1 |

Enforce min_size <= avg_size <= max_size. The range is the intended supported subset of the upstream v2020 implementation; confirm all boundaries against the pinned release prior to release. Even lengths avoid ambiguity in pair-wise scanning; final input length may be odd. Validate integers without truncation, overflow, clamping or coercion. Unknown options, repeated keys and conflicts fail explicitly.

FastCDC.profile/1 accepts only boundary options. The processing APIs accept those options directly, or profile: %FastCDC.Profile{}, not both. Accept only algorithm identifiers supported by the release and validate manually constructed profiles again. Persist the complete profile, not only algorithm/name or avg_size. Target average is a parameter, not a guaranteed achieved statistical mean.

### 6.3 Additional options

| Option | Default | Rules |
|---|---|---|
| hash | :none | :none, :sha256 or :blake3 |
| return | :metadata (chunk); :data (stream/file_stream) | :metadata or :data |
| max_input_bytes | 64 MiB | Eager chunk/2 only; positive integer up to 256 MiB |
| max_chunks | 65,536 | Eager chunk/2 only; positive integer up to 1,048,576 |
| max_fragment_bytes | 1 MiB | stream/file_stream only; positive integer up to 16 MiB |
| read_size | 256 KiB | file_stream only; positive integer <= max_fragment_bytes |

For file_stream/2, validate the effective read_size against max_fragment_bytes even when read_size is omitted: setting max_fragment_bytes below the default read_size requires an explicitly smaller read_size, otherwise raise FastCDC.Error with code :invalid_options at call time.

The proposed limits are product decisions for the first release, not values delivered by the upstream library. Review limits at milestone M0 against workload and memory requirements. Hard limits may be narrowed before 0.1.0 if safety tests require it, but they must stay documented and consistent.

stream/2 accepts an Enumerable whose elements are byte-aligned binaries, including empty binaries. Non-binary terms, iodata lists, non-byte-aligned bitstrings and fragments above max_fragment_bytes result in a documented stream error. No unbounded flattening. Callers wanting huge input fragments must split them upstream. Streaming has no default total file-size cap; applications control total quotas and concurrency.

### 6.4 Chunk type

~~~elixir
%FastCDC.Chunk{
  offset: 0,
  length: 72_156,
  fingerprint: 123456789,
  digest_algorithm: :blake3,
  digest: <<...>>,   # exactly 32 bytes; example placeholder
  data: <<...>>     # exactly length bytes, if return: :data
}
~~~

| Field | Type and semantics |
|---|---|
| offset | Non-negative integer, zero-based absolute offset in the complete source |
| length | Positive integer, size in bytes |
| fingerprint | Unsigned 64-bit upstream Gear fingerprint, possibly 0 for a short tail |
| digest_algorithm | :none, :sha256 or :blake3 |
| digest | nil for :none; otherwise raw 32-byte binary |
| data | nil for :metadata; otherwise byte-exact independent binary of length bytes |

No hex encoding in the hot path. The data mode copies emitted payload to avoid retaining a large parent binary after the caller keeps a small chunk; metadata mode never creates payload copies. The digest is computed regardless of return mode if requested.

**Fingerprint is not a content identity or cryptographic hash.** Documentation and the example CAS use digest_algorithm + digest + size. No claim that a digest is a proof of ownership or a substitute for access control.

### 6.5 Behavior examples

~~~elixir
{:ok, profile} = FastCDC.profile(
  min_size: 16 * 1024,
  avg_size: 64 * 1024,
  max_size: 256 * 1024
)

{:ok, chunks} = FastCDC.chunk(payload,
  profile: profile,
  hash: :sha256
)

# A streamed file, no whole-file reads:
FastCDC.file_stream("large.bin",
  profile: profile,
  hash: :blake3
)
|> Stream.each(fn chunk ->
  # Application owns storage and authorization:
  chunk_store.put(chunk.digest_algorithm, chunk.digest, chunk.data)
end)
|> Stream.run()

# Any compatible enumerable:
source = File.stream!("large.bin", 256 * 1024)
stream = FastCDC.stream(source, hash: :blake3, return: :metadata)
~~~

Example is a proposed API, not executable until the package is implemented. The chunk_store is a caller-defined dependency; it is not part of FastCDC.

### 6.6 Error model

~~~elixir
%FastCDC.Error{code: :invalid_options, details: %{option: :min_size}}
~~~

| Code | Trigger |
|---|---|
| :invalid_options | Unknown/duplicate keys, invalid types, ranges or option combinations |
| :invalid_profile | Unknown algorithm profile or invalid manually built profile |
| :invalid_input | Eager input is not a byte-aligned binary |
| :input_too_large | Eager input exceeds configured limit |
| :invalid_fragment | Stream source yields anything other than byte-aligned binary |
| :fragment_too_large | Stream fragment exceeds max_fragment_bytes |
| :result_limit_exceeded | Eager chunk count would exceed max_chunks |
| :native_error | Unexpected but recoverable failure returned by Rust bridge |

Error messages must be human-readable and stable codes machine-matchable; details must not include full input data or user secrets. Error handling never returns a partial successful eager list. Streaming may already have yielded valid earlier chunks before a later error; applications should commit complete manifests only once enumeration successfully ends.

## 7. Chunking and stream correctness

### 7.1 Required invariants

For a successful finite input X:

- Empty X yields no chunks. Nonempty X yields at least one chunk.
- All lengths are positive; offsets begin at 0, are contiguous, strictly increasing and non-overlapping.
- Sum of lengths equals byte_size(X). Concatenating returned data exactly reproduces X.
- Each non-final chunk respects min_size and max_size. The final chunk can be shorter than min_size, but never exceeds max_size.
- Boundaries and fingerprints are deterministic for identical profile and input regardless of target platform and API mode.
- For all finite legal source fragmentations whose concatenation equals X, eager and streamed results have identical offsets, lengths, fingerprints, digest algorithms and digests when boundary and hash options match, subject to eager limits. With return: :data on both calls, their data also matches. The default complete structs differ because chunk defaults to :metadata and stream defaults to :data.
- Changing hash or return mode cannot change offsets, lengths or fingerprints.
- A short read is not EOF. Empty fragments do not create empty chunks. Emit the final remainder once, only after genuine exhaustion.
- Early downstream halt discards unprocessed data; it must not fabricate a final chunk or traverse the entire source.
- No input mutation or side effects outside the caller's enumerable.

### 7.2 Eager binary path

1. Validate source/options and reject oversized input before processing.
2. Traverse at absolute offset. Pass a borrowed subbinary of at most max_size to the NIF; mark final window when no additional input follows.
3. Validate cut result, calculate global offset, build the Chunk.
4. In data mode copy exactly the consumed subbinary; otherwise skip payload creation.
5. Increment by length and enforce max_chunks before adding a result.
6. On error return tagged failure with no partial success list.

### 7.3 Lazy streaming path

Use a cursor backed by Elixir Enumerable suspension or another verified lazy mechanism. Do not read an entire input source. Cursor owns source continuation, profile, unread bytes, running offset and EOF state.

Suggested refilling strategy: use a contiguous bounded lookahead buffer and an offset into it. Fill up to approximately 2 * max_size, or until upstream EOF; process one logical chunk at a time while at least max_size bytes are available, preserving remainder. At EOF, drain all remaining bytes with final windows. When full lookahead is not available and EOF has not been observed, continue filling rather than declaring a cut at the arbitrary read boundary.

A refill may read ahead up to that bounded target plus one legal fragment; document potential latency before first yield on live slow sources. Avoid rebuilding a full buffer on every one-byte input fragment or re-copying all previously consumed bytes per cut. Coalesce small fragments in bounded groups and use views where safe; releasing consumed parent binaries and avoiding O(n²) concatenation are explicit benchmark review items.

- Bound fragment bookkeeping as well as payload bytes: coalesce tiny fragments into bounded groups or use another design with explicitly bounded cursor metadata. Test one-byte fragments and small subbinaries of large parent binaries, including retention after consumed fragments are released.
- Use a fresh cursor per enumeration, subject to whether the source itself supports re-enumeration.
- Emit at most one logical output per pull from the cursor; never hold an unbounded result list.
- On completion, early halt or library-detected error, halt any still-live upstream continuation and release resources owned by the cursor; propagate downstream and upstream exceptions without changing their semantics and run applicable cleanup. Resource cleanup depends on the upstream Enumerable honoring its protocol. File I/O remains in Elixir. Test custom resource sources with cleanup callbacks, downstream exceptions, upstream exceptions during refill, invalid fragments and early halt. Enum.take(stream, 0) may never start the source: verify no resource is opened rather than requiring cleanup of an unopened resource.
- Logical retained payload at rest: at most approximately 2 * max_size + max_fragment_bytes, plus bounded cursor metadata and current output. Refilling may temporarily allocate an additional window. The consumer can retain output independently and invalidate a process-wide memory bound; RSS and allocator behavior are measured, not universally promised.
- No default prefetch background task, unbounded mailbox, native lock, per-stream process, or caller-independent buffering.
- For source fragments larger than the configured limit, raise :fragment_too_large; do not silently concatenate arbitrary data.

## 8. Security, resource policy and compatibility

- All byte sizes and offsets use checked arithmetic in Rust. Validate both API and bridge parameters.
- No atoms from arbitrary strings, no unsafe code in the wrapper, no unchecked binary slicing, no panic on malicious options. Test arbitrary invalid terms and integers.
- Native code runs on DirtyCpu; no long-running regular NIF. Bound each call by max_size. Applications retain responsibility for concurrency, quotas, backpressure and hostile request exposure.
- A seed changes chunk boundaries, not cryptographic confidentiality. No cross-tenant dedup by default or security assurances about equality leaks.
- Digest-based storage is architecture-independent; careful with keys, namespace, integrity, authorization and potential disclosure of object existence.
- No network or filesystem access in native layer.
- Audit Cargo dependencies and release checksums. Do not bypass NIF checksum verification or download arbitrary URLs.

### 8.1 Versioned compatibility

fastcdc-v2020-rs/1 is the public compatibility profile for 0.1.0. Pin upstream crate and checked-in golden fixtures. Persist algorithm id and every parameter in manifests. If an upstream update changes public boundaries or fingerprints, it cannot silently be applied to existing profile. Preserve profile implementation or introduce an explicitly selectable new profile and migration docs. Hash algorithm choices are separately recorded in manifests. FastCDC algorithms in other languages or upstream versions are not assumed wire-compatible.

Compatibility promise is conditional on passing cross-architecture fixtures. Major releases may remove old profiles with clearly documented migration; never silently reinterpret stored manifests.

## 9. Acceptance test plan

| ID | Requirement / test | Release gate |
|---|---|---|
| AC-01 | Rust oracle on pinned 5.0.0 produces exact offsets, lengths and fingerprints for committed golden fixtures | Exact match |
| AC-02 | Empty, 1 byte, min−1/min/min+1, max−1/max/max+1; odd lengths | All invariants pass |
| AC-03 | Random, repeated, all-zero and low-entropy binary inputs; random profiles in supported ranges | Reassemble exact original |
| AC-04 | Single fragment, one-byte fragments, arbitrary partitions, empty fragments, source chunk boundaries and EOF; matching hash and return options and differing API defaults | Exact boundary, fingerprint and digest parity; data parity when both return data |
| AC-05 | Hash :none/:sha256/:blake3; metadata/data; verify SHA256 and BLAKE3 against independent known vectors | Identical boundaries, correct digest/data |
| AC-06 | Invalid types/options, duplicates, overflow, bad range, conflicts, oversized eager/fragment/output | Documented typed errors, no VM crash |
| AC-07 | Custom Enumerable raises during refill; invalid fragments; Enum.take(..., 0/1/N); consumer raises; file closed after halt | Applicable cleanup proven for protocol-compliant sources, no fabricated tail; take 0 does not open the source |
| AC-08 | Numerous concurrent callers with scheduler heartbeat, cancellation and stress; bounds at extreme min/max | No unbounded native call or buffer; safety tests pass |
| AC-09 | Same fixtures on every advertised architecture/OS | Byte-exact parity |
| AC-10 | Clean Hex install uses precompiled artifact without Rust; source fallback works when explicitly requested | Both installation paths validated |
| AC-11 | Native build uses exact lockfile; release artifacts checksummed; docs and examples compiled/tested | Pass |
| AC-12 | Large streamed file with consumer discarding chunks; repeat with larger file; one-byte fragments and small subbinaries of large parents | Payload and cursor bookkeeping bounded independent of file size; assess parent retention and publish process/binary memory and RSS evidence |
| AC-13 | Package license and notices, README, API docs, limits, versioning and failure behavior | Reviewer sign-off |

Golden fixtures must come from an independent direct Rust oracle, not the Elixir wrapper itself. Compare windowed calls with the pinned upstream iterator at max−1/max/max+1, odd tails, all normalization levels, nonzero seeds and valid equal-size parameters; drain final windows that contain multiple cuts. Verify the effective file read_size default and explicit override, default return modes, and error precedence. Fuzz source options and binary inputs, using a separate test harness/process for native fault detection; do not promise every possible native fault is prevented.

## 10. Performance evaluation

Test fixed-size chunking (same target and a matched achieved mean), native Rust oracle and an equivalent pure Elixir implementation if available. Separate boundaries-only from strong hashing, metadata from data output, warm memory input from file streaming. Compare like-for-like hash, payload copies, inputs, CPU and units.

Datasets: 1 KiB, 1 MiB, 64 MiB, 1 GiB; random, repetitive, zero-filled, versioned text/tar/database exports/build artifacts; insert/delete/replace/append. Public or licensed fixture files only. Reuse existing synthetic experiment as an illustration, not as an actual NIF benchmark.

Metrics: throughput MiB/s, p50/p95/p99 operation latency, native window duration, scheduler heartbeat jitter under load (1/4/16/32 callers), BEAM process/binary memory + OS RSS, total output size, chunk count and forced-max distribution. Record machine architecture, CPU, RAM, Elixir, OTP, Rust, NIF ABI, profile and input hashes. Benchee plus reproducible shell/OS instrumentation; no unreliable throughput gates on shared CI.

Required: benchmark report committed, show correctness and bounded streaming behavior. Do not publish arbitrary “10x” claims. Establish native overhead and latency on representative developer machines before deciding on batch optimizations. Compare zero and nonzero seeds, including small chunk profiles, to expose repeated seeded-table setup costs. Sustained performance must be evaluated with SHA256 and BLAKE3 separately. If default-profile NIF overhead dominates direct Rust in large binary tests, investigate before publishing a performance claim.

## 11. Release support matrix

Candidate minimum Elixir 1.15 / OTP26; test only compatible Elixir/OTP pairs, including current OTP 27/28/29, confirmed against the actual Rustler/NIF ABI and official compatibility docs during M0. Do not advertise unsupported combinations.

P0 precompiled target candidates (all must pass or be explicitly excluded from declared support):
- x86_64-unknown-linux-gnu
- aarch64-unknown-linux-gnu
- aarch64-apple-darwin
- x86_64-apple-darwin

P1: Linux musl (useful for Alpine), Windows. Publish source-build instructions for supported build targets. Pin Rust and NIF ABI as needed; artifacts use RustlerPrecompiled checksum verification and release asset names. No publishing until clean installation from the built Hex artifact has been verified on supported OS/architecture and absent Rust toolchain. Test source fallback independently.

## 12. Suggested repository layout

~~~text
fastcdc/
├── README.md
├── PRD.md
├── LICENSE
├── CHANGELOG.md
├── SECURITY.md
├── CONTRIBUTING.md
├── THIRD_PARTY_NOTICES.md
├── mix.exs
├── mix.lock
├── lib/
│   ├── fast_cdc.ex
│   └── fast_cdc/
│       ├── chunk.ex
│       ├── profile.ex
│       ├── options.ex
│       ├── error.ex
│       ├── native.ex
│       └── stream.ex
├── native/fastcdc_nif/
│   ├── Cargo.toml
│   ├── Cargo.lock
│   └── src/lib.rs
├── test/
│   ├── fixtures/
│   ├── fast_cdc_test.exs
│   ├── stream_test.exs
│   ├── property_test.exs
│   └── native_safety_test.exs
├── bench/
│   ├── chunking.exs
│   └── README.md
├── examples/
│   └── dedup_manifest.exs
└── .github/workflows/
    ├── ci.yml
    └── release.yml
~~~

The module/file layout is a suggested implementation detail, not a mandate to create unnecessary abstractions. Keep public API surface small.

## 13. Milestones and exit criteria

| Milestone | Deliverables | Suggested effort |
|---|---|---|
| M0 — technical spike | Confirm crate version/ranges/toolchain, Rustler boilerplate and direct oracle; verify one-window and EOF semantics and measure zero/nonzero seed setup | 0.5–1 day |
| M1 — core | Profile/validation/Error/Chunk, bounded native cut, eager chunk, digest options, golden tests | 1–2 days |
| M2 — stream | Lazy cursor, arbitrary segmentation parity, bounded file stream, cancellation and cleanup, memory tests | 1–2 days |
| M3 — hardening | Properties/fuzz, failure/limit checks, concurrency + scheduler benchmark, docs | 1–3 days |
| M4 — release candidate | CI matrix, precompiled artifacts, checksum, packaging tests, docs, examples, changelog | 1–2 days |

Spike is the first implementation gate. The milestone ranges total approximately 5.5–11 working days for an experienced engineer with AI support; CI, platform validation, bug fixes and scope decisions may extend that estimate.

### Release definition of done

- AC-01 through AC-13 verified; no unacknowledged failed test or unsupported platform claim.
- CI green for documented matrix and both packaging paths.
- Source review covers all native inputs and limits, streaming EOF/halt, versioned profiles and hash semantics.
- No security misrepresentation or unjustified throughput claims.
- HexDocs and README include installation, supported targets, binary/stream examples, semantics, explicit limits, use cases and non-goals.
- Tag/release 0.1.0 only after package name recheck and owner approval. Repository creation, public publishing and contacting maintainers are separate actions, not authorized by this document alone.

## 14. Adoption plan and product metrics

Release a useful local CAS manifest example, technical article on insert/delete boundary reuse and scheduler benchmark results; avoid claims of being the first implementation. Seek technical feedback from independent BEAM developers building storage, specifically Atlas and NeonFS maintainers if appropriate. No unsolicited contact by implementation agents.

Track 30/60/90-day downloads (not unique users), GitHub stars, issues with real use cases, dependants, and independently reported integrations. Decide whether to add CAS/Redb integrations only after evidence of demand, and keep them separate packages. No numerical adoption forecast is supported.

## 15. Risks and decisions still to verify

| Risk | Mitigation |
|---|---|
| Standalone niche small | Release narrow primitive first; validate with real consumers |
| Native crash or VM scheduler pressure | Safe Rust wrapper, capped DirtyCpu calls, invalid-input/fuzz testing and measured fairness |
| Streaming boundary drift | Full lookahead until EOF, pinned oracle, fragmentation tests |
| Excess copies or tiny-fragment overhead | Bounded lookahead/cursor, careful coalescing, benchmark before optimization |
| Gear fingerprint misused as content identity | Separate digest option and explicit documentation |
| Silent version incompatibility | Versioned profile, golden tests, lockfile, no implicit algorithm changes |
| Precompiled artifact failure | Supported matrix proven, checksum, source fallback smoke tests |
| Unproven performance advantage | Publish reproducible representative end-to-end measurements |
| Long dirty call cancellation | One cut per native call, bounded work, stop consuming after halt |

Open only to verification in M0: exact Rustler/OTP/toolchain version compatibility, specific upstream 5.0.0 limits and matching behavior, profile golden-vector generation, expected NIF-call overhead and memory budget. No architectural decision requiring a broader product scope is pending.

## References

- Prior research: FastCDC-Elixir-Research.md (19 December 2026).
- [FastCDC 2016 paper](https://www.usenix.org/conference/atc16/technical-sessions/presentation/xia)
- [FastCDC 2020 paper](https://ieeexplore.ieee.org/document/9055082)
- [Upstream fastcdc-rs](https://github.com/nlfiedler/fastcdc-rs)
- [v2020 documentation](https://docs.rs/fastcdc/latest/fastcdc/v2020/)
- [Rustler NIF documentation](https://docs.rs/rustler/latest/rustler/attr.nif.html)
- [Erlang NIF runtime](https://www.erlang.org/docs/26/man/erl_nif.html)
- [RustlerPrecompiled](https://rustler-precompiled.hexdocs.pm/RustlerPrecompiled.html)
- [Atlas native chunking code](https://github.com/sanjaibalajee/atlas/blob/main/apps/atlas/native/atlas_native/src/chunking.rs)
- [NeonFS](https://github.com/jimsynz/neonfs)
- [BLAKE3](https://github.com/BLAKE3-team/BLAKE3)

**End of PRD.** No repository, package, native implementation or benchmark release has been created by this specification.
