"""Odin compiler and odin-source-indexer subprocess helpers for M9.

The compiler is the oracle: only inputs it accepts are evidence about the
lexer. Everything here is cached by content, compiler version, and flags so a
second run is cheap.
"""

from __future__ import annotations

import hashlib
import json
import os
import platform
import re
import subprocess
import tempfile
import threading
from dataclasses import dataclass, field
from functools import lru_cache
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]
CACHE_DIR = REPO_ROOT / ".cache" / "differential"

ODIN_BIN = os.environ.get("ODIN", "odin")
LENS_BIN = Path(
    os.environ.get("ODIN_LENS_BIN", str(REPO_ROOT / "out" / "debug" / "odin-source-indexer"))
)

USE_CACHE = True
REFRESH_CACHE = False

_stats_lock = threading.Lock()
_cache_hits = 0
_cache_misses = 0


def configure(
    *,
    odin_bin: str | None = None,
    lens_bin: str | Path | None = None,
    use_cache: bool | None = None,
    refresh_cache: bool | None = None,
) -> None:
    global ODIN_BIN, LENS_BIN, USE_CACHE, REFRESH_CACHE
    if odin_bin is not None:
        ODIN_BIN = odin_bin
    if lens_bin is not None:
        LENS_BIN = Path(lens_bin)
    if use_cache is not None:
        USE_CACHE = use_cache
    if refresh_cache is not None:
        REFRESH_CACHE = refresh_cache
    compiler_info.cache_clear()
    odin_root.cache_clear()


def reset_stats() -> None:
    global _cache_hits, _cache_misses
    with _stats_lock:
        _cache_hits = 0
        _cache_misses = 0


def stats() -> dict[str, int]:
    with _stats_lock:
        return {"cache_hits": _cache_hits, "cache_misses": _cache_misses}


@dataclass(frozen=True)
class Diagnostic:
    path: str
    line: int | None
    column: int | None
    kind: str
    message: str

    def location(self) -> str:
        if self.line is None:
            return self.path or "<odin>"
        return f"{self.path}:{self.line}:{self.column}"

    def render(self) -> str:
        return f"{self.location()}: {self.kind}: {self.message}"


@dataclass
class CheckResult:
    accepted: bool
    returncode: int
    diagnostics: list[Diagnostic] = field(default_factory=list)
    compiled_files: list[str] = field(default_factory=list)
    output: str = ""
    cache_hit: bool = False
    semantics_parsed: bool = False

    @property
    def syntax_errors(self) -> list[Diagnostic]:
        return [d for d in self.diagnostics if d.kind == "Syntax Error"]

    @property
    def errors(self) -> list[Diagnostic]:
        return [d for d in self.diagnostics if d.kind != "Warning"]


@dataclass
class DocResult:
    ok: bool
    returncode: int
    text: str
    cache_hit: bool = False


@dataclass
class TokenResult:
    clean: bool
    returncode: int
    stderr: str
    cache_hit: bool = False


_DIAG_RE = re.compile(
    r"^(?P<path>.+?):(?P<line>\d+):(?P<col>\d+): "
    r"(?P<kind>Syntax Error|Error|Warning|Note): (?P<message>.*)$"
)
_DIAG_NO_POS_RE = re.compile(
    r"^(?P<kind>Syntax Error|Error|Warning|Note): (?P<message>.*)$"
)


def parse_diagnostics(output: str) -> list[Diagnostic]:
    """Parse -error-pos-style:unix diagnostics, ignoring carets and noise."""
    diagnostics: list[Diagnostic] = []
    for raw in output.splitlines():
        line = raw.rstrip()
        match = _DIAG_RE.match(line)
        if match:
            diagnostics.append(
                Diagnostic(
                    path=match.group("path"),
                    line=int(match.group("line")),
                    column=int(match.group("col")),
                    kind=match.group("kind"),
                    message=match.group("message"),
                )
            )
            continue
        match = _DIAG_NO_POS_RE.match(line)
        if match:
            diagnostics.append(
                Diagnostic(
                    path="",
                    line=None,
                    column=None,
                    kind=match.group("kind"),
                    message=match.group("message"),
                )
            )
    return diagnostics


@lru_cache(maxsize=1)
def compiler_info() -> dict[str, str]:
    proc = subprocess.run(
        [ODIN_BIN, "version"],
        capture_output=True,
        text=True,
        timeout=30,
        check=False,
    )
    version = (proc.stdout or proc.stderr).strip() or "unknown"
    return {
        "version": version,
        "platform": platform.system().lower(),
        "machine": platform.machine().lower(),
    }


@lru_cache(maxsize=1)
def odin_root() -> Path:
    proc = subprocess.run(
        [ODIN_BIN, "root"],
        capture_output=True,
        text=True,
        timeout=30,
        check=False,
    )
    if proc.returncode != 0:
        raise RuntimeError(f"{ODIN_BIN} root failed: {proc.stderr.strip()}")
    return Path(proc.stdout.strip()).resolve()


