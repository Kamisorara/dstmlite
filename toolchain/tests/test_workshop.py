from __future__ import annotations

import json
import pytest

from dstmlite import cli, workshop


def metadata_response(item_id: str = "123456789") -> str:
    return json.dumps({
        "response": {
            "result": 1,
            "details": [{
                "result": 1,
                "publishedfileid": item_id,
                "consumer_app_id": 322330,
                "title": "Example Mod",
                "creator": "76561198000000001",
                "short_description": "A test mod",
                "file_size": 2048,
                "preview_url": "https://example.test/preview.jpg",
                "file_url": "https://example.test/item.zip",
                "time_updated": 1766900000,
                "subscriptions": 10,
                "favorited": 20,
            }],
        }
    })


def test_parse_item_id_accepts_ids_and_urls():
    assert workshop.parse_item_id("123456789") == "123456789"
    assert workshop.parse_item_id(
        "https://steamcommunity.com/sharedfiles/filedetails/?id=123456789"
    ) == "123456789"
    with pytest.raises(workshop.InvalidWorkshopItemError):
        workshop.parse_item_id("not-an-id")


def test_fetch_item_details_reads_public_metadata(monkeypatch):
    def fake_post(url, fields, timeout):
        assert url == workshop.METADATA_ENDPOINT
        assert fields["itemcount"] == "1"
        assert fields["publishedfileids[0]"] == "123456789"
        return metadata_response()

    monkeypatch.setattr(workshop, "_http_post_form", fake_post)
    item = workshop.fetch_item_details("123456789")
    assert item.title == "Example Mod"
    assert item.app_id == workshop.DST_APP_ID
    assert item.file_url == "https://example.test/item.zip"
    payload = workshop.payload(item)
    assert "Steam Client" in payload["obtain_hint"]


def test_fetch_item_details_rejects_other_app(monkeypatch):
    response = metadata_response().replace("322330", "999999")
    monkeypatch.setattr(workshop, "_http_post_form", lambda *args, **kwargs: response)
    with pytest.raises(workshop.WorkshopError):
        workshop.fetch_item_details("123456789")


def test_cli_workshop_info(monkeypatch, capsys):
    monkeypatch.setattr(
        workshop,
        "_http_post_form",
        lambda *args, **kwargs: metadata_response("123456789"),
    )
    assert cli.main(["workshop", "info", "123456789"]) == 0
    assert '"title": "Example Mod"' in capsys.readouterr().out
