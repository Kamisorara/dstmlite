from __future__ import annotations

from dstmlite import room


def test_render_auto_join_matches_template_shape():
    r = room.Room(id="r1", ip="1.2.3.4", port=10999, password="pw")
    lua = room.render_auto_join(r, ts=1700000000, nonce="abc123")

    assert lua == (
        'return { ip="1.2.3.4", port=10999, password="pw", '
        'ts=1700000000, nonce="abc123" }'
    )


def test_render_auto_join_escapes_lua_strings():
    r = room.Room(id="r1", ip='1.2.3.4"\n', port=1, password='a\\b')
    lua = room.render_auto_join(r, ts=1, nonce="n")

    assert '\\"' in lua
    assert "\\n" in lua
    assert "\n" not in lua
    assert "a\\\\b" in lua


def test_tunnel_endpoint_overrides_direct():
    r = room.Room(
        id="r1",
        ip="10.0.0.5",
        port=10999,
        tunnel_host="127.0.0.1",
        tunnel_port=11000,
    )
    assert r.connect_host == "127.0.0.1"
    assert r.connect_port == 11000
    assert 'ip="127.0.0.1"' in room.render_auto_join(r, ts=1, nonce="n")
    assert "port=11000" in room.render_auto_join(r, ts=1, nonce="n")


def test_render_auto_join_generates_nonce_when_missing():
    lua = room.render_auto_join(room.Room("r", "1.1.1.1", 1))
    assert 'nonce="' in lua


def test_write_auto_join(tmp_path):
    r = room.Room(id="r1", ip="1.2.3.4", port=10999, password="pw")
    out = room.write_auto_join(r, tmp_path / "mods" / "dstm_auto_join.lua", ts=5, nonce="n")

    text = out.read_text(encoding="utf-8")
    assert text.startswith("return { ip=")
    assert text.endswith("\n")


def test_registry_add_get_remove(tmp_path):
    reg = room.RoomRegistry(tmp_path / "rooms.json")
    assert reg.all() == []

    r = room.Room(id="a", ip="1.1.1.1", port=10999, name="Home")
    reg.add(r)

    assert reg.get("a") is not None
    assert reg.get("a").name == "Home"
    assert len(reg.all()) == 1

    assert reg.remove("a") is True
    assert reg.get("a") is None
    assert reg.remove("a") is False


def test_registry_replaces_same_id(tmp_path):
    reg = room.RoomRegistry(tmp_path / "rooms.json")
    reg.add(room.Room(id="a", ip="1.1.1.1", port=1))
    reg.add(room.Room(id="a", ip="2.2.2.2", port=2))

    assert len(reg.all()) == 1
    assert reg.get("a").ip == "2.2.2.2"


def test_registry_persists_across_instances(tmp_path):
    path = tmp_path / "rooms.json"
    reg = room.RoomRegistry(path)
    reg.add(room.Room(id="a", ip="1.1.1.1", port=10999, password="secret"))

    reloaded = room.RoomRegistry(path)
    assert reloaded.get("a").password == "secret"
