# FastCDC PRD — initial review

Date: 2026-12-19

This is a review of the specification, not a completed M0 spike. The pinned crate, the native wrapper, streaming cleanup and the release matrix have not been tested.

## Findings

1. **Parity is ambiguous with the API defaults (§6.1, §7.1, AC-04).** `chunk/2` defaults to metadata, while `stream/2` defaults to data. Their complete `Chunk` structs therefore cannot be equal by default. Define parity over offsets, lengths, fingerprints and digest fields with matching hash options; compare data only when both calls use `return: :data`. Add explicit tests for the different defaults.

2. **The memory requirement needs a bound on fragment bookkeeping (§7.3, AC-12).** A byte bound does not bound overhead if a cursor stores millions of tiny fragments as separate list cells or binary references. Specify a maximum coalescing group or other bounded metadata strategy, and measure process memory with one-byte fragments as well as ordinary file reads. Also test fragments that are small subbinaries of much larger parent binaries: logical byte count alone does not prove parent storage has been released.

3. **Cleanup claims need precise ownership and exception tests (§7.3, AC-07).** A suspended `Enumerable` continuation must receive halt on downstream termination and on errors that the wrapper controls. Test downstream exceptions, upstream exceptions during refill, invalid fragments and `Enum.take/2`; state which cleanup behavior depends on the upstream enumerable honoring the protocol. In particular, `Enum.take(stream, 0)` may never start the source and should not be expected to close an unopened resource.

4. **EOF and window behavior require an oracle, including the exact max-size boundary (§5.2, §7.2–7.3).** The 2020 API exposes `cut` and returns a fingerprint and an end offset; the proposed `eof?` flag is a wrapper-level convention, not proof of equivalence. Check one-window results against the pinned 5.0.0 iterator for lengths at max−1/max/max+1, odd tails, every normalization level, nonzero seeds and equal size parameters. Verify final windows that contain more than one cut are drained correctly. [Upstream API documentation](https://docs.rs/fastcdc/5.0.0/fastcdc/v2020/struct.FastCDC.html).

5. **Nonzero seed overhead should be measured (§5, §10).** Upstream describes seeded Gear tables; constructing chunker state for every cut may impose extra repeated setup. Compare zero and nonzero seeds in the M0 spike, including small chunk profiles, before concluding that a stateless per-chunk interface meets throughput and latency goals. [Upstream v2020 documentation](https://docs.rs/fastcdc/5.0.0/fastcdc/v2020/index.html).

6. **Defaults can conflict when only one option changes (§6.3).** `file_stream(path, max_fragment_bytes: 1024)` conflicts with the default 256 KiB `read_size`. Specify that this is an invalid option combination unless `read_size` is also reduced, or explicitly define a derived default. Test both omission and explicit values.

7. **Error precedence and unsupported source types are unspecified (§6.1, §6.6).** Specify which error wins when eager input and options are both invalid, and what happens when `stream/2` receives a term without an `Enumerable` implementation or `file_stream/2` receives an invalid path. Preserve upstream exceptions where intended and test the chosen contract.

8. **Time estimate does not follow the milestone ranges (§13).** The ranges sum to 5.5–11 days, before platform and release uncertainty, rather than 5–9 days. Align the ranges or present the figure as a separate, explicitly optimistic estimate.

## Next verification

- Inspect the released 5.0.0 source and independently run a direct Rust oracle. The available web responses were inconsistent about the version behind `latest`; use the exact crate artifact and lockfile, not a floating documentation URL.
- Measure the proposed buffer implementation and scheduler behavior with real code; no release gates have been passed yet.
- Confirm the toolchain, supported Elixir/OTP pairs, precompiled installation, licensing and package availability at the milestones stated in the PRD.
