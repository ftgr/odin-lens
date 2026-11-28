from __future__ import annotations

from pathlib import Path

import pytest

from docparse import parse_doc
from known_issues import KnownIssues
import odin
import snippets

HERE = Path(__file__).with_name("fixtures")


def test_doc_parser_sections() -> None:
    doc = parse_doc((HERE / "doc_sample.txt").read_text(encoding="utf-8"))
    assert doc is not None
    assert doc.package == "demo"
    assert doc.sections["constants"] == {"Answer"}
    assert doc.sections["variables"] == {"name", "counter"}
    assert doc.sections["procedures"] == {"add"}
    assert doc.sections["types"] == {"Thing", "Flag"}
    assert doc.name_sections()["add"] == {"procedures"}


def test_doc_parser_rejects_empty_text() -> None:
    assert parse_doc("") is None
    assert parse_doc("\tprocedures\n\t\tx :: proc() {...}\n") is None


def test_parse_diagnostics_classifies_syntax_and_type() -> None:
    output = """\
/tmp/a.odin:4:7: Syntax Error: Invalid string literal
\tx := "
\t     ^
/tmp/a.odin:8:11: Error: Cannot convert 'string' to 'int'
\tx: int = "hello"
"""
    diagnostics = odin.parse_diagnostics(output)
    assert len(diagnostics) == 2
    syntax, type_error = diagnostics
    assert syntax.kind == "Syntax Error"
    assert syntax.path == "/tmp/a.odin"
    assert syntax.line == 4
    assert syntax.column == 7
    assert type_error.kind == "Error"
    assert type_error.message.startswith("Cannot convert")


def test_parse_diagnostics_positionless_and_noise() -> None:
    diagnostics = odin.parse_diagnostics(
        "Syntax Error: Empty directory: /tmp/x\n"
        "Command exited with non-zero status 1\n"
        "Warning: something harmless\n"
    )
    assert [d.kind for d in diagnostics] == ["Syntax Error", "Warning"]
    assert diagnostics[0].line is None
    assert diagnostics[0].location() == "<odin>"


def test_known_issues_matching_and_stale(tmp_path: Path) -> None:
    path = tmp_path / "known.toml"
    path.write_text(
        """\
[[lexer]]
path = "*/bad.odin"
reason = "fixture"

[[symbols_missing]]
package = "time"
name = "days_before"
reason = "fixture"

[[symbols_extra]]
package = "time"
name = "private_helper"
reason = "fixture"
""",
        encoding="utf-8",
    )
    issues = KnownIssues.load(path)
    assert issues.suppress_lexer("/tmp/pkg/bad.odin") is not None
    assert issues.suppress_missing("time", "days_before") is not None
    assert issues.suppress_extra("time", "private_helper") is not None
    assert issues.suppress_missing("time", "other") is None
    assert issues.unused() == []


def test_known_issues_stale_entries(tmp_path: Path) -> None:
    path = tmp_path / "known.toml"
    path.write_text(
        """\
[[symbols_missing]]
package = "time"
name = "gone"
reason = "fixture"
""",
        encoding="utf-8",
    )
    issues = KnownIssues.load(path)
    assert issues.suppress_missing("time", "different") is None
    assert [entry.values["name"] for entry in issues.unused()] == ["gone"]


def test_known_issues_require_reason(tmp_path: Path) -> None:
    path = tmp_path / "known.toml"
    path.write_text(
        """\
[[symbols_missing]]
package = "time"
name = "x"
""",
        encoding="utf-8",
    )
    with pytest.raises(ValueError):
        KnownIssues.load(path)


def test_snippet_generation_is_deterministic() -> None:
    first = snippets.generate(seed=7, count=5)
    second = snippets.generate(seed=7, count=5)
    other = snippets.generate(seed=8, count=5)
    assert first == second
    assert first != other
    assert len(first) == 5


def test_snippets_are_complete_programs() -> None:
    for source in snippets.generate(seed=0, count=20):
        assert source.startswith("package snippet\n")
        assert "main :: proc()" in source
        assert source.endswith("\n")
        assert source.count("{") == source.count("}")
