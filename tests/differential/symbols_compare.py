"""Compare `odin doc` declaration names with odin-source-indexer symbols."""

from __future__ import annotations

import re
from dataclasses import dataclass, field
from functools import lru_cache
from pathlib import Path

from docparse import Doc
from known_issues import KnownIssues

TYPE_KINDS = {"Struct", "Union", "Enum", "Bit_Set", "Type"}
SECTION_KINDS = {
    "constants": {"Constant"},
    "variables": {"Variable"},
    "procedures": {"Procedure"},
    "types": TYPE_KINDS,
}
_ALIAS_RE = re.compile(r"^[^\W\d]\w*(?:\.[^\W\d]\w*)*$")
_DECL_HEAD_RE = re.compile(r"^(\s*)([^\W\d]\w*(?:\s*,\s*[^\W\d]\w*)*)\s*(?::=|::|:)")
_IDENT_RE = re.compile(r"[^\W\d]\w*")


@dataclass
class Comparison:
    missing: list[str] = field(default_factory=list)
    extra: list[str] = field(default_factory=list)
    private_extra: list[str] = field(default_factory=list)
    alias_extra: list[str] = field(default_factory=list)
    nested_missing: list[str] = field(default_factory=list)
    multi_name_missing: list[str] = field(default_factory=list)
    kind_mismatches: list[str] = field(default_factory=list)
    known_suppressed: int = 0

    def violations(self) -> list[str]:
        # M9 asserts declaration names, matching GUIDE M9. Kind differences are
        # reported separately because M5 classifies declarations heuristically.
        return self.missing + self.extra


@lru_cache(maxsize=512)
def _source_lines(path: str) -> tuple[str, ...]:
    return tuple(Path(path).read_text(encoding="utf-8", errors="replace").splitlines())


@lru_cache(maxsize=512)
def _file_is_private(path: str) -> bool:
    for line in _source_lines(path):
        stripped = line.strip()
        if stripped.startswith("package "):
            return False
        if stripped.startswith("#+private"):
            return True
    return False


def is_private_symbol(symbol: dict) -> bool:
    path = symbol.get("file", "")
    if not path:
        return False
    if _file_is_private(path):
        return True

    lines = _source_lines(path)
    line = int(symbol.get("line", 0))
    if line <= 0 or line > len(lines):
        return False

    # `@(private)` or `@private` can share the declaration line.
    column = int(symbol.get("column", 0))
    prefix = lines[line - 1][: max(column - 1, 0)] if column > 0 else ""
    if "@" in prefix and "private" in prefix:
        return True

    # Attributes directly above the declaration, ignoring comments. A line that
    # contains an attribute *and* a declaration must stop the scan so the next
    # declaration is not marked private by the previous one.
    start = max(0, line - 2 - 20)
    block: list[str] = []
    for index in range(line - 2, start - 1, -1):
        stripped = lines[index].strip()
        if not stripped:
            break
        if stripped.startswith("@"):
            if (
                "::" in stripped
                or ":=" in stripped
                or re.search(r"[^\W\d]\w+\s*:\s*[^\s)]", stripped)
            ):
                break
            block.append(stripped)
            continue
        if stripped.startswith(("//", "*", ")")):
            block.append(stripped)
            continue
        break
    return any(item.startswith("@") and "private" in item for item in block)


def is_alias_symbol(symbol: dict) -> bool:
    """True for `name :: other_name` style aliases.

    `odin doc` does not list procedure aliases, and the M5 heuristic records
    them as Constants. Keep them out of the violation list but count them.
    """
    if symbol.get("kind") != "Constant":
        return False
    path = symbol.get("file", "")
    line = int(symbol.get("line", 0))
    if not path or line <= 0:
        return False
    lines = _source_lines(path)
    if line > len(lines):
        return False
    text = lines[line - 1]
    marker = text.find("::")
    if marker < 0:
        return False
    rhs = text[marker + 2 :].strip()
    rhs = rhs.split("//", 1)[0].strip()
    return bool(_ALIAS_RE.match(rhs))


@lru_cache(maxsize=256)
def _declaration_classes(files: tuple[str, ...]) -> tuple[frozenset[str], frozenset[str]]:
    """Names declared at non-zero indentation and names in comma lists."""
    nested: set[str] = set()
    multi: set[str] = set()
    for path in files:
        for line in _source_lines(path):
            match = _DECL_HEAD_RE.match(line)
            if not match:
                continue
            names = _IDENT_RE.findall(match.group(2))
            if len(names) > 1:
                multi.update(names)
            if match.group(1):
                nested.update(names)
    return frozenset(nested), frozenset(multi)


def classify_missing_name(files: list[str], name: str) -> str:
    nested, multi = _declaration_classes(tuple(sorted(files)))
    if name in nested:
        return "nested"
    if name in multi:
        return "multi_name"
    return "missing"


def compare_package(
    package: str,
    doc: Doc,
    symbols: list[dict],
    compiled_files: list[str],
    known: KnownIssues,
) -> Comparison:
    result = Comparison()
    compiled = {str(Path(path).resolve()) for path in compiled_files}
    if compiled:
        symbols = [symbol for symbol in symbols if str(Path(symbol["file"]).resolve()) in compiled]

    doc_names = doc.names()
    if doc.package:
        doc_names.add(doc.package)

    by_name: dict[str, list[dict]] = {}
    for symbol in symbols:
        if symbol.get("kind") == "Import":
            continue
        by_name.setdefault(symbol["name"], []).append(symbol)
    our_names = set(by_name)

    for name in sorted(doc_names - our_names):
        shape = classify_missing_name(sorted(compiled), name)
        if shape == "nested":
            result.nested_missing.append(name)
        elif shape == "multi_name":
            result.multi_name_missing.append(name)
        elif known.suppress_missing(package, name) is not None:
            result.known_suppressed += 1
        else:
            result.missing.append(f"{package}: '{name}' is in odin doc but missing from symbols")

    for name in sorted(our_names - doc_names):
        entries = by_name[name]
        if any(is_private_symbol(entry) for entry in entries):
            result.private_extra.append(name)
        elif any(is_alias_symbol(entry) for entry in entries):
            result.alias_extra.append(name)
        elif known.suppress_extra(package, name) is not None:
            result.known_suppressed += 1
        else:
            result.extra.append(f"{package}: '{name}' is in symbols but not odin doc")

    doc_sections = doc.name_sections()
    for name in sorted(doc_names & our_names):
        sections = doc_sections.get(name)
        if not sections:
            continue  # package name
        allowed: set[str] = set()
        for section in sections:
            allowed.update(SECTION_KINDS.get(section, set()))
        kinds = {entry["kind"] for entry in by_name[name]}
        if allowed and not (kinds & allowed):
            result.kind_mismatches.append(
                f"{package}: '{name}' is {sorted(kinds)} in symbols "
                f"but {sorted(sections)} in odin doc"
            )

    return result
