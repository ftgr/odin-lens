from __future__ import annotations

from concurrent.futures import ThreadPoolExecutor

import pytest

import odin
from docparse import parse_doc
from reporting import format_violations
from symbols_compare import compare_package


@pytest.mark.slow
def test_symbols_differential(opts, package_reports, known_issues, summary) -> None:
    accepted = [
        report
        for report in package_reports
        if report.check.accepted and report.check.compiled_files
    ]
    not_applicable = [
        report
        for report in package_reports
        if report.check.accepted and not report.check.compiled_files
    ]
    if not_applicable:
        summary.notes.append(
            "symbol packages skipped (no compiled files for this target): "
            + ", ".join(report.rel for report in not_applicable)
        )

    def collect(report):
        doc_result = odin.read_doc(report.path)
        doc = parse_doc(doc_result.text) if doc_result.ok else None
        symbols, error, returncode = odin.symbols_json(report.path)
        return report, doc_result, doc, symbols, error, returncode

    with ThreadPoolExecutor(max_workers=opts.jobs) as pool:
        collected = list(pool.map(collect, accepted))

    violations: list[str] = []
    compared = 0
    for report, doc_result, doc, symbols, error, returncode in collected:
        if not doc_result.ok:
            violations.append(
                f"{report.rel}: odin doc failed (exit {doc_result.returncode}): "
                f"{doc_result.text.strip().splitlines()[0] if doc_result.text.strip() else ''}"
            )
            continue
        if doc is None:
            violations.append(f"{report.rel}: could not parse odin doc output")
            continue
        if symbols is None:
            violations.append(
                f"{report.rel}: symbols --json failed (exit {returncode}): {error}"
            )
            continue

        compared += 1
        comparison = compare_package(
            report.rel,
            doc,
            symbols,
            report.check.compiled_files,
            known_issues,
        )
        violations.extend(comparison.violations())
        summary.symbols_missing += len(comparison.missing)
        summary.symbols_extra += len(comparison.extra)
        summary.nested_missing += len(comparison.nested_missing)
        summary.multi_name_missing += len(comparison.multi_name_missing)
        summary.private_extras += len(comparison.private_extra)
        summary.alias_extras += len(comparison.alias_extra)
        summary.kind_mismatches += len(comparison.kind_mismatches)
        summary.known_suppressed += comparison.known_suppressed

    if opts.strict_known_issues:
        for entry in known_issues.unused():
            violations.append(
                f"stale known issue ({entry.category} {entry.values}): {entry.reason}"
            )

    summary.symbol_packages += compared
    summary.unexpected += len(violations)

    assert compared > 0, "no packages were compared against odin doc"
    assert not violations, (
        f"{len(violations)} symbol/doc difference(s)\n"
        f"{format_violations(violations, opts.max_failures)}"
    )
