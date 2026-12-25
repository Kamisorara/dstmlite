from __future__ import annotations

from dstmlite import tunnel


def test_config_contains_listeners_and_whitelist():
    cfg = tunnel.TunnelConfig()
    text = cfg.to_toml()

    assert 'listeners = ["udp://0.0.0.0:0", "tcp://0.0.0.0:0"]' in text
    assert 'udp_whitelist = ["10998-11005"]' in text


def test_build_for_room_maps_local_to_remote():
    cfg = tunnel.build_for_room("203.0.113.7", 10999)

    assert len(cfg.forwards) == 1
    fw = cfg.forwards[0]
    assert fw.local_host == "127.0.0.1"
    assert fw.local_port == 10999
    assert fw.remote_host == "203.0.113.7"
    assert fw.remote_port == 10999
    assert cfg.local_endpoints() == ["127.0.0.1:10999"]


def test_build_for_room_custom_local_port():
    cfg = tunnel.build_for_room("203.0.113.7", 11000, local_port=12000)
    assert cfg.forwards[0].local_port == 12000
    assert cfg.forwards[0].remote_port == 11000


def test_config_renders_forward_block():
    cfg = tunnel.build_for_room("203.0.113.7", 10999, network_secret="s3cret")
    text = cfg.to_toml()

    assert "[[port_forwards]]" in text
    assert 'bind_addr = "127.0.0.1:10999"' in text
    assert 'dst_addr = "203.0.113.7:10999"' in text
    assert 'network_secret = "s3cret"' in text


def test_config_write(tmp_path):
    cfg = tunnel.build_for_room("203.0.113.7")
    out = cfg.write(tmp_path / "conf" / "easytier.toml")

    assert out.is_file()
    assert "udp_whitelist" in out.read_text(encoding="utf-8")


def test_whitelist_is_configurable():
    cfg = tunnel.TunnelConfig(udp_whitelist=("10998-11000", "12345"))
    text = cfg.to_toml()
    assert '"10998-11000"' in text
    assert '"12345"' in text
