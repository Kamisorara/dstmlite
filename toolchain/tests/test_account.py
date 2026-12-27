from __future__ import annotations

import urllib.parse

from dstmlite import account


def return_url(state: str = "nonce-1") -> str:
    return f"https://launcher.example/callback?state={state}"


def callback_url(return_to: str = return_url()) -> str:
    params = {
        "openid.ns": "http://specs.openid.net/auth/2.0",
        "openid.mode": "id_res",
        "openid.claimed_id": account.STEAM_CLAIMED_ID_PREFIX + "76561198000000001",
        "openid.identity": account.STEAM_CLAIMED_ID_PREFIX + "76561198000000001",
        "openid.return_to": return_to,
        "openid.assoc_handle": "handle",
        "openid.signed": "claimed_id,identity,return_to,assoc_handle",
        "openid.sig": "signature",
    }
    return "https://launcher.example/callback?" + urllib.parse.urlencode(params)


def test_build_steam_login_url_has_official_fields():
    url = account.build_steam_login_url(return_url())
    assert url.startswith(account.STEAM_OPENID_ENDPOINT)
    assert "openid.mode=checkid_setup" in url
    assert "openid.return_to=" in url
    assert "openid.realm=https%3A%2F%2Flauncher.example%2F" in url
    assert "openid.identity=" in url
    assert "identifier_select" in url


def test_parse_steam_callback_and_return_to_state():
    steam_id = account.parse_steam_callback(
        callback_url(),
        expected_return_to=return_url("nonce-1"),
    )
    assert steam_id == "76561198000000001"


def test_custom_scheme_login_and_callback_are_supported():
    return_to = "dstmlite://steam/callback?state=nonce-1"
    login_url = account.build_steam_login_url(return_to)

    assert "openid.return_to=dstmlite%3A%2F%2Fsteam%2Fcallback" in login_url
    steam_id = account.parse_steam_callback(
        callback_url(return_to),
        expected_return_to=return_to,
    )
    assert steam_id == "76561198000000001"


def test_parse_steam_callback_rejects_state_mismatch():
    try:
        account.parse_steam_callback(
            callback_url(),
            expected_return_to=return_url("other"),
        )
    except account.SteamAuthError as exc:
        assert "state mismatch" in str(exc)
    else:
        raise AssertionError("expected SteamAuthError")


def test_verify_steam_callback_posts_check_authentication():
    class FakeResponse:
        def read(self):
            return b"is_valid:true\n"

        def __enter__(self):
            return self

        def __exit__(self, exc_type, exc_value, traceback):
            return False

    sent = {}

    def fake_urlopen(request, timeout):
        sent["url"] = request.full_url
        sent["body"] = request.data.decode()
        return FakeResponse()

    original = account.urllib.request.urlopen
    account.urllib.request.urlopen = fake_urlopen
    try:
        steam_id = account.verify_steam_callback(
            callback_url(),
            expected_return_to=return_url(),
        )
    finally:
        account.urllib.request.urlopen = original

    assert steam_id == "76561198000000001"
    assert sent["url"] == account.STEAM_OPENID_ENDPOINT
    assert "openid.mode=check_authentication" in sent["body"]


def test_normalize_steam_inventory_maps_descriptions():
    data = {
        "total_inventory_count": 1,
        "assets": [
            {
                "appid": 322330,
                "contextid": "2",
                "assetid": "123",
                "classid": "c1",
                "instanceid": "i1",
                "amount": "1",
            }
        ],
        "descriptions": [
            {
                "appid": 322330,
                "classid": "c1",
                "instanceid": "i1",
                "name": "Wilson Skin",
                "market_hash_name": "Wilson Skin (Market)",
                "icon_url": "-icon-path",
                "type": "Character",
                "tags": [
                    {"category": "Type", "localized_tag_name": "Skin"},
                    {"category": "Quality", "localized_tag_name": "Common"},
                ],
            }
        ],
    }

    snapshot = account.normalize_steam_inventory("76561198000000001", data)
    assert snapshot.total_inventory_count == 1
    assert snapshot.items[0].asset_id == "123"
    assert snapshot.items[0].name == "Wilson Skin"
    assert snapshot.items[0].icon_url.endswith("/economy/image/-icon-path")
    assert snapshot.items[0].tags == {"Type": "Skin", "Quality": "Common"}


def test_account_state_round_trip(tmp_path):
    path = account.write_account_state(tmp_path, "76561198000000001")
    assert path.is_file()
    state = account.read_account_state(tmp_path)
    assert state is not None
    assert state.provider == "steam"
    assert state.steam_id64 == "76561198000000001"
    assert state.klei_login_url == account.KLEI_LOGIN_URL
