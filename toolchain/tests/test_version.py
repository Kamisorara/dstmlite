from __future__ import annotations

from dstmlite import version


def test_write_produces_three_files(tmp_path):
    state = version.VersionState(
        pc_version="768513", pack_name="dstm_media_768513.dstpack", updated_at="t"
    )
    json_path = version.write(state, tmp_path)

    assert json_path == tmp_path / version.VERSION_JSON
    assert (tmp_path / version.VERSION_TXT).is_file()
    assert (tmp_path / version.VERSION_LUA).is_file()


def test_txt_holds_bare_build_number(tmp_path):
    state = version.VersionState(pc_version="768513")
    version.write(state, tmp_path)

    assert (tmp_path / version.VERSION_TXT).read_text(encoding="utf-8") == "768513\n"


def test_lua_is_return_table(tmp_path):
    state = version.VersionState(pc_version="768513", pack_name="p.dstpack")
    version.write(state, tmp_path)
    text = (tmp_path / version.VERSION_LUA).read_text(encoding="utf-8")

    assert text.startswith("return {")
    assert 'pc_version = "768513"' in text
    assert 'pack_name = "p.dstpack"' in text


def test_read_round_trips(tmp_path):
    version.set_pc_version(tmp_path, "768513", pack_name="p.dstpack", pack_sha256="ab")
    state = version.read(tmp_path)

    assert state.pc_version == "768513"
    assert state.pack_name == "p.dstpack"
    assert state.pack_sha256 == "ab"
    assert state.updated_at


def test_read_falls_back_to_txt(tmp_path):
    (tmp_path / version.VERSION_TXT).write_text("12345\n", encoding="utf-8")
    state = version.read(tmp_path)
    assert state.pc_version == "12345"


def test_read_empty_dir(tmp_path):
    state = version.read(tmp_path)
    assert state.pc_version == "0"


def test_set_pc_version_coerces_to_str(tmp_path):
    state = version.set_pc_version(tmp_path, 768513)
    assert state.pc_version == "768513"
