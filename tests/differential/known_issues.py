"""Known, explained differences between the compiler and odin-source-indexer."""

from __future__ import annotations

import fnmatch
import tomllib
from dataclasses import dataclass, field
from pathlib import Path


@dataclass
class Entry:
    category: str
    values: dict[str, str]
    reason: str
    used: bool = False


@dataclass
class KnownIssues:
    entries: list[Entry] = field(default_factory=list)

    @classmethod
    def load(cls, path: Path) -> "KnownIssues":
        if not path.exists():
            return cls()
        with path.open("rb") as handle:
            data = tomllib.load(handle)
        issues = cls()
        for category in ("lexer", "symbols_missing", "symbols_extra"):
            for item in data.get(category, []):
                reason = str(item.get("reason", "")).strip()
                if not reason:
                    raise ValueError(f"{path}: {category} entry needs a reason: {item}")
                values = {key: str(value) for key, value in item.items() if key != "reason"}
                issues.entries.append(Entry(category=category, values=values, reason=reason))
        return issues

    def _match(self, category: str, **values: str) -> Entry | None:
        for entry in self.entries:
            if entry.category != category or entry.used:
                continue
            if all(
                fnmatch.fnmatchcase(values[key], pattern)
                for key, pattern in entry.values.items()
                if key in values
            ) and set(entry.values).issubset(values):
                entry.used = True
                return entry
        return None

    def suppress_lexer(self, path: str) -> Entry | None:
        candidates = [path]
        try:
            candidates.append(str(Path(path).resolve().relative_to(Path.cwd())))
        except ValueError:
            pass
        for candidate in candidates:
            entry = self._match("lexer", path=candidate)
            if entry is not None:
                return entry
        return None

    def suppress_missing(self, package: str, name: str) -> Entry | None:
        return self._match("symbols_missing", package=package, name=name)

    def suppress_extra(self, package: str, name: str) -> Entry | None:
        return self._match("symbols_extra", package=package, name=name)

    def unused(self) -> list[Entry]:
        return [entry for entry in self.entries if not entry.used]
