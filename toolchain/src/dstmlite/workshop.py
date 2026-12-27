"""Read-only Steam Workshop metadata adapter.

This module only calls Steam's public metadata endpoint. Acquisition remains
in the official Steam client or SteamCMD; it never bypasses permissions or
tries to download private or subscription-gated content directly.
"""

from __future__ import annotations

import re
import urllib.parse
import urllib.request
from dataclasses import asdict, dataclass
import json

DST_APP_ID = 322330
METADATA_ENDPOINT = (
    "https://api.steampowered.com/ISteamRemoteStorage/GetPublishedFileDetails/v1/"
)
_ITEM_ID_RE = re.compile(r"^[1-9][0-9]{0,19}$")
_URL_ID_RE = re.compile(r"[?&]id=(\d+)")


class WorkshopError(Exception):
    """Base error for Workshop metadata handling."""


class InvalidWorkshopItemError(WorkshopError):
    """The supplied URL or ID does not identify a Workshop item."""


class WorkshopRequestError(WorkshopError):
    """Steam metadata could not be retrieved."""


@dataclass(frozen=True)
class WorkshopItem:
    publishedfileid: str
    app_id: int
    title: str
    author: str
    short_description: str
    file_size: int
    preview_url: str
    file_url: str
    time_updated: int
    subscriptions: int
    favorited: int


def parse_item_id(value: str) -> str:
    """Accept a Workshop item ID or a sharedfiles URL ending in ``id=``."""

    raw = (value or "").strip()
    match = _URL_ID_RE.search(raw)
    if match:
        raw = match.group(1)
    if not _ITEM_ID_RE.fullmatch(raw):
        raise InvalidWorkshopItemError(
            "value must be a decimal Workshop item ID or a URL with id=<item>"
        )
    return raw


def _http_post_form(url: str, fields: dict[str, str], *, timeout: float) -> str:
    request = urllib.request.Request(
        url,
        data=urllib.parse.urlencode(fields).encode("ascii"),
        headers={"Content-Type": "application/x-www-form-urlencoded"},
        method="POST",
    )
    try:
        with urllib.request.urlopen(request, timeout=timeout) as response:
            if response.status != 200:
                raise WorkshopRequestError(f"Steam returned HTTP {response.status}")
            return response.read().decode("utf-8", "replace")
    except WorkshopRequestError:
        raise
    except Exception as exc:
        raise WorkshopRequestError(f"Steam metadata request failed: {exc}") from exc


def normalize_item(data: object, *, app_id: int = DST_APP_ID) -> WorkshopItem:
    """Convert one public metadata response item, rejecting app mismatches."""

    if not isinstance(data, dict):
        raise WorkshopError("Steam metadata response is not an object")
    if int(data.get("result", 0)) != 1:
        raise WorkshopError(f"Steam metadata result={data.get('result')!r}")

    returned_app = int(data.get("consumer_app_id", app_id) or app_id)
    if returned_app != app_id:
        raise WorkshopError(
            f"workshop item belongs to app {returned_app}, expected {app_id}"
        )

    return WorkshopItem(
        publishedfileid=str(data.get("publishedfileid", "")),
        app_id=returned_app,
        title=str(data.get("title", "")),
        author=str(data.get("creator", "")),
        short_description=str(data.get("short_description", "")),
        file_size=int(data.get("file_size", 0) or 0),
        preview_url=str(data.get("preview_url", "")),
        file_url=str(data.get("file_url", "")),
        time_updated=int(data.get("time_updated", 0) or 0),
        subscriptions=int(data.get("subscriptions", 0) or 0),
        favorited=int(data.get("favorited", 0) or 0),
    )


def fetch_item_details(value: str, *, timeout: float = 20.0) -> WorkshopItem:
    """Fetch public metadata for a Workshop item ID or URL."""

    item_id = parse_item_id(value)
    fields = {
        "itemcount": "1",
        "publishedfileids[0]": item_id,
    }
    response = _http_post_form(METADATA_ENDPOINT, fields, timeout=timeout)
    try:
        payload = json.loads(response)
        details = payload["response"]["details"]
        if not isinstance(details, list) or not details:
            raise WorkshopError("Steam did not return item metadata")
        return normalize_item(details[0])
    except (KeyError, TypeError, ValueError, json.JSONDecodeError) as exc:
        raise WorkshopError(f"invalid Steam metadata response: {exc}") from exc


def payload(item: WorkshopItem) -> dict:
    """Return CLI output and explicitly keep acquisition with official tools."""

    result = asdict(item)
    result["obtain_hint"] = (
        "Use Steam Client or SteamCMD with your own account to obtain this item."
    )
    return result
