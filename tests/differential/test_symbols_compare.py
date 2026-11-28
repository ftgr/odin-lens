from __future__ import annotations

from pathlib import Path

from symbols_compare import classify_missing_name, is_alias_symbol, is_private_symbol


def test_private_detection(tmp_path: Path) -> None:
    path = tmp_path / "private.odin"
    path.write_text(
        """\
package p

@(private) hidden := 1
@private PRIME :: 2
visible := 3
""",
        encoding="utf-8",
    )
    assert is_private_symbol({"file": str(path), "line": 3, "column": 11})
    assert is_private_symbol({"file": str(path), "line": 4, "column": 10})
    assert not is_private_symbol({"file": str(path), "line": 5, "column": 1})


def test_file_level_private(tmp_path: Path) -> None:
    path = tmp_path / "whole_file_private.odin"
    path.write_text("#+private\npackage p\n\nhidden :: 1\n", encoding="utf-8")
    assert is_private_symbol({"file": str(path), "line": 4, "column": 1})


def test_alias_detection(tmp_path: Path) -> None:
    path = tmp_path / "aliases.odin"
    path.write_text(
        """\
package p

alias :: other_name
qualified :: runtime.string_cmp
value :: 42
""",
        encoding="utf-8",
    )
    assert is_alias_symbol({"file": str(path), "line": 3, "kind": "Constant"})
    assert is_alias_symbol({"file": str(path), "line": 4, "kind": "Constant"})
    assert not is_alias_symbol({"file": str(path), "line": 5, "kind": "Constant"})
    assert not is_alias_symbol({"file": str(path), "line": 5, "kind": "Variable"})


def test_missing_name_classification(tmp_path: Path) -> None:
    path = tmp_path / "shapes.odin"
    path.write_text(
        """\
package p

top :: 1
first, second :: 2

when ODIN_OS == .Linux {
\tnested :: 3
}
""",
        encoding="utf-8",
    )
    files = [str(path)]
    assert classify_missing_name(files, "nested") == "nested"
    assert classify_missing_name(files, "second") == "multi_name"
    assert classify_missing_name(files, "top") == "missing"
    assert classify_missing_name(files, "nowhere") == "missing"
