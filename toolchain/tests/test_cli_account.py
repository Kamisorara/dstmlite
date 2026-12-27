from __future__ import annotations

import urllib.parse

from dstmlite import account, cli


def test_cli_account_steam_url(tmp_path, capsys):
    return_to = "https://launcher.example/callback?state=x"
    assert cli.main(["account", "steam-url", return_to]) == 0
    out = capsys.readouterr().out
    assert account.STEAM_OPENID_ENDPOINT in out
    assert "checkid_setup" in out


def test_cli_account_klei_url(capsys):
    assert cli.main(["account", "klei-url"]) == 0
    assert "accounts.klei.com/login/auto" in capsys.readouterr().out


def test_cli_account_state(tmp_path, capsys):
    account.write_account_state(tmp_path, "76561198000000001")
    assert cli.main(["account", "state", "--dir", str(tmp_path)]) == 0
    assert "76561198000000001" in capsys.readouterr().out


def test_cli_account_rejects_missing_value(capsys):
    assert cli.main(["account", "steam-url"]) == 1
    assert "return_to" in capsys.readouterr().err
