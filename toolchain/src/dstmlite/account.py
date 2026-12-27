"""Steam identity and public inventory adapters.

Steam sign-in uses OpenID 2.0 and never sees a password. Klei rewards are
handled by the game engine; this module only records the official web entry
point and the verified SteamID, never an account credential.
"""

from __future__ import annotations

import json
import os
import re
import urllib.error
import urllib.parse
import urllib.request
from dataclasses import asdict, dataclass
from datetime import datetime, timezone
from pathlib import Path

STEAM_OPENID_ENDPOINT = "https://steamcommunity.com/openid/login"
STEAM_CLAIMED_ID_PREFIX = "https://steamcommunity.com/openid/id/"
STEAM_API_HOST = "https://api.steampowered.com"
STEAM_INVENTORY_HOST = "https://steamcommunity.com"
DST_APP_ID = 322330
KLEI_LOGIN_URL = (
    "https://accounts.klei.com/login/auto"
    "?Game=DontStarveTogether"
    "&goto=https%3A%2F%2Faccounts.klei.com%2Faccount%2Frewards"
)
KLEI_REWARDS_URL = "https://accounts.klei.com/account/rewards"
ACCOUNT_JSON = "account.json"

_STEAM_ID_RE = re.compile(r"^[0-9]{17}$")
_OPENID_REALM = "http://specs.openid.net/auth/2.0"
_IDENTIFIER_SELECT = "http://specs.openid.net/auth/2.0/identifier_select"


class AccountError(Exception):
    """Base error for account adapters."""


class SteamAuthError(AccountError):
    """The OpenID callback is missing, malformed, or unverified."""


class SteamAPIError(AccountError):
    """Steam Web API or community inventory returned an error."""


@dataclass
class SteamProfile:
    steam_id64: str
    display_name: str
    profile_url: str
    avatar: str


@dataclass
class SkinItem:
    asset_id: str
    name: str
    market_hash_name: str
    icon_url: str
    type: str
    quantity: int
    tags: dict[str, str]


@dataclass
class InventorySnapshot:
    steam_id64: str
    app_id: int
    context_id: str
    total_inventory_count: int
    items: list[SkinItem]


@dataclass
class AccountState:
    provider: str = "steam"
    steam_id64: str = ""
    klei_login_url: str = KLEI_LOGIN_URL
    klei_rewards_url: str = KLEI_REWARDS_URL
    updated_at: str = ""


def _openid_url(value: str, *, name: str) -> urllib.parse.ParseResult:
    parsed = urllib.parse.urlsplit(value)
    scheme = parsed.scheme.lower()
    host = (parsed.hostname or "").lower()
    local_http = scheme == "http" and host in ("127.0.0.1", "localhost", "::1")
    if not parsed.netloc or not (scheme == "https" or scheme == "dstmlite" or local_http):
        raise AccountError(f"{name} must be https, dstmlite://, or loopback http")
    if parsed.username or parsed.password:
        raise AccountError(f"{name} must not contain credentials")
    return parsed


def _openid_param(params: dict[str, str], name: str) -> str:
    value = params.get(f"openid.{name}")
    if not value:
        raise SteamAuthError(f"missing openid.{name}")
    return value


def build_steam_login_url(return_to: str, *, realm: str | None = None) -> str:
    """Build the official Steam OpenID sign-in URL."""

    ret = _openid_url(return_to, name="return_to")
    if not ret.query:
        raise AccountError("return_to should include a nonce or state")

    origin = urllib.parse.ParseResult(
        scheme=ret.scheme,
        netloc=ret.netloc,
        path="/",
        params="",
        query="",
        fragment="",
    )
    realm_url = _openid_url(realm, name="realm") if realm else origin

    query = urllib.parse.urlencode(
        {
            "openid.ns": _OPENID_REALM,
            "openid.mode": "checkid_setup",
            "openid.return_to": return_to,
            "openid.realm": urllib.parse.urlunsplit(
                (
                    realm_url.scheme,
                    realm_url.netloc,
                    realm_url.path,
                    "",
                    "",
                )
            ),
            "openid.identity": _IDENTIFIER_SELECT,
            "openid.claimed_id": _IDENTIFIER_SELECT,
        }
    )
    return f"{STEAM_OPENID_ENDPOINT}?{query}"


