# FastCDC for Elixir

[![CI](https://github.com/ivan-podgurskiy/fastcdc/actions/workflows/ci.yml/badge.svg)](https://github.com/ivan-podgurskiy/fastcdc/actions/workflows/ci.yml)
[![Hex.pm](https://img.shields.io/hexpm/v/fastcdc.svg)](https://hex.pm/packages/fastcdc)
[![HexDocs](https://img.shields.io/badge/hex-docs-blue.svg)](https://hexdocs.pm/fastcdc)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

Content-defined chunking (FastCDC v2020) for binaries, enumerables and files, through a small Rust NIF over
the [`fastcdc`](https://crates.io/crates/fastcdc) crate 5.0.0.

**Status: 0.1.0 is not released yet.** It is not on Hex and there are no published precompiled artifacts.

## Installation

Until the release, use a Git dependency and build from source (needs Rust 1.96.1):

```elixir
{:fastcdc, github: "ivan-podgurskiy/fastcdc"},
{:rustler, "~> 0.38.0"}
```

A `-dev` version is always built from source.

After release, the normal install downloads a precompiled library and checks it against a checksum file. No
Rust is needed:

```elixir
{:fastcdc, "~> 0.1.0"}
```

To build from source instead, add Rustler to your own project (it is optional for `fastcdc`, so it is not
pulled in for you), then set `FASTCDC_BUILD=1` and recompile:

```elixir
{:fastcdc, "~> 0.1.0"},
{:rustler, "~> 0.38.0"}
```

```bash
FASTCDC_BUILD=1 mix deps.compile fastcdc --force
```

| requirement | value |
|---|---|
| Elixir / OTP | Elixir 1.16+ / OTP 26+ (CI pairs: 1.16/26, 1.18/27, 1.19/28, 1.20/29) |
| precompiled targets | `aarch64-apple-darwin`, `x86_64-apple-darwin`, `aarch64-unknown-linux-gnu`, `x86_64-unknown-linux-gnu` |
| NIF version | 2.15 |

Linux musl and Windows are not supported yet.

## Quick start

```elixir
# A binary already in memory: metadata only by default.
{:ok, chunks} = FastCDC.chunk(payload, hash: :sha256)

# A file, read lazily.
FastCDC.file_stream("large.bin", hash: :blake3)
|> Enum.each(fn chunk -> MyStore.put(chunk.digest_algorithm, chunk.digest, chunk.data) end)

# Any enumerable of binaries. Fragmentation does not change the result.
File.stream!("large.bin", 65_536) |> FastCDC.stream(return: :metadata) |> Enum.to_list()
```

`MyStore` is your code. A runnable manifest example is in [`examples/dedup_manifest.exs`](examples/dedup_manifest.exs).

## Why?

Fixed-size blocks shift after a single inserted byte, so almost nothing after it deduplicates. Content-defined
boundaries move with the content. In the [benchmark](bench/README.md), 98.5% of a 16 MiB input was reused after
an insert, against 29.3% with fixed blocks. This library adds lazy streaming with bounded memory and optional
SHA-256 or BLAKE3 digests on top of the Rust `fastcdc` crate.

## Profiles and compatibility

Boundaries depend on every profile field. Persist the whole `FastCDC.Profile` (algorithm
`fastcdc-v2020-rs/1`, sizes, normalization, seed) and the digest algorithm with your manifests. A change that
moves boundaries or fingerprints gets a new algorithm identifier, never a silent update. Other FastCDC
implementations and versions are not assumed to be compatible.

Options, defaults and accepted ranges are listed in the `FastCDC` module docs. Error codes are in
`FastCDC.Error`.

## Limits and behavior

- `chunk/2` accepts up to 64 MiB and 65536 chunks by default (hard limits 256 MiB and 1048576). Use
  `stream/2` or `file_stream/2` for larger input.
- Stream fragments are limited to 1 MiB by default, 16 MiB at most. There is no total size limit: enforce your
  own quotas and concurrency.
- A stream buffers about `2 * max_size + max_fragment_bytes`, so the first chunk of a slow source is delayed.
- An error in the middle of a stream can follow valid chunks. Commit a manifest only after enumeration ends.
- Each native call cuts one chunk on a dirty CPU scheduler. Killing the caller does not interrupt a call that
  is already running.
- The Gear `fingerprint` is not a content identity. Use the digest and length.

Measurements are in [`bench/README.md`](bench/README.md), security notes in [`SECURITY.md`](SECURITY.md).

## Not included

No storage engine, S3 adapter, database, sync protocol, compression, encryption, Merkle tree or
deduplication service.

## License

MIT. Third-party notices are in [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md).
