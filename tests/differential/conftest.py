from __future__ import annotations

import os
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass, field
from pathlib import Path

import pytest

import odin
from known_issues import KnownIssues

REPO_ROOT = Path(__file__).resolve().parents[2]


def pytest_addoption(parser: pytest.Parser) -> None:
    parser.addoption("--odin", default=None, help="Odin compiler binary (default: $ODIN or odin)")
    parser.addoption(
        "--odin-lens-bin",
        default=None,
        help="odin-source-indexer binary (default: $ODIN_LENS_BIN or out/debug)",
    )
    parser.addoption("--corpus", default=None, help="corpus root (default: $(odin root)/core)")
    parser.addoption("--jobs", type=int, default=0, help="parallel subprocesses (0 = auto)")
    parser.addoption(
        "--max-failures",
        type=int,
        default=20,
        help="maximum violations to show in a failure message",
    )
    parser.addoption("--snippets", type=int, default=200, help="generated snippet count")
    parser.addoption("--seed", type=int, default=0, help="snippet generator seed")
    parser.addoption("--refresh-cache", action="store_true", help="ignore cached results")
    parser.addoption("--no-cache", action="store_true", help="disable caching for this run")
    parser.addoption(
        "--strict-known-issues",
        action="store_true",
        help="fail when a known-issues entry no longer matches",
    )
    parser.addoption(
        "--packages",
        default="",
        help="comma-separated package paths relative to the corpus root",
    )


@dataclass
class Options:
    config: pytest.Config
    odin_bin: str
    lens_bin: Path
    corpus: Path
    jobs: int
    max_failures: int
    snippets: int
    seed: int
    strict_known_issues: bool
    package_filter: list[str]


@dataclass
class PackageReport:
    path: Path
    rel: str
    files: list[Path]
    check: odin.CheckResult


@dataclass
class Summary:
    packages_total: int = 0
    packages_accepted: int = 0
    packages_skipped: int = 0
    files_lexed: int = 0
    lexer_violations: int = 0
    snippets_total: int = 0
    snippets_accepted: int = 0
    snippets_rejected: int = 0
    symbol_packages: int = 0
    symbols_missing: int = 0
    symbols_extra: int = 0
    private_extras: int = 0
    alias_extras: int = 0
    nested_missing: int = 0
    multi_name_missing: int = 0
    kind_mismatches: int = 0
    known_suppressed: int = 0
    unexpected: int = 0
    notes: list[str] = field(default_factory=list)


def pytest_configure(config: pytest.Config) -> None:
    config._m9_summary = Summary()
    odin.reset_stats()


def pytest_terminal_summary(terminalreporter, exitstatus, config: pytest.Config) -> None:
    summary: Summary | None = getattr(config, "_m9_summary", None)
    if summary is None or summary.packages_total == 0:
        return

    writer = terminalreporter
    writer.write_sep("=", "M9 differential summary")
    writer.write_line(
        f"packages: {summary.packages_total} "
        f"({summary.packages_accepted} accepted, {summary.packages_skipped} skipped)"
    )
    writer.write_line(f"files lexed: {summary.files_lexed}")
    writer.write_line(
        f"snippets: {summary.snippets_total} "
        f"({summary.snippets_accepted} accepted, {summary.snippets_rejected} rejected)"
    )
    if summary.symbol_packages:
        writer.write_line(
            f"symbol packages compared: {summary.symbol_packages}; "
            f"missing {summary.symbols_missing}, extra {summary.symbols_extra}, "
            f"nested {summary.nested_missing}, multi-name {summary.multi_name_missing}, "
            f"private extras {summary.private_extras}, "
            f"alias extras {summary.alias_extras}, "
            f"kind mismatches {summary.kind_mismatches}"
        )
    writer.write_line(f"known issues suppressed: {summary.known_suppressed}")
    writer.write_line(f"unexpected violations: {summary.unexpected}")
    if summary.kind_mismatches:
        writer.write_line(
            "note: kind differences are heuristic; M9 pass/fail compares names"
        )
    cache = odin.stats()
    writer.write_line(
        f"cache: {cache['cache_hits']} hits, {cache['cache_misses']} misses"
    )
    for note in summary.notes:
        writer.write_line(note)


@pytest.fixture(scope="session")
def opts(request: pytest.FixtureRequest) -> Options:
    config = request.config
    odin_bin = config.getoption("odin") or os.environ.get("ODIN", "odin")
    lens_bin = (
        config.getoption("odin_lens_bin")
        or os.environ.get("ODIN_LENS_BIN")
        or str(REPO_ROOT / "out" / "debug" / "odin-source-indexer")
    )
    use_cache = not config.getoption("no_cache")
    refresh = bool(config.getoption("refresh_cache"))
    odin.configure(
        odin_bin=odin_bin,
        lens_bin=lens_bin,
        use_cache=use_cache,
        refresh_cache=refresh,
    )

    corpus = Path(config.getoption("corpus") or (odin.odin_root() / "core")).resolve()
    jobs = config.getoption("jobs") or min(8, os.cpu_count() or 4)
    package_filter = [
        item.strip() for item in (config.getoption("packages") or "").split(",") if item.strip()
    ]
    return Options(
        config=config,
        odin_bin=odin_bin,
        lens_bin=Path(lens_bin),
        corpus=corpus,
        jobs=jobs,
        max_failures=config.getoption("max_failures"),
        snippets=config.getoption("snippets"),
        seed=config.getoption("seed"),
        strict_known_issues=bool(config.getoption("strict_known_issues")),
        package_filter=package_filter,
    )


@pytest.fixture(scope="session")
def summary(opts: Options) -> Summary:
    return opts.config._m9_summary


@pytest.fixture(scope="session")
def known_issues() -> KnownIssues:
    return KnownIssues.load(Path(__file__).with_name("known_issues.toml"))


@pytest.fixture(scope="session")
def package_reports(opts: Options, summary: Summary) -> list[PackageReport]:
    if not opts.corpus.is_dir():
        pytest.fail(f"corpus is not a directory: {opts.corpus}")

    packages = odin.find_packages(opts.corpus)
    if opts.package_filter:
        wanted = set(opts.package_filter)
        packages = [
            pkg
            for pkg in packages
            if str(pkg.relative_to(opts.corpus)) in wanted
            or pkg.name in wanted
        ]
    if not packages:
        pytest.fail(f"no packages found under {opts.corpus}")

    with ThreadPoolExecutor(max_workers=opts.jobs) as pool:
        checks = list(pool.map(odin.check_package, packages))

    reports: list[PackageReport] = []
    for pkg, check in zip(packages, checks):
        rel = str(pkg.relative_to(opts.corpus))
        reports.append(
            PackageReport(
                path=pkg,
                rel=rel,
                files=odin.package_files(pkg),
                check=check,
            )
        )

    summary.packages_total += len(reports)
    summary.packages_accepted += sum(1 for report in reports if report.check.accepted)
    summary.packages_skipped += sum(1 for report in reports if not report.check.accepted)
    return reports