def parse_steam_callback(callback: str, *, expected_return_to: str | None = None) -> str:
    """Extract a SteamID64 from an OpenID callback without network verification."""

    parsed = urllib.parse.urlsplit(callback)
    params = {
        urllib.parse.unquote_plus(k): v
        for k, values in urllib.parse.parse_qs(parsed.query, keep_blank_values=True).items()
        for v in values
    }
    if params.get("openid.mode") != "id_res":
        raise SteamAuthError("openid.mode is not id_res")
    if params.get("openid.ns") != _OPENID_REALM:
        raise SteamAuthError("openid.ns is invalid")

    claimed = _openid_param(params, "claimed_id")
    identity = _openid_param(params, "identity")
    if claimed != identity or not claimed.startswith(STEAM_CLAIMED_ID_PREFIX):
        raise SteamAuthError("claimed_id and identity do not match")

    steam_id = claimed.rsplit("/", 1)[-1]
    if not _STEAM_ID_RE.fullmatch(steam_id):
        raise SteamAuthError("claimed_id does not contain a valid SteamID64")

    actual_return = _openid_param(params, "return_to")
    if expected_return_to is not None:
        want = _openid_url(expected_return_to, name="expected_return_to")
        got = _openid_url(actual_return, name="openid.return_to")
        if (
            want.scheme.lower() != got.scheme.lower()
            or want.netloc.lower() != got.netloc.lower()
            or want.path != got.path
        ):
            raise SteamAuthError("OpenID return_to endpoint mismatch")
        expected_state = urllib.parse.parse_qs(want.query).get("state", [None])[0]
        actual_state = urllib.parse.parse_qs(got.query).get("state", [None])[0]
        if not expected_state or expected_state != actual_state:
            raise SteamAuthError("OpenID state mismatch")

    return steam_id


class _JSONResponse:
    def __init__(self, status: int, body: bytes):
        self.status = status
        self._body = body

    def read(self) -> bytes:
        return self._body


def _http_post_form(url: str, fields: dict[str, str], *, timeout: float = 15.0) -> str:
    request = urllib.request.Request(
        url,
        data=urllib.parse.urlencode(fields).encode("ascii"),
        headers={"Content-Type": "application/x-www-form-urlencoded"},
        method="POST",
    )
    try:
        with urllib.request.urlopen(request, timeout=timeout) as response:
            return response.read().decode("utf-8", "replace")
    except Exception as exc:
        raise SteamAuthError(f"OpenID verification request failed: {exc}") from exc


def verify_steam_callback(
    callback: str,
    *,
    expected_return_to: str | None = None,
    timeout: float = 15.0,
) -> str:
    """Verify a Steam OpenID callback with Steam and return its SteamID64."""

    steam_id = parse_steam_callback(callback, expected_return_to=expected_return_to)
    parsed = urllib.parse.urlsplit(callback)
    fields = {
        urllib.parse.unquote_plus(k): values[0]
        for k, values in urllib.parse.parse_qs(
            parsed.query, keep_blank_values=True
        ).items()
    }
    fields["openid.mode"] = "check_authentication"
    response = _http_post_form(STEAM_OPENID_ENDPOINT, fields, timeout=timeout)
    valid = [
        line.split(":", 1)[1].strip().lower()
        for line in response.splitlines()
        if line.lower().startswith("is_valid:")
    ]
    if valid != ["true"]:
        raise SteamAuthError("Steam did not verify the OpenID callback")
    return steam_id


def _request_json(url: str, *, timeout: float = 20.0) -> object:
    request = urllib.request.Request(
        url,
        headers={
            "Accept": "application/json",
            "User-Agent": "dstmlite/0.1 (+https://github.com/)",
        },
    )
    try:
        with urllib.request.urlopen(request, timeout=timeout) as response:
            if response.status != 200:
                raise SteamAPIError(f"Steam returned HTTP {response.status}")
            return json.loads(response.read().decode("utf-8", "replace"))
    except urllib.error.HTTPError as exc:
        if exc.code == 429:
            raise SteamAPIError("Steam inventory is rate limited (HTTP 429)") from exc
        if exc.code == 403:
            raise SteamAPIError("Steam inventory is private or forbidden (HTTP 403)") from exc
        raise SteamAPIError(f"Steam returned HTTP {exc.code}") from exc
    except Exception as exc:
        raise SteamAPIError(f"Steam request failed: {exc}") from exc


