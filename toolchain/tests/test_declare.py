from __future__ import annotations

import plistlib

import pytest

from dstmlite import declare


def make_app(tmp_path):
    app = tmp_path / "Payload" / "dontstarvetogether.app"
    app.mkdir(parents=True)
    with (app / "Info.plist").open("wb") as fh:
        plistlib.dump({"CFBundleIdentifier": "com.klei.dontstarvetogether"}, fh)
    return app


def test_declare_adds_uti_and_document_type(tmp_path):
    app = make_app(tmp_path)

    result = declare.declare_dstpack(app)

    assert result["uti_added"] is True
    assert result["document_type_added"] is True
    with (app / "Info.plist").open("rb") as fh:
        plist = plistlib.load(fh)
    assert plist["UTImportedTypeDeclarations"][0]["UTTypeIdentifier"] == (
        declare.PACK_UTI
    )
    assert plist["UTImportedTypeDeclarations"][0]["UTTypeTagSpecification"] == {
        "public.filename-extension": ["dstpack"]
    }
    assert plist["CFBundleDocumentTypes"][0]["LSItemContentTypes"] == [
        declare.PACK_UTI
    ]
    assert plist["UIFileSharingEnabled"] is True
    assert plist["LSSupportsOpeningDocumentsInPlace"] is True


def test_declare_is_idempotent(tmp_path):
    app = make_app(tmp_path)
    declare.declare_dstpack(app)

    result = declare.declare_dstpack(app)

    assert result["uti_added"] is False
    assert result["document_type_added"] is False
    assert result["file_sharing_added"] is False
    assert result["open_in_place_added"] is False


def test_declare_requires_info_plist(tmp_path):
    with pytest.raises(declare.InfoPlistError):
        declare.declare_dstpack(tmp_path / "not-an-app")
