# Contributing

```sh
export FASTCDC_BUILD=1
mix deps.get
mix test
mix format --check-formatted
(cd native/fastcdc_nif && cargo fmt --check && cargo clippy --release -- -D warnings)
mix run scripts/fuzz.exs 60
```

Golden fixtures come from the upstream Rust iterator, never from this library:

```sh
cd m0/oracle && cargo run --release --locked -- golden > ../../test/fixtures/golden-v2020.txt
```

A diff in that file means boundaries changed. That needs a new profile algorithm identifier.

## Releasing

Releasing needs the maintainer's approval.

1. Recheck that the `fastcdc` package name is free on Hex.
2. Set the version to `0.1.0` in `mix.exs`, date the CHANGELOG entry, commit.
3. Tag `v0.1.0` and push the tag. `release.yml` attaches the four libraries to a draft release.
4. Publish the release. Its assets must be downloadable without authentication, so the repository must be
   public.
5. `mix rustler_precompiled.download FastCDC.Native --all --print` writes the checksum file.
6. `mix hex.build --unpack`, then install that directory into a fresh project on a machine without Rust, and
   again with `FASTCDC_BUILD=1`.
7. `mix hex.publish`.
