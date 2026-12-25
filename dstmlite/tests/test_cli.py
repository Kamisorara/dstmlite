from __future__ import annotations

import struct
import zipfile

from dstmlite import cli


def build_macho(dylibs=("/usr/lib/libSystem.B.dylib",), padding: int = 512) -> bytes:
    cmds = b""
    for path in dylibs:
        name = path.encode() + b"\x00"
        cmdsize = (24 + len(name) + 7) & ~7
        cmd = struct.pack("<IIIIII", 0x0C, cmdsize, 24, 0, 0, 0) + name
        cmds += cmd + b"\x00" * (cmdsize - len(cmd))
    header = struct.pack(
        "<IIIIIIII", 0xFEEDFACF, 0x0100000C, 0, 2, len(dylibs), len(cmds), 0, 0
    )
    return header + cmds + b"\x00" * padding + b"\x01" * 16


def test_cli_version(capsys):
    try:
        cli.main(["--version"])
    except SystemExit as exc:
        assert exc.code == 0
    assert "0.1.0" in capsys.readouterr().out


def test_cli_macho_inspect(tmp_path, capsys):
    p = tmp_path / "bin"
    p.write_bytes(build_macho())

    assert cli.main(["macho", "inspect", str(p)]) == 0
    out = capsys.readouterr().out
    assert '"arch": "arm64"' in out
    assert "/usr/lib/libSystem.B.dylib" in out


def test_cli_macho_inject(tmp_path, capsys):
    p = tmp_path / "bin"
    p.write_bytes(build_macho())
    target = "@executable_path/libdstmlauncher.dylib"

    assert cli.main(["macho", "inject", str(p), "--dylib", target, "--no-backup"]) == 0
    out = capsys.readouterr().out
    assert '"ncmds": [' in out
    assert target in out


def test_cli_macho_rejects_non_macho(tmp_path, capsys):
    p = tmp_path / "text"
    p.write_text("hi", encoding="utf-8")
    assert cli.main(["macho", "inspect", str(p)]) == 1
    assert "error:" in capsys.readouterr().err


def test_cli_pack_round_trip(tmp_path, capsys):
    root = tmp_path / "data"
    (root / "anim").mkdir(parents=True)
    (root / "anim" / "a.zip").write_bytes(b"a")
    out = tmp_path / "p.dstpack"

    assert (
        cli.main(["pack", "pack", "--src", str(root), "--out", str(out), "--build", "1"])
        == 0
    )
    assert out.is_file()
    assert '"files": 1' in capsys.readouterr().out

    assert cli.main(["pack", "verify", str(out)]) == 0
    assert '"ok": true' in capsys.readouterr().out


def test_cli_mod_flow(tmp_path, capsys):
    src = tmp_path / "src" / "mymod"
    src.mkdir(parents=True)
    (src / "modinfo.lua").write_text(
        'name = "My Mod"\napi_version = 10\ndst_compatible = true\n',
        encoding="utf-8",
    )
    archive = tmp_path / "mymod.zip"
    with zipfile.ZipFile(archive, "w") as zf:
        zf.write(src / "modinfo.lua", "mymod/modinfo.lua")

    root = tmp_path / "mods"
    assert cli.main(["mod", "import", str(archive), "--root", str(root)]) == 0
    assert '"folder": "mymod"' in capsys.readouterr().out

    assert cli.main(["mod", "list", "--root", str(root)]) == 0
    assert "My Mod" in capsys.readouterr().out

    out = tmp_path / "modsettings.lua"
    assert cli.main(["mod", "settings", "--root", str(root), "--out", str(out)]) == 0
    assert 'ForceEnableMod("mymod")' in out.read_text(encoding="utf-8")

    assert cli.main(["mod", "check", "--root", str(root)]) == 0
    assert '"issues": {}' in capsys.readouterr().out


def test_cli_room_flow(tmp_path, capsys):
    store = tmp_path / "rooms.json"
    out = tmp_path / "autojoin.lua"

    assert (
        cli.main(
            [
                "room",
                "add",
                "home",
                "--ip",
                "1.2.3.4",
                "--port",
                "10999",
                "--password",
                "pw",
                "--store",
                str(store),
            ]
        )
        == 0
    )
    assert '"added": "home"' in capsys.readouterr().out

    assert (
        cli.main(
            [
                "room",
                "autojoin",
                "home",
                "--store",
                str(store),
                "--out",
                str(out),
                "--ts",
                "123",
                "--nonce",
                "n",
            ]
        )
        == 0
    )
    assert out.is_file()
    assert 'ip="1.2.3.4"' in out.read_text(encoding="utf-8")


def test_cli_room_autojoin_unknown_room(tmp_path, capsys):
    assert (
        cli.main(
            [
                "room",
                "autojoin",
                "nope",
                "--store",
                str(tmp_path / "rooms.json"),
            ]
        )
        == 2
    )
    assert "unknown room" in capsys.readouterr().err


def test_cli_tunnel(tmp_path, capsys):
    out = tmp_path / "easytier.toml"
    assert cli.main(["tunnel", "config", "203.0.113.7", "--out", str(out)]) == 0
    assert "udp_whitelist" in out.read_text(encoding="utf-8")


def test_cli_version_flow(tmp_path, capsys):
    assert (
        cli.main(["version", "set", str(tmp_path), "768513", "--pack-name", "p.dstpack"])
        == 0
    )
    assert '"pc_version": "768513"' in capsys.readouterr().out

    assert cli.main(["version", "show", str(tmp_path)]) == 0
    assert "768513" in capsys.readouterr().out
