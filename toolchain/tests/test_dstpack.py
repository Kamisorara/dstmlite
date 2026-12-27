from __future__ import annotations

import zipfile

import pytest

from dstmlite import dstpack


def make_tree(tmp_path, files: dict[str, bytes]) -> "object":
    root = tmp_path / "data"
    for rel, body in files.items():
        fp = root / rel
        fp.parent.mkdir(parents=True, exist_ok=True)
        fp.write_bytes(body)
    return root


def test_pack_then_inspect(tmp_path):
    root = make_tree(
        tmp_path,
        {
            "anim/a.zip": b"anim-a",
            "anim/b.zip": b"anim-b",
            "images/a.tex": b"tex",
        },
    )
    out = tmp_path / "test.dstpack"

    info = dstpack.pack(root, out, build="768513")

    assert info.file_count == 3
    assert info.manifest is not None
    assert info.manifest["build"] == "768513"
    assert info.manifest["file_count"] == 3
    assert info.top_level() == {"anim": 2, "images": 1}
    assert len(info.manifest["files"][0]["sha256"]) == 64


def test_verify_clean_pack(tmp_path):
    root = make_tree(tmp_path, {"a.zip": b"a", "b.zip": b"b"})
    out = tmp_path / "p.dstpack"
    dstpack.pack(root, out, build="1")

    res = dstpack.verify(out)
    assert res.ok
    assert res.mode == "manifest"
    assert res.checked == 2
    assert res.problems == []


def test_verify_detects_tampering(tmp_path):
    root = make_tree(tmp_path, {"a.zip": b"original"})
    out = tmp_path / "p.dstpack"
    dstpack.pack(root, out, build="1")

    # Rewrite the archive with the manifest kept but one entry changed.
    with zipfile.ZipFile(out) as zf:
        manifest = zf.read(dstpack.MANIFEST_NAME)
    with zipfile.ZipFile(out, "w") as zf:
        zf.writestr("a.zip", b"tampered")
        zf.writestr(dstpack.MANIFEST_NAME, manifest)

    res = dstpack.verify(out)
    assert not res.ok
    assert any("hash mismatch" in p for p in res.problems)


def test_verify_detects_missing_entry(tmp_path):
    root = make_tree(tmp_path, {"a.zip": b"a", "b.zip": b"b"})
    out = tmp_path / "p.dstpack"
    dstpack.pack(root, out, build="1")

    with zipfile.ZipFile(out) as zf:
        manifest = zf.read(dstpack.MANIFEST_NAME)
    with zipfile.ZipFile(out, "w") as zf:
        zf.writestr("a.zip", b"a")
        zf.writestr(dstpack.MANIFEST_NAME, manifest)

    res = dstpack.verify(out)
    assert not res.ok
    assert any("missing: b.zip" in p for p in res.problems)


def test_verify_without_manifest_falls_back_to_crc(tmp_path):
    out = tmp_path / "plain.dstpack"
    with zipfile.ZipFile(out, "w") as zf:
        zf.writestr("anim/a.zip", b"a")

    res = dstpack.verify(out)
    assert res.ok
    assert res.mode == "crc-only"


def test_inspect_original_style_pack(tmp_path):
    out = tmp_path / "orig.dstpack"
    with zipfile.ZipFile(out, "w") as zf:
        for i in range(5):
            zf.writestr(f"anim/{i}.zip", b"x" * i)

    info = dstpack.inspect(out)
    assert info.manifest is None
    assert info.file_count == 5
    assert info.top_level() == {"anim": 5}


def test_unpack_round_trip(tmp_path):
    root = make_tree(tmp_path, {"a.zip": b"aaa", "sub/b.zip": b"bbb"})
    out = tmp_path / "p.dstpack"
    dstpack.pack(root, out, build="1")

    dest = tmp_path / "out"
    count = dstpack.unpack(out, dest)

    assert count == 2
    assert (dest / "a.zip").read_bytes() == b"aaa"
    assert (dest / "sub" / "b.zip").read_bytes() == b"bbb"
    assert not (dest / dstpack.MANIFEST_NAME).exists()


def test_pack_excludes_configured_dirs(tmp_path):
    root = make_tree(
        tmp_path,
        {
            "anim/a.zip": b"a",
            "haptics/x.bin": b"x",
            "unsafedata/y.bin": b"y",
        },
    )
    out = tmp_path / "p.dstpack"
    info = dstpack.pack(root, out, build="1")

    names = {e.path for e in info.entries}
    assert "anim/a.zip" in names
    assert not any(n.startswith(("haptics/", "unsafedata/")) for n in names)


def test_pack_excludes_platform_bound_bundles(tmp_path):
    """scripts.zip and shaders.zip are engine-specific and must not travel."""

    root = make_tree(
        tmp_path,
        {
            "databundles/scripts.zip": b"lua",
            "databundles/shaders.zip": b"spv",
            "databundles/images.zip": b"tex",
            "anim/a.zip": b"a",
        },
    )
    out = tmp_path / "p.dstpack"
    info = dstpack.pack(root, out, build="1")

    names = {e.path for e in info.entries}
    assert "databundles/images.zip" in names
    assert "databundles/scripts.zip" not in names
    assert "databundles/shaders.zip" not in names


def test_pack_excludes_mobile_stubs_and_backups(tmp_path):
    """PC stubs would shadow the engine bundle; backups are tooling leftovers."""

    root = make_tree(
        tmp_path,
        {
            "databundles/klump.zip": b"stub",
            "databundles/hashes.txt": b"hashes",
            "databundles/scripts.zip.dstbak": b"backup",
            "anim/old.zip.bak": b"backup",
            "scripts_readme.txt": b"readme",
            "unsafedata_readme.txt": b"readme",
            "anim/a.zip": b"a",
        },
    )
    out = tmp_path / "p.dstpack"
    info = dstpack.pack(root, out, build="1")

    names = {e.path for e in info.entries}
    assert names == {"anim/a.zip"}


def test_read_build_number(tmp_path):
    root = tmp_path / "data"
    root.mkdir()
    (root / "version.txt").write_text("768736\n", encoding="utf-8")

    assert dstpack.read_build_number(root) == "768736"


def test_read_build_number_missing(tmp_path):
    assert dstpack.read_build_number(tmp_path / "nope") is None


def test_pack_rejects_missing_source(tmp_path):
    with pytest.raises(dstpack.PackError):
        dstpack.pack(tmp_path / "nope", tmp_path / "p.dstpack")


def test_inspect_rejects_non_zip(tmp_path):
    p = tmp_path / "notzip"
    p.write_text("hello", encoding="utf-8")
    with pytest.raises(dstpack.NotAPackError):
        dstpack.inspect(p)
