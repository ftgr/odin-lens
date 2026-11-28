"""Parser for `odin doc <package>` text output.

The shape used by M9:

    package fmt
    <package doc>

    \tconstants
    \t\tNAME :: value
    \tvariables
    \t\tname := value
    \tprocedures
    \t\tname :: proc(...) {...} /* pkg:file.odin!offset */
    \ttypes
    \t\tName :: struct {...}

Only names and sections matter here; signatures and doc comments are ignored.
"""

from __future__ import annotations

import re
from dataclasses import dataclass, field

SECTION_SECTIONS = ("constants", "variables", "types", "procedures")

_SECTION_RE = re.compile(r"^\t(constants|variables|types|procedures)$")
_ENTRY_RE = re.compile(r"^\t\t([^\W\d]\w*)\s*(::=|::|:)")
_PACKAGE_RE = re.compile(r"^package\s+([^\W\d]\w*)\s*$")
_OTHER_SECTION_RE = re.compile(r"^\t\w+:\s*$")


@dataclass
class Doc:
    package: str = ""
    sections: dict[str, set[str]] = field(default_factory=dict)

    def names(self) -> set[str]:
        result: set[str] = set()
        for values in self.sections.values():
            result.update(values)
        return result

    def name_sections(self) -> dict[str, set[str]]:
        result: dict[str, set[str]] = {}
        for section, names in self.sections.items():
            for name in names:
                result.setdefault(name, set()).add(section)
        return result


def parse_doc(text: str) -> Doc | None:
    doc = Doc()
    current: str | None = None

    for line in text.splitlines():
        package = _PACKAGE_RE.match(line)
        if package:
            doc.package = package.group(1)
            continue

        section = _SECTION_RE.match(line)
        if section:
            current = section.group(1)
            doc.sections.setdefault(current, set())
            continue

        if _OTHER_SECTION_RE.match(line):
            current = None
            continue

        if current is None:
            continue
        entry = _ENTRY_RE.match(line)
        if entry:
            doc.sections[current].add(entry.group(1))
            continue

        # A non-entry at the start of a line at entry indentation means the
        # section's prose or another block started; nothing to do. Description
        # lines are indented further and never match.

    if not doc.package:
        return None
    return doc
