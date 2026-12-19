# Benchmarks

Measured 2026-12-19 on an Apple M1 Max, 32 GB, macOS (Darwin 27.3.0), Elixir 1.18.3, OTP 27.3.4.12, Rust 1.96.1,
NIF 2.15, default profile unless stated. **The machine was busy** (load average 6 to 12), so treat tails as
noisy and do not compare runs across days. These are single runs, not throughput guarantees.

```sh
FASTCDC_BUILD=1 mix run bench/chunking.exs     # ORACLE=<m0/oracle release binary> adds a Rust baseline
FASTCDC_BUILD=1 mix run bench/scheduler.exs
FASTCDC_BUILD=1 /usr/bin/time -l mix run bench/memory.exs file 1024
```

## Throughput, 64 MiB random input

| job | average ms | 99th percentile ms |
|---|---:|---:|
| fixed 80 KiB blocks + SHA-256 (`:crypto`) | 31.3 | 32.5 |
| CDC boundaries only | 37.0 | 44.6 |
| CDC stream of 256 KiB fragments, data returned | 42.8 | 49.6 |
| CDC + SHA-256 | 75.7 | 96.4 |
| CDC + BLAKE3 | 82.1 | 88.0 |

The direct Rust iterator did 2365 MiB/s (boundaries only, median of 9), against about 1730 MiB/s through the
library. Default profile on that input: 818 chunks, mean 82040 B, 3 forced cuts at `max_size`.

## Reuse after one edit at offset 5,000,000 of 16 MiB

Share of the new version's bytes already present, keys are SHA-256 plus length.

| edit | CDC | fixed 80 KiB |
|---|---:|---:|
| insert 8 B | 98.5% | 29.3% |
| delete 1000 B | 98.5% | 29.3% |
| replace 1000 B | 98.5% | 99.5% |
| append 1000 B | 100.0% | 99.7% |

Synthetic random data. Text, tar, database export and build artifact datasets were not measured.

## Seeds

16 MiB, median of 5: small profile (64/256/1024) 313 ms with seed 0 and 246 ms with seed 1; default profile
9 ms for both. The difference for small chunks is within this machine's noise: an earlier direct Rust run
showed the opposite (seed 1 about 2.3 times slower).

## Memory, chunks discarded

| run | peak process KiB | peak VM binary KiB | max RSS MiB |
|---|---:|---:|---:|
| `file_stream`, 64 MiB | 651 | 3874 | 100 |
| `file_stream`, 1 GiB | 634 | 4469 | 99 |
| 1-byte fragments, 4 MiB | 235 | 1858 | 98 |
| 1-byte fragments, 16 MiB | 230 | 1818 | 100 |
| 2000 slices of 100 B from separate 1 MiB parents | 595 | 1494 | 99 |

Memory did not grow with input size. One-byte fragments run at roughly 8 MiB/s.

## Scheduler

One-window call latency (microseconds, 100 calls), then lateness of `Process.sleep(1)` in another process
(includes about 1000 us of timer granularity; idle p99 was 3529).

| window | p50 | p99 | heartbeat p99, 32 callers |
|---|---:|---:|---:|
| 256 KiB | 138 | 6643 | 3744 |
| 256 KiB, SHA-256 | 288 | 523 | 5113 |
| 256 KiB, BLAKE3 | 293 | 397 | 5651 |
| 16 MiB | 7904 | 8314 | 15966 |
| 16 MiB, SHA-256 | 20330 | 78646 | 14514 |
| 16 MiB, BLAKE3 | 18078 | 19403 | 14256 |

With default sizes a call is well under 1 ms. At `max_size: 16 MiB` one call takes about 8 to 20 ms (79 ms
worst seen) and cannot be interrupted, which is why it runs on a dirty CPU scheduler.
