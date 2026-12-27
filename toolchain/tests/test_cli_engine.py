from __future__ import annotations
import pytest

from dstmlite import cli


def test_cli_engine_show(capsys):
    assert cli.main(["engine", "show"]) == 0
    out = capsys.readouterr().out
    assert '"version": "2.3.3"' in out
    assert '"build": "2"' in out


def test_cli_engine_can_show_legacy_baseline(capsys):
    assert cli.main(["engine", "show", "--baseline", "2.3.1"]) == 0
    out = capsys.readouterr().out
    assert '"version": "2.3.1"' in out
    assert '"build": "0"' in out


def test_cli_engine_verify_requires_path(capsys, tmp_path):
    path = tmp_path / "not-engine"
    path.write_bytes(b"bad")
    assert cli.main(["engine", "verify", str(path)]) == 1
    assert "sha256 mismatch" in capsys.readouterr().out


def test_cli_engine_rejects_unknown_baseline(capsys):
    with pytest.raises(SystemExit) as excinfo:
        cli.main(["engine", "show", "--baseline", "9.9.9"])
    assert excinfo.value.code == 2
    assert "invalid choice" in capsys.readouterr().err