def fetch_steam_profile(
    steam_id64: str,
    *,
    api_key: str | None = None,
    timeout: float = 20.0,
) -> SteamProfile:
    key = api_key or os.environ.get("DSTMLITE_STEAM_API_KEY")
    if not key:
        raise AccountError("a Steam Web API key is required")
    if not _STEAM_ID_RE.fullmatch(steam_id64):
        raise AccountError("steam_id64 must be 17 decimal digits")

    query = urllib.parse.urlencode({"key": key, "steamids": steam_id64})
    url = f"{STEAM_API_HOST}/ISteamUser/GetPlayerSummaries/v2/?{query}"
    data = _request_json(url, timeout=timeout)
    players = data.get("response", {}).get("players", []) if isinstance(data, dict) else []
    if not players or not isinstance(players[0], dict):
        raise SteamAPIError("Steam did not return the requested player")
    player = players[0]
    return SteamProfile(
        steam_id64=str(player.get("steamid", steam_id64)),
        display_name=str(player.get("personaname", "")),
        profile_url=str(player.get("profileurl", "")),
        avatar=str(player.get("avatar", "")),
    )


def _icon_url(value: str) -> str:
    if not value:
        return ""
    if value.startswith(("http://", "https://")):
        return value
    return f"https://community.cloudflare.steamstatic.com/economy/image/{value}"


def normalize_steam_inventory(
    steam_id64: str,
    data: object,
    *,
    app_id: int = DST_APP_ID,
    context_id: str = "2",
) -> InventorySnapshot:
    if not isinstance(data, dict):
        raise SteamAPIError("inventory response is not an object")

    assets = data.get("assets", [])
    descriptions = data.get("descriptions", [])
    if not isinstance(assets, list) or not isinstance(descriptions, list):
        raise SteamAPIError("inventory response is missing assets or descriptions")

    desc_by_key = {}
    for desc in descriptions:
        if isinstance(desc, dict):
            key = (str(desc.get("classid", "")), str(desc.get("instanceid", "")))
            desc_by_key[key] = desc

    items: list[SkinItem] = []
    for asset in assets:
        if not isinstance(asset, dict):
            continue
        key = (str(asset.get("classid", "")), str(asset.get("instanceid", "")))
        desc = desc_by_key.get(key, {})
        tags = {}
        for tag in desc.get("tags", []) or []:
            if isinstance(tag, dict) and tag.get("localized_tag_name"):
                tags[str(tag.get("category", ""))] = str(tag["localized_tag_name"])
        items.append(
            SkinItem(
                asset_id=str(asset.get("assetid", "")),
                name=str(desc.get("name", "")),
                market_hash_name=str(desc.get("market_hash_name", "")),
                icon_url=_icon_url(str(desc.get("icon_url", ""))),
                type=str(desc.get("type", "")),
                quantity=int(asset.get("amount", "1") or 1),
                tags=tags,
            )
        )

    return InventorySnapshot(
        steam_id64=steam_id64,
        app_id=app_id,
        context_id=context_id,
        total_inventory_count=int(data.get("total_inventory_count", len(items))),
        items=items,
    )


def fetch_steam_inventory(
    steam_id64: str,
    *,
    app_id: int = DST_APP_ID,
    context_id: str = "2",
    language: str = "english",
    count: int = 2000,
    timeout: float = 30.0,
) -> InventorySnapshot:
    if not _STEAM_ID_RE.fullmatch(steam_id64):
        raise AccountError("steam_id64 must be 17 decimal digits")

    query = urllib.parse.urlencode(
        {
            "l": language,
            "count": min(max(count, 1), 2000),
        }
    )
    url = f"{STEAM_INVENTORY_HOST}/inventory/{steam_id64}/{app_id}/{context_id}?{query}"
    return normalize_steam_inventory(
        steam_id64,
        _request_json(url, timeout=timeout),
        app_id=app_id,
        context_id=context_id,
    )


def write_account_state(
    directory: str | Path,
    steam_id64: str,
    *,
    provider: str = "steam",
) -> Path:
    """Persist only non-secret identity state for the launcher UI."""

    if provider == "steam" and not _STEAM_ID_RE.fullmatch(steam_id64):
        raise AccountError("steam_id64 must be 17 decimal digits")

    state = AccountState(
        provider=provider,
        steam_id64=steam_id64,
    )
    state.updated_at = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    out = Path(directory)
    out.mkdir(parents=True, exist_ok=True)
    path = out / ACCOUNT_JSON
    path.write_text(
        json.dumps(asdict(state), ensure_ascii=False, indent=2) + "\n",
        encoding="utf-8",
    )
    return path


def read_account_state(directory: str | Path) -> AccountState | None:
    path = Path(directory) / ACCOUNT_JSON
    if not path.is_file():
        return None
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
        known = {
            key: data[key]
            for key in AccountState.__dataclass_fields__
            if key in data
        }
        return AccountState(**known)
    except (OSError, ValueError, TypeError):
        return None
