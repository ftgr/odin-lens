# odin-lens

A source indexer and lexer for [Odin](https://odin-lang.org/), written in Odin.
The goal is to answer questions like *"where is this symbol declared?"* from the
command line, without running the compiler or a language server.

This is a personal learning project for Boot.dev's Personal Project 1, built in
public one milestone at a time.

## Status

Milestones 0–11 are complete. The lexer handles identifiers, keywords,
operators, punctuation, numeric literals (including `0h` hex floats), quoted,
raw, and triple-quoted strings, and rune literals. It skips line comments and
nested block comments by default (with optional retention as `Comment` tokens),
tracks 1-based lines and rune columns (tabs count as one column, CRLF as one
line break), and is validated against the whole standard-library corpus.
`symbols` extracts top-level declarations, walks directories recursively with
two arenas (long-lived index and per-file scratch), sorts output
deterministically, and emits the [`GUIDE.md` §6.3](GUIDE.md) JSON envelope with
enum names (`"Procedure"`, not a number). `serve` exposes the same index over
JSON-RPC with a no-op fast path for repeated index requests.

The test suite includes golden token/symbol files, a token-kind coverage check,
the stdlib corpus test, and a Python differential harness that checks the lexer
and symbol names against the Odin compiler. See [`BENCHMARKS.md`](BENCHMARKS.md)
for the measured performance work.

## What it does

`odin-lens` reads `.odin` files from the command line and provides:

- `symbols <file-or-dir> [--json]` — list declarations (packages, imports,
  procedures, structs, unions, enums, bit sets, types, constants, variables)
  with file, line, and column, walking directories recursively. `--json` prints
  the `GUIDE.md` §6.3 envelope.
- `tokens <file>` — dump the lexer's token stream, one token per line.
- `serve` — JSON-RPC over stdin/stdout for editor integration.

Contract: stdout is data only (safe to pipe) and diagnostics/counters go to
stderr. Exit `0` means the command succeeded (for `symbols`, at least one
declaration was found; warnings for individual unreadable entries may still
appear on stderr), `1` means an I/O error, `symbols` found no declarations, or
`serve` failed, and `2` is a usage error. A malformed literal becomes an
`Invalid` token and is reported once on stderr with its `file:line:column`,
while the rest of the file is still tokenized; `tokens` still exits `0` in that
case.

## Requirements

- Linux with GNU make and bash
- [Odin](https://odin-lang.org/docs/install/) `dev-2026-10` or newer on `PATH`
  (tested with `dev-2026-12`); check with `odin version`
- `odinfmt` on `PATH` — only needed for `make fmt` and `make verify`
  (including the pre-commit hook)
- Python 3.11+ and pytest — only needed for the optional Python suites
  (`make differential`, `make rpc-test`); run `make differential-setup` to
  create `.venv` and install pytest
- `/usr/bin/time` — only needed for `make bench`

## Setup and run

```sh
git clone https://github.com/ftgr/odin-lens.git
cd odin-lens

# 1. Check the compiler is available
odin version

# 2. Build the debug binary
make build

# 3. Run the CLI on the repository itself
./out/debug/odin-lens help
./out/debug/odin-lens symbols src
./out/debug/odin-lens symbols src --json | python3 -m json.tool
./out/debug/odin-lens tokens testdata/fixtures/tokens.odin
```

`help` prints the available commands. `symbols src` prints one declaration per
line as `file:line:column<TAB>kind<TAB>name` and logs counters to stderr.
`--json` output on stdout is valid JSON even though the index summary remains
on stderr.

`make run` is a smoke target: it builds the debug binary and runs it with no
arguments, which prints usage. Pass subcommands directly to
`./out/debug/odin-lens`, as above. `make release` produces an optimised binary
at `./out/release/odin-lens`.

Optional developer setup:

```sh
make install-hooks       # run make verify before each commit
make differential-setup  # create .venv and install pytest for the Python suites
```

The pre-commit hook runs `make verify`, so it needs both `odin` and `odinfmt` on
`PATH`. Use `git commit --no-verify` only as a deliberate, temporary bypass.

### If Odin fails inside its own standard library

If `odin check` reports errors in `base/` or `core/` such as `Invalid build tag
platform: uefi`, your shell's `ODIN_ROOT` points at a different Odin checkout
than the `odin` binary on `PATH`. Unset it (or point it at the standard library
matching that compiler) and retry:

```sh
unset ODIN_ROOT
make check
```

## Commands

| Command | Purpose |
| --- | --- |
| `symbols <file-or-dir> [--json]` | List declarations as `file:line:column<TAB>kind<TAB>name` or the `GUIDE.md` §6.3 JSON envelope. `--json` may come before or after the path. |
| `tokens <file>` | Dump the token stream as `line:column<TAB>kind<TAB>quoted-text` |
| `serve` | JSON-RPC server over stdin/stdout (see below) |
| `help`, `-h`, `--help` | Show usage (no arguments also prints usage and exits 0) |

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

Run these from the repository root:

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
make clean               # remove out/ and .cache/
```

`make check` and `make test` need only `odin` and `make`. `make verify` also
runs `fmt-check`, so it needs `odinfmt` on `PATH`. The `differential*` and
`rpc-test` targets expect the `.venv` created by `make differential-setup`.
`make bench` expects `/usr/bin/time`.

The corpus test tokenizes the standard library that belongs to the active
compiler (`$(odin root)/core`). Point it elsewhere with
`make test CORPUS=/path/to/core`.

Builds are strict: warnings are errors, unused imports/variables fail, tabs and
`strict-style` are enforced. Tests fail on leaked memory
(`ODIN_TEST_FAIL_ON_BAD_MEMORY`), so allocations must be paired with the right
allocator.

`make install-hooks` points git at the versioned hook in `.githooks/`, which
runs `make verify` before every commit.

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

Options can be passed when invoking pytest directly, for example:

```sh
.venv/bin/python -m pytest tests/differential -m slow \
  --packages time,strings --snippets 50 --seed 7
```

Per-run options include `--packages time,strings`, `--snippets N`, `--seed N`,
`--jobs N`, `--max-failures N`, `--refresh-cache`, `--no-cache`, and
`--strict-known-issues`.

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

`./out/debug/odin-lens serve` speaks JSON-RPC 2.0 over stdin/stdout using
`Content-Length` framing. stdout contains protocol bytes only; all logs go to
stderr.

| Method | Params | Result |
| --- | --- | --- |
| `initialize` | `{"root": string}` | `{"ok": bool, "version": string}`; `ok` is false if `root` does not exist or is not a file/directory |
| `index` | `{}` | `{"file_count": int, "symbol_count": int}` |
| `symbols` | `{}` | array of symbol records |
| `definition` | `{"name": string}` | first matching symbol or `null` |
| `shutdown` | `{}` | `{}` and exit |

`index` runs on a worker thread and returns when complete; the reader keeps
answering requests meanwhile. A path/size/mtime signature makes a repeated index
request with no changes return the cached counts without re-reading files.
Reindex failures leave the previous index usable. Notifications (no `id`) are
ignored, malformed request bodies receive an error object and the server stays
alive, and unknown methods return `-32601`. On `shutdown`, the server replies
`{}` and the process exits after any in-flight index worker finishes.

`tests/rpc/client.py` is a small framing client used by `make rpc-test`. The
server is v1: one stdio connection, no batch requests.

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
GUIDE.md                    milestones M0–M11 and design notes
```

## License

MIT — see [`LICENSE`](LICENSE).
