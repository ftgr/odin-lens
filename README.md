# odin-source-indexer

A source indexer and lexer for [Odin](https://odin-lang.org/), written in Odin.
The goal is to answer questions like *"where is this symbol declared?"* from the
command line, without running the compiler or a language server.

This is a personal learning project for Boot.dev's Personal Project 1, built in
public one milestone at a time.

## Status

Milestones 0–11 are complete: `tokens <file>` prints one token per line as
`line:column kind text`, covering identifiers, keywords, operators, punctuation,
numeric literals (including `0h` hex floats), interpreted, raw, and
triple-quoted strings, and rune literals. Line comments and nested block comments
are skipped by default; the lexer can retain them as `Comment` tokens. Positions
are 1-based, columns count runes, tabs count as one column, and CRLF counts as
one line break. `symbols <file-or-dir>` lists top-level declarations as
`file:line:column<TAB>kind<TAB>name`, including packages, imports, procedures,
structs, unions, enums, bit sets, types, constants, and variables. Directories
are walked recursively with two arenas (long-lived index, per-file scratch) and
counters go to stderr. Text and `--json` output are sorted by file, line, name,
then column; `--json` emits the envelope from
[`GUIDE.md` §6.3](GUIDE.md) with enum names (`"Procedure"`, not a number). The
test suite includes golden symbols/token files, a token-kind coverage check, a
corpus test that tokenizes the whole standard library, and a Python differential
harness that checks the lexer and symbol names against the Odin compiler.
`serve` exposes the same index over JSON-RPC on stdin/stdout, with a no-op
fast path for repeated index requests. See [`BENCHMARKS.md`](BENCHMARKS.md) for
the measured performance work.

## What it does

Today the CLI validates a command, prints usage, dumps the token stream for
`tokens`, and indexes top-level declarations for `symbols`. It provides:

- `symbols <file-or-dir> [--json]` — list declarations (packages, imports,
  procedures, structs, unions, enums, bit sets, types, constants, variables) with
  file, line, and column, walking directories recursively. `--json` prints the
  `GUIDE.md` §6.3 envelope.
- `tokens <file>` — dump the lexer's token stream, one token per line.
- `serve` — JSON-RPC over stdin/stdout for editor integration.

Contract: stdout is data only (safe to pipe) and diagnostics go to stderr.
Exit `0` means the requested output is complete, `1` means the input could not be
read or `symbols` found nothing to print, and `2` is a usage error. A malformed
literal becomes an `Invalid` token and is reported once as
`file:line:column: error` on stderr, while the rest of the file is still
tokenized.

## Clone and run

```sh
git clone https://github.com/ftgr/odin-source-indexer.git
cd odin-source-indexer

make build
./out/debug/odin-source-indexer help

# JSON output is stable and pipeable
./out/debug/odin-source-indexer symbols src --json | python3 -m json.tool

# or build and run in one step
make run
```

The debug build is the development default; `make release` produces an
optimised binary in `out/release/`.

## Requirements

- [Odin](https://odin-lang.org/docs/install/) `dev-2026-10` or newer, on `PATH`
- `odinfmt` (only needed for `make fmt` and `make verify`)
- Python 3.11+ and pytest (only needed for the differential harness)
- GNU make, on Linux

## Commands

| Command | Purpose |
| --- | --- |
| `symbols <file-or-dir> [--json]` | List declarations as `file:line:column kind name` or the §6.3 JSON envelope |
| `tokens <file>` | Dump the token stream as `line:column kind text` |
| `serve` | JSON-RPC server over stdin/stdout (see below) |
| `help`, `-h`, `--help` | Show usage |

## Known limitations

- File tags such as `#+build linux` are not recognized as a single `FileTag`
  token; they currently lex as `#`, `+`, and an identifier. The token kind is
  reserved for a later milestone.
- Symbol extraction is deliberately depth-0 only, so declarations inside a
  top-level `when` block are not indexed. The differential harness reports these
  separately as expected `nested` misses.
- `odin doc` omits `@(private)` declarations and aliases such as
  `alias :: other_name`; the harness counts those as expected differences rather
  than failures. Kind classification remains a heuristic, so the M9 pass/fail
  contract compares declaration names, not kinds.

## Development

```sh
make check    # type-check with vet + strict style (fast inner loop)
make test     # one `odin test` run per package, including the stdlib corpus
make corpus   # only the stdlib corpus test
make fmt      # format src/, testdata/, and tools/ in place
make golden   # regenerate testdata/golden, then review the diff
make verify   # fmt-check + check + tests; the pre-commit gate
make differential-setup  # create .venv and install pytest
make differential        # compiler oracle, lexer + symbol names (slow)
make differential-unit   # harness parsers only (no compiler)
make rpc-test            # Python JSON-RPC round-trip tests (slow)
make bench               # release benchmark over the stdlib corpus
make clean    # remove out/ and .cache/
```

The corpus test tokenizes the standard library that belongs to the active
compiler (`$(odin root)/core`). Point it elsewhere with
`make test CORPUS=/path/to/core`.

## Differential harness

`make differential` runs the Python suite in `tests/differential/`. It uses the
Odin compiler as the oracle:

- **Lexer:** every file in a compiler-accepted package, plus 200 generated
  snippets, must tokenize with zero lexer errors.
- **Symbols:** declaration names from `odin doc` are compared with
  `symbols --json`, restricted to files the compiler actually compiled for the
  current target.
- Results are cached in `.cache/differential/` by file content, compiler version,
  and flags. Delete the directory or pass `--refresh-cache` to force a rerun.
- Per-run options: `--packages time,strings`, `--snippets N`, `--seed N`,
  `--jobs N`, `--max-failures N`, `--strict-known-issues`.

Rejected packages (examples, deprecated packages, deliberate `#panic`s) are
reported as skipped, not as failures. Remaining explained differences live in
`tests/differential/known_issues.toml`; `--strict-known-issues` fails if an entry
goes stale. The differential suite is separate from `make verify` because it
needs the venv and is slower than the Odin-only gate.

## Performance

M11 added a release benchmark harness (`tools/bench/`, `make bench`), streaming
token output, faster keyword/operator dispatch, and an RPC no-op reindex fast
path. The before/after numbers and the rejected parallel/chunking experiments are
in [`BENCHMARKS.md`](BENCHMARKS.md).

## JSON-RPC server

`./out/debug/odin-source-indexer serve` speaks JSON-RPC 2.0 over stdin/stdout
using `Content-Length` framing. stdout contains protocol bytes only; all logs go
to stderr.

| Method | Params | Result |
| --- | --- | --- |
| `initialize` | `{"root": string}` | `{"ok": bool, "version": string}` |
| `index` | `{}` | `{"file_count": int, "symbol_count": int}` |
| `symbols` | `{}` | array of symbol records |
| `definition` | `{"name": string}` | first matching symbol or `null` |
| `shutdown` | `{}` | `{}` and exit |

`index` runs on a worker thread and returns when complete; the reader keeps
answering requests meanwhile. A path/size/mtime signature makes a repeated index
request with no changes return the cached counts without re-reading files.
Reindex failures leave the previous index usable. Notifications (no `id`) are
ignored, malformed requests receive an error object and the server stays alive,
and unknown methods return `-32601`.

`tests/rpc/client.py` is a small framing client used by `make rpc-test`. The
server is v1: one stdio connection, no batch requests, and `shutdown` waits for
an in-flight index to finish.

Builds are strict: warnings are errors, unused imports/variables fail, tabs and
`strict-style` are enforced. Tests fail on leaked memory
(`ODIN_TEST_FAIL_ON_BAD_MEMORY`), so allocations must be paired with the right
allocator.

`make install-hooks` points git at the versioned hook in `.githooks/`, which
runs `make verify` before every commit.

## Layout

```
src/main.odin               CLI entry point, logging and leak tracking
src/helpers.odin            command validation, argument parsing, and usage
src/commands.odin           read_source, count_lines, tokens and symbols commands
src/output.odin             text and JSON rendering for both commands
src/serve.odin              `serve` CLI boundary
src/lexer/                  token model, cursor, and lexer
src/index/                  symbols, extraction, directory walk, and arenas
src/rpc/                    framing, protocol, dispatch, and index worker
testdata/fixtures/          golden-test inputs (formatted, not compiled)
testdata/golden/            expected symbols and token output
tests/differential/         Python compiler-oracle harness (M9)
tests/rpc/                  Python JSON-RPC client and tests (M10)
tools/bench/                release benchmark harness (M11)
BENCHMARKS.md               measured before/after performance results
tools/fmt-check.sh          format drift check (odinfmt has no --check)
GUIDE.md                    milestones M0–M12 and design notes
```

## License

No license has been chosen yet.
