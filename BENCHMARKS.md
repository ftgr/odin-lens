# Benchmarks

M11 measurements. Results are machine-specific; use `make bench` to reproduce.

## Environment

- Date: 2026-11-29
- Machine: Linux 7.3.4-300.fc45.x86_64, x86_64, 24 logical CPUs
- Compiler: `odin version dev-2026-11-nightly:9a69916`
- Corpus: `$(odin root)/core` — 1,433 `.odin` files, 30,560,751 bytes, 6,811,943 tokens
- Build: `make release` (`-o:speed`), debug only where noted

Commands:

```sh
make bench-build
./out/bench lex "$(odin root)/core"
./out/bench index "$(odin root)/core"
make bench
```

`symbols`/`tokens` wall time and peak RSS use `/usr/bin/time -f '%e %M'`, with
output discarded.

## Before M11

Measured before the M11 changes, on the same machine.

| Workload | Wall | Peak RSS |
|---|---:|---:|
| `symbols core` (text) | 0.39 s | 71.8 MB |
| `symbols core --json` | 0.49 s | 71.6 MB |
| `tokens` on concatenated 30 MB corpus | 1.26 s | 505 MB |
| `odin test src/lexer` (debug, corpus) | ~4.1 s | — |
| RPC `index core` (debug) | ~4.35 s | — |

## After M11

| Workload | Wall | Peak RSS | Change |
|---|---:|---:|---|
| `symbols core` (text) | 0.31 s | 71.8 MB | ~20% faster |
| `symbols core --json` | 0.41 s | 71.7 MB | ~16% faster |
| `tokens` on concatenated 30 MB corpus | 1.11 s | 32.7 MB | 12% faster, 94% less RSS |
| `odin test src/lexer` (debug, corpus) | 1.67 s | — | ~59% faster |
| RPC `index core` cold (debug) | 1.85 s | — | ~57% faster |
| RPC `index core` no-op repeat (debug) | 0.01 s | — | incremental fast path |

Lexer-only harness (`./out/bench lex`):

```
files=1433 bytes=30560751 tokens=6811943 seconds=0.215
mb_per_s=135.4 tokens_per_s=31658063
```

Serial index harness (`./out/bench index`):

```
files=1433 symbols=83423 seconds=0.274
files_per_s=5238 symbols_per_s=304961
```

## Changes kept

1. **Streaming the token dump** with a 256 KiB chunk buffer. The CLI no longer
   materializes every token; peak RSS for a 30 MB input dropped from ~505 MB to
   ~33 MB. Chunk buffering also recovered the formatting throughput lost by
   writing one token at a time.
2. **Keyword switch** instead of a linear scan over the keyword enum.
3. **First-byte operator buckets** built once with `@(init)`, preserving the
   canonical longest-first table and its coverage tests.
4. **RPC incremental fast path**: a path/size/mtime signature over the tree
   makes a repeated `index` request a no-op when nothing changed.

## Changes rejected by measurement

**Parallel file indexing.** Implemented with per-worker arenas and a merge into
the final index, then measured:

| Workers | Index time |
|---:|---:|
| 1 | 0.273 s |
| 2 | 0.280 s |
| 4 | 0.281 s |
| 8 | 0.282 s |

No gain on this corpus; merge/allocation overhead matches the small per-file
work. The implementation was removed rather than kept as speculative complexity.

**Chunked file reads.** Core files are small (largest observed ~105 KB), and the
whole-file cursor is not a memory bottleneck. No code change was kept.

## Notes

- Debug numbers include memory tracking and are not comparable to release.
- `symbols` still allocates the full index; streaming applies to `tokens`.
- RPC incremental reuse is a signature fast path, not per-file incremental
  re-parsing. A same-size/same-mtime content edit intentionally reindexes on the
  next mtime change; a no-op request is the common editor case.
