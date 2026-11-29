from __future__ import annotations

from pathlib import Path

import pytest

from client import Client

REPO_ROOT = Path(__file__).resolve().parents[2]
BINARY = REPO_ROOT / "out" / "debug" / "odin-source-indexer"


@pytest.fixture
def server(tmp_path: Path):
    if not BINARY.exists():
        pytest.fail(f"missing binary {BINARY}; run make build")
    package = tmp_path / "package"
    package.mkdir()
    (package / "a.odin").write_text(
        """\
package demo

Thing :: struct {}

add :: proc(a, b: int) -> int { return a + b }
""",
        encoding="utf-8",
    )
    client = Client(BINARY)
    try:
        yield client, package
    finally:
        client.close()
        stderr = client.stderr_text()
        assert "leaked" not in stderr.lower(), stderr


def test_round_trip(server) -> None:
    client, package = server
    initialized = client.request("initialize", {"root": str(package)})
    assert initialized["result"] == {"ok": True, "version": "0.1.0"}

    indexed = client.request("index", {})
    assert indexed["result"] == {"file_count": 1, "symbol_count": 3}

    symbols = client.request("symbols", {})
    names = {symbol["name"] for symbol in symbols["result"]}
    assert names == {"demo", "Thing", "add"}

    definition = client.request("definition", {"name": "Thing"})
    assert definition["result"]["kind"] == "Struct"

    missing = client.request("definition", {"name": "missing"})
    assert missing["result"] is None

    assert client.shutdown() == 0


def test_malformed_request_keeps_server_alive(server) -> None:
    client, package = server
    client.send_raw(b"{")
    malformed = client.read_message()
    assert malformed is not None
    assert malformed["error"]["code"] == -32700
    assert malformed["id"] is None

    initialized = client.request("initialize", {"root": str(package)})
    assert initialized["result"]["ok"] is True
    assert client.shutdown() == 0


def test_notification_has_no_response(server) -> None:
    client, package = server
    client.notify("initialize", {"root": str(package)})
    assert client.read_message(timeout=0.2) is None

    # The server is still alive and willing to answer a real request.
    response = client.request("initialize", {"root": str(package)})
    assert response["result"]["ok"] is True
    assert client.shutdown() == 0


def test_unknown_method(server) -> None:
    client, _ = server
    response = client.request("does_not_exist", {})
    assert response["error"]["code"] == -32601
    assert client.shutdown() == 0


def test_symbols_before_index(server) -> None:
    client, package = server
    client.request("initialize", {"root": str(package)})
    response = client.request("symbols", {})
    assert response["error"]["code"] == -32001
    assert client.shutdown() == 0


def test_eof_exits_cleanly(server) -> None:
    client, _ = server
    assert client.wait(timeout=5.0) == 0


def test_invalid_json_params(server) -> None:
    client, package = server
    client.request("initialize", {"root": str(package)})
    response = client.request("definition", {"name": 42})
    assert response["error"]["code"] == -32602
    assert client.shutdown() == 0


def test_incremental_reindex(server) -> None:
    client, package = server
    client.request("initialize", {"root": str(package)})
    first = client.request("index", {})["result"]
    second = client.request("index", {})["result"]
    assert second == first

    source = package / "a.odin"
    source.write_text(
        source.read_text(encoding="utf-8") + "\nextra :: 1\n",
        encoding="utf-8",
    )
    third = client.request("index", {})["result"]
    assert third["file_count"] == 1
    assert third["symbol_count"] == first["symbol_count"] + 1
    assert client.shutdown() == 0