def find_packages(root: Path) -> list[Path]:
    """Return every directory under root that directly contains .odin files."""
    packages: list[Path] = []
    for dirpath, dirnames, filenames in os.walk(root):
        dirnames[:] = sorted(
            name
            for name in dirnames
            if not name.startswith(".") and not (Path(dirpath) / name).is_symlink()
        )
        if any(name.endswith(".odin") for name in filenames):
            packages.append(Path(dirpath).resolve())
    return sorted(packages)


def package_files(pkg: Path) -> list[Path]:
    return sorted(path.resolve() for path in pkg.glob("*.odin"))


def _content_hash(paths: list[Path]) -> str:
    digest = hashlib.sha256()
    for path in paths:
        try:
            name = path.relative_to(REPO_ROOT)
        except ValueError:
            name = path
        digest.update(str(name).encode("utf-8"))
        digest.update(b"\0")
        digest.update(path.read_bytes())
        digest.update(b"\0")
    return digest.hexdigest()


def _cache_path(kind: str, key: str) -> Path:
    return CACHE_DIR / kind / f"{key}.json"


def _cache_read(kind: str, key: str) -> dict | None:
    global _cache_hits, _cache_misses
    if not USE_CACHE or REFRESH_CACHE:
        with _stats_lock:
            _cache_misses += 1
        return None
    path = _cache_path(kind, key)
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        with _stats_lock:
            _cache_misses += 1
        return None
    with _stats_lock:
        _cache_hits += 1
    return data


def _cache_write(kind: str, key: str, data: dict) -> None:
    if not USE_CACHE:
        return
    path = _cache_path(kind, key)
    path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(
        "w", encoding="utf-8", dir=path.parent, delete=False
    ) as tmp:
        json.dump(data, tmp, ensure_ascii=False, sort_keys=True)
        tmp.write("\n")
        tmp_path = Path(tmp.name)
    os.replace(tmp_path, path)


def _diagnostics_to_json(diagnostics: list[Diagnostic]) -> list[dict]:
    return [
        {
            "path": d.path,
            "line": d.line,
            "column": d.column,
            "kind": d.kind,
            "message": d.message,
        }
        for d in diagnostics
    ]


def _diagnostics_from_json(data: list[dict]) -> list[Diagnostic]:
    return [
        Diagnostic(
            path=item["path"],
            line=item["line"],
            column=item["column"],
            kind=item["kind"],
            message=item["message"],
        )
        for item in data
    ]


def _run(cmd: list[str], timeout: int = 60) -> subprocess.CompletedProcess[str]:
    return subprocess.run(cmd, capture_output=True, text=True, timeout=timeout, check=False)


def check_package(pkg: Path) -> CheckResult:
    """Type-check one package for the active target.

    The semantics export tells us which files were actually compiled, which is
    how platform-specific files are filtered out of symbol comparisons.
    """
    pkg = pkg.resolve()
    files = package_files(pkg)
    key = hashlib.sha256(
        json.dumps(
            {
                "kind": "check-package-v2",
                "pkg": str(pkg),
                "compiler": compiler_info(),
                "hash": _content_hash(files),
                "flags": ["-no-entry-point", "-error-pos-style:unix", "-export-semantics:json"],
            },
            sort_keys=True,
        ).encode("utf-8")
    ).hexdigest()

    cached = _cache_read("check", key)
    if cached is not None:
        return CheckResult(
            accepted=cached["accepted"],
            returncode=cached["returncode"],
            diagnostics=_diagnostics_from_json(cached["diagnostics"]),
            compiled_files=cached["compiled_files"],
            output=cached["output"],
            cache_hit=True,
            semantics_parsed=cached.get("semantics_parsed", False),
        )

    with tempfile.TemporaryDirectory(prefix="odin-lens-check-") as tmp:
        semantics = Path(tmp) / "semantics.json"
        cmd = [
            ODIN_BIN,
            "check",
            str(pkg),
            "-no-entry-point",
            "-error-pos-style:unix",
            "-export-semantics:json",
            f"-export-semantics-file:{semantics}",
        ]
        proc = _run(cmd)
        output = (proc.stdout or "") + (proc.stderr or "")
        diagnostics = parse_diagnostics(output)

        compiled: list[str] = []
        semantics_parsed = False
        try:
            data = json.loads(semantics.read_text(encoding="utf-8"))
            semantics_parsed = True
            compiled = [
                str(Path(path).resolve())
                for path in data.get("files", [])
                if Path(path).resolve().parent == pkg
            ]
        except (OSError, ValueError):
            pass
        if not semantics_parsed:
            compiled = [str(path) for path in files]

    result = CheckResult(
        accepted=proc.returncode == 0,
        returncode=proc.returncode,
        diagnostics=diagnostics,
        compiled_files=sorted(set(compiled)),
        output=output,
        semantics_parsed=semantics_parsed,
    )
    _cache_write(
        "check",
        key,
        {
            "accepted": result.accepted,
            "returncode": result.returncode,
            "diagnostics": _diagnostics_to_json(result.diagnostics),
            "compiled_files": result.compiled_files,
            "output": result.output,
            "semantics_parsed": result.semantics_parsed,
        },
    )
    return result


