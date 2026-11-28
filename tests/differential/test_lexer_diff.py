from __future__ import annotations

import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import pytest

import odin
import snippets
from reporting import format_violations


@pytest.mark.slow
def test_stdlib_lexer_differential(opts, package_reports, summary, known_issues) -> None:
    files: list[Path] = []
    for report in package_reports:
        if not report.check.accepted:
            continue
        compiled = [Path(path) for path in report.check.compiled_files]
        files.extend(compiled or report.files)
    files = sorted(set(files))

    with ThreadPoolExecutor(max_workers=opts.jobs) as pool:
        results = list(pool.map(odin.tokens_clean, files))

    violations: list[tuple[Path, odin.TokenResult]] = [
        (path, result) for path, result in zip(files, results) if not result.clean
    ]

    unexpected: list[str] = []
    for path, result in violations:
        if known_issues.suppress_lexer(str(path)) is not None:
            summary.known_suppressed += 1
            continue
        detail = result.stderr.strip().splitlines()
        reason = detail[0] if detail else f"exit {result.returncode}"
        unexpected.append(f"{path}: {reason}")

    summary.files_lexed += len(files)
    summary.lexer_violations += len(violations)
    summary.unexpected += len(unexpected)

    assert not unexpected, (
        f"{len(unexpected)} compiler-accepted file(s) had lexer errors\n"
        f"{format_violations(unexpected, opts.max_failures)}"
    )


@pytest.mark.slow
def test_snippet_lexer_differential(opts, summary) -> None:
    programs = snippets.generate(opts.seed, opts.snippets)
    with tempfile.TemporaryDirectory(prefix="odin-lens-snippets-") as tmp:
        paths = []
        for index, source in enumerate(programs):
            path = Path(tmp) / f"snippet_{index:04d}.odin"
            path.write_text(source, encoding="utf-8")
            paths.append(path)

        with ThreadPoolExecutor(max_workers=opts.jobs) as pool:
            checks = list(pool.map(odin.check_snippet, paths))

        accepted = [path for path, check in zip(paths, checks) if check.accepted]
        with ThreadPoolExecutor(max_workers=opts.jobs) as pool:
            tokens = list(pool.map(odin.tokens_clean, accepted))

        unexpected: list[str] = []
        for path, result in zip(accepted, tokens):
            if result.clean:
                continue
            detail = result.stderr.strip().splitlines()
            reason = detail[0] if detail else f"exit {result.returncode}"
            unexpected.append(f"{path.name}: {reason}")

    summary.snippets_total += len(programs)
    summary.snippets_accepted += len(accepted)
    summary.snippets_rejected += len(programs) - len(accepted)
    summary.unexpected += len(unexpected)

    assert accepted, "the snippet generator produced no compiler-accepted programs"
    assert not unexpected, (
        f"{len(unexpected)} compiler-accepted snippet(s) had lexer errors\n"
        f"{format_violations(unexpected, opts.max_failures)}"
    )
