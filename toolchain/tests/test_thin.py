from __future__ import annotations

import json

import pytest

from dstmlite import cli, thin


def build_app(root):
    app = root / "Payload" / "dontstarvetogether.app"
    data = app / "data"
    (data / "anim").mkdir(parents=True)
    (data / "anim" / "a.zip").write_bytes(b"anim")
    (data / "sound").mkdir()
    (data / "sound" / "music.fsb").write_bytes(b"music")
    (data / "movies").mkdir()
    (data / "movies" / "intro.mp4").write_bytes(b"movie")
    (data / "databundles").mkdir()
    (data / "databundles" / "scripts.zip").write_bytes(b"scripts")
    (data / "databundles" / "shaders.zip").write_bytes(b"shaders")
    (data / "splash_screen_mobile.tex").write_bytes(b"splash")
    return app


def test_dry_run_reports_without_deleting(tmp_path):
    app = build_app(tmp_path)

    result = thin.thin_app(app, dry_run=True)

    assert result.removed_files == [
        "data/anim/a.zip",
        "data/movies/intro.mp4",
        "data/sound/music.fsb",
    ]
    assert result.removed_bytes == 14
    assert result.kept_files == 3
    assert result.kept_bytes == 20
    assert (app / "data" / "anim" / "a.zip").exists()


def test_thin_removes_loose_media_and_keeps_platform_files(tmp_path):
    app = build_app(tmp_path)

    result = thin.thin_app(app)

    assert result.removed_count == 3
    assert not (app / "data" / "anim").exists()
    assert not (app / "data" / "sound").exists()
    assert not (app / "data" / "movies").exists()
    assert (app / "data" / "databundles" / "scripts.zip").read_bytes() == b"scripts"
    assert (app / "data" / "databundles" / "shaders.zip").read_bytes() == b"shaders"
    assert (app / "data" / "splash_screen_mobile.tex").read_bytes() == b"splash"


def test_thin_is_idempotent(tmp_path):
    app = build_app(tmp_path)
    thin.thin_app(app)

    result = thin.thin_app(app, dry_run=False)

    assert result.removed_count == 0
    assert result.removed_bytes == 0


def test_thin_rejects_missing_data_dir(tmp_path):
    with pytest.raises(thin.NotAnAppError):
        thin.thin_app(tmp_path / "not-an-app")


def test_cli_engine_thin_dry_run(tmp_path, capsys):
    app = build_app(tmp_path)

    assert cli.main(["engine", "thin", str(app), "--dry-run"]) == 0

    out = capsys.readouterr().out
    payload = json.loads(out)
    assert payload["dry_run"] is True
    assert payload["removed_count"] == 3
    assert payload["kept_files"] == 3
