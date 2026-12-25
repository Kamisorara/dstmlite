from __future__ import annotations

import zipfile

import pytest

from dstmlite import mods

MODINFO = """
-- a representative modinfo.lua
name = "Test Mod"
description = "Does \\"things\\" and more"
author = "Someone"
version = "1.2.3"
forumthread = ""
api_version = 10
dst_compatible = true
dont_starve_compatible = false
reign_of_giants_compatible = false
all_clients_require_mod = true
client_only_mod = false
server_only_mod = false
server_filter_tags = {"a", "b"}
icon_atlas = "modicon.xml"
icon = "modicon.tex"
configuration_options =
{
    {
        name = "opt1",
        label = "Option 1",
        hover = "Pick one",
        options = {
            {description = "A", data = "a"},
            {description = "B", data = "b"},
        },
        default = "a",
    },
}
"""


def test_parse_modinfo_scalars():
    info = mods.parse_modinfo(MODINFO)
    assert info.name == "Test Mod"
    assert info.author == "Someone"
    assert info.version == "1.2.3"
    assert info.api_version == 10
    assert info.dst_compatible is True
    assert info.client_only is False
    assert info.server_only is False
    assert info.all_clients_require is True
    assert info.unresolved == []


def test_parse_modinfo_nested_tables():
    info = mods.parse_modinfo(MODINFO)
    assert info.raw["server_filter_tags"] == ["a", "b"]
    opts = info.raw["configuration_options"]
    assert isinstance(opts, list)
    assert opts[0]["name"] == "opt1"
    assert opts[0]["default"] == "a"
    assert opts[0]["options"][1]["data"] == "b"


def test_parse_modinfo_handles_comments_and_escapes():
    info = mods.parse_modinfo(MODINFO)
    assert info.description == 'Does "things" and more'
    assert info.raw["forumthread"] == ""


def test_parse_modinfo_long_string():
    text = 'name = "x"\ndescription = [[line one\nline two]]\n'
    info = mods.parse_modinfo(text)
    assert info.description.startswith("line one")
    assert "line two" in info.description


def test_parse_modinfo_numbers_and_booleans():
    text = """
    a = 42
    b = -7
    c = 3.5
    d = 0x1F
    e = true
    f = false
    g = nil
    """
    data = mods.parse_lua_literals(text)
    assert data["a"] == 42
    assert data["b"] == -7
    assert data["c"] == 3.5
    assert data["d"] == 31
    assert data["e"] is True
    assert data["f"] is False
    assert data["g"] is None


def test_parse_modinfo_block_comment():
    text = "name = \"a\" --[[ hidden\nmore ]] version = \"2\"\n"
    data = mods.parse_lua_literals(text)
    assert data == {"name": "a", "version": "2"}


def test_parse_modinfo_mixed_table_keeps_both_parts():
    text = "t = { 1, 2, key = \"v\" }\n"
    data = mods.parse_lua_literals(text)
    assert isinstance(data["t"], mods.LuaTable)
    assert data["t"].array == [1, 2]
    assert data["t"].hash == {"key": "v"}


def test_import_zip(tmp_path):
    mod_dir = tmp_path / "build" / "mymod"
    mod_dir.mkdir(parents=True)
    (mod_dir / "modinfo.lua").write_text(MODINFO, encoding="utf-8")
    (mod_dir / "modmain.lua").write_text("print('hi')\n", encoding="utf-8")

    archive = tmp_path / "mymod.zip"
    with zipfile.ZipFile(archive, "w") as zf:
        zf.write(mod_dir / "modinfo.lua", "mymod/modinfo.lua")
        zf.write(mod_dir / "modmain.lua", "mymod/modmain.lua")

    root = tmp_path / "mods"
    rec = mods.import_zip(archive, root)

    assert rec.folder == "mymod"
    assert rec.path == root / "mymod"
    assert rec.info is not None
    assert rec.info.name == "Test Mod"
    assert len(rec.sha256) == 64
    assert rec.size > 0
    assert rec.warnings == []


def test_import_zip_nested_modinfo(tmp_path):
    nested = tmp_path / "src" / "deep" / "inner"
    nested.mkdir(parents=True)
    (nested / "modinfo.lua").write_text('name = "Deep"\n', encoding="utf-8")

    archive = tmp_path / "deep.zip"
    with zipfile.ZipFile(archive, "w") as zf:
        zf.write(nested / "modinfo.lua", "deep/inner/modinfo.lua")

    rec = mods.import_zip(archive, tmp_path / "mods")
    assert rec.folder == "inner"


def test_import_zip_rejects_non_mod(tmp_path):
    archive = tmp_path / "empty.zip"
    with zipfile.ZipFile(archive, "w") as zf:
        zf.writestr("readme.txt", "nothing here")
    with pytest.raises(mods.NotAModError):
        mods.import_zip(archive, tmp_path / "mods")


def test_import_zip_rejects_duplicate(tmp_path):
    root = tmp_path / "mods"
    first = tmp_path / "a" / "dup"
    first.mkdir(parents=True)
    (first / "modinfo.lua").write_text('name = "A"\n', encoding="utf-8")
    archive = tmp_path / "a.zip"
    with zipfile.ZipFile(archive, "w") as zf:
        zf.write(first / "modinfo.lua", "dup/modinfo.lua")

    mods.import_zip(archive, root)
    with pytest.raises(mods.ModError):
        mods.import_zip(archive, root)


def test_scan_ignores_non_mod_dirs(tmp_path):
    root = tmp_path / "mods"
    (root / "real").mkdir(parents=True)
    (root / "real" / "modinfo.lua").write_text('name = "Real"\n', encoding="utf-8")
    (root / "notamod").mkdir()
    (root / "notamod" / "readme.txt").write_text("x", encoding="utf-8")
    (root / ".hidden").mkdir()
    (root / ".hidden" / "modinfo.lua").write_text('name = "H"\n', encoding="utf-8")

    records = mods.scan(root)
    assert [r.folder for r in records] == ["real"]


def test_write_modsettings(tmp_path):
    root = tmp_path / "mods"
    for folder in ("aaa", "123456789"):
        d = root / folder
        d.mkdir(parents=True)
        (d / "modinfo.lua").write_text('name = "x"\n', encoding="utf-8")

    records = mods.scan(root)
    out = mods.write_modsettings(records, tmp_path / "modsettings.lua")
    text = out.read_text(encoding="utf-8")

    assert 'ForceEnableMod("aaa")' in text
    assert 'ForceEnableMod("workshop-123456789")' in text


def test_validate_flags_incompatible(tmp_path):
    root = tmp_path / "mods"
    d = root / "bad"
    d.mkdir(parents=True)
    (d / "modinfo.lua").write_text(
        'name = "Bad"\napi_version = 6\ndst_compatible = false\n',
        encoding="utf-8",
    )

    issues = mods.validate(mods.scan(root))
    assert "bad" in issues
    joined = " ".join(issues["bad"])
    assert "dst_compatible" in joined
    assert "api_version" in joined


def test_validate_accepts_good_mod(tmp_path):
    root = tmp_path / "mods"
    d = root / "good"
    d.mkdir(parents=True)
    (d / "modinfo.lua").write_text(MODINFO, encoding="utf-8")
    assert mods.validate(mods.scan(root)) == {}
