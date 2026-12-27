from __future__ import annotations

from dstmlite import cli


def test_cli_engine_show(capsys):
    assert cli.main(["engine", "show"]) == 0
    out = capsys.readouterr().out
    assert '"version": "2.3.1"' in out
    assert '"build": "0"' in out


def test_cli_engine_verify_requires_path(capsys, tmp_path):
    path = tmp_path / "not-engine"
    path.write_bytes(b"bad")
    assert cli.main(["engine", "verify", str(path)]) == 1
    assert "sha256 mismatch" in capsys.readouterr().out