def check_snippet(path: Path) -> CheckResult:
    path = path.resolve()
    key = hashlib.sha256(
        json.dumps(
            {
                "kind": "check-snippet-v1",
                "compiler": compiler_info(),
                "hash": _content_hash([path]),
                "flags": ["-file", "-error-pos-style:unix"],
            },
            sort_keys=True,
        ).encode("utf-8")
    ).hexdigest()

    cached = _cache_read("check", key)
    if cached is not None:
        return CheckResult(
            accepted=cached["accepted"],
            returncode=cached["returncode"],
            diagnostics=_diagnostics_from_json(cached["diagnostics"]),
            compiled_files=cached["compiled_files"],
            output=cached["output"],
            cache_hit=True,
        )

    proc = _run([ODIN_BIN, "check", str(path), "-file", "-error-pos-style:unix"])
    output = (proc.stdout or "") + (proc.stderr or "")
    result = CheckResult(
        accepted=proc.returncode == 0,
        returncode=proc.returncode,
        diagnostics=parse_diagnostics(output),
        compiled_files=[str(path)],
        output=output,
    )
    _cache_write(
        "check",
        key,
        {
            "accepted": result.accepted,
            "returncode": result.returncode,
            "diagnostics": _diagnostics_to_json(result.diagnostics),
            "compiled_files": result.compiled_files,
            "output": result.output,
        },
    )
    return result


def read_doc(pkg: Path) -> DocResult:
    pkg = pkg.resolve()
    key = hashlib.sha256(
        json.dumps(
            {
                "kind": "doc-v1",
                "pkg": str(pkg),
                "compiler": compiler_info(),
                "hash": _content_hash(package_files(pkg)),
            },
            sort_keys=True,
        ).encode("utf-8")
    ).hexdigest()

    cached = _cache_read("doc", key)
    if cached is not None:
        return DocResult(
            ok=cached["ok"],
            returncode=cached["returncode"],
            text=cached["text"],
            cache_hit=True,
        )

    proc = _run([ODIN_BIN, "doc", str(pkg)])
    text = (proc.stdout or "") + (proc.stderr or "")
    result = DocResult(ok=proc.returncode == 0, returncode=proc.returncode, text=text)
    _cache_write(
        "doc",
        key,
        {
            "ok": result.ok,
            "returncode": result.returncode,
            "text": result.text,
        },
    )
    return result


def _binary_stamp() -> tuple[int, int]:
    try:
        st = LENS_BIN.stat()
    except OSError as exc:
        raise RuntimeError(
            f"odin-source-indexer binary not found at {LENS_BIN}; run make build"
        ) from exc
    return st.st_mtime_ns, st.st_size


def tokens_clean(path: Path) -> TokenResult:
    """Run `tokens` and report whether the lexer stayed clean.

    Lexical errors go to stderr while the exit code stays 0, so both the
    return code and stderr matter.
    """
    path = path.resolve()
    mtime, size = _binary_stamp()
    key = hashlib.sha256(
        json.dumps(
            {
                "kind": "tokens-v1",
                "binary": [str(LENS_BIN), mtime, size],
                "hash": _content_hash([path]),
            },
            sort_keys=True,
        ).encode("utf-8")
    ).hexdigest()

    cached = _cache_read("tokens", key)
    if cached is not None:
        return TokenResult(
            clean=cached["clean"],
            returncode=cached["returncode"],
            stderr=cached["stderr"],
            cache_hit=True,
        )

    proc = subprocess.run(
        [str(LENS_BIN), "tokens", str(path)],
        stdout=subprocess.DEVNULL,
        stderr=subprocess.PIPE,
        text=True,
        timeout=60,
        check=False,
    )
    stderr = proc.stderr or ""
    result = TokenResult(
        clean=proc.returncode == 0 and stderr.strip() == "",
        returncode=proc.returncode,
        stderr=stderr,
    )
    _cache_write(
        "tokens",
        key,
        {
            "clean": result.clean,
            "returncode": result.returncode,
            "stderr": result.stderr,
        },
    )
    return result


def symbols_json(pkg: Path) -> tuple[list[dict] | None, str, int]:
    proc = subprocess.run(
        [str(LENS_BIN), "symbols", str(pkg.resolve()), "--json"],
        capture_output=True,
        text=True,
        timeout=60,
        check=False,
    )
    if proc.returncode != 0:
        return None, (proc.stderr or "").strip(), proc.returncode
    try:
        data = json.loads(proc.stdout)
    except ValueError as exc:
        return None, f"invalid JSON: {exc}", proc.returncode
    return data.get("symbols", []), (proc.stderr or "").strip(), proc.returncode
