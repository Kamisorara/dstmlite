from __future__ import annotations

import struct

import pytest

from dstmlite import macho

MH_MAGIC_64 = 0xFEEDFACF
MH_MAGIC_32 = 0xFEEDFACE
CPU_TYPE_ARM64 = 0x0100000C
LC_LOAD_DYLIB = 0x0C


def build_macho(dylibs=("/usr/lib/libSystem.B.dylib",), padding: int = 512) -> bytes:
    """Assemble a minimal 64-bit Mach-O with the given dylib load commands."""

    cmds = b""
    for path in dylibs:
        name = path.encode() + b"\x00"
        cmdsize = (24 + len(name) + 7) & ~7
        cmd = struct.pack("<IIIIII", LC_LOAD_DYLIB, cmdsize, 24, 0, 0, 0) + name
        cmds += cmd + b"\x00" * (cmdsize - len(cmd))

    header = struct.pack(
        "<IIIIIIII",
        MH_MAGIC_64,
        CPU_TYPE_ARM64,
        0,
        2,  # MH_EXECUTE
        len(dylibs),
        len(cmds),
        0,
        0,
    )
    return header + cmds + b"\x00" * padding + b"\x01" * 16


@pytest.fixture
def image(tmp_path):
    p = tmp_path / "bin"
    p.write_bytes(build_macho())
    return p


def test_parse_reads_header_and_dylibs(image):
    img = macho.parse(image)
    assert img.is_arm64
    assert img.filetype == 2
    assert img.ncmds == 1
    assert img.padding == 512
    assert img.dylib_paths == ["/usr/lib/libSystem.B.dylib"]


def test_inject_appends_load_command(image):
    target = "@executable_path/libdstmlauncher.dylib"
    before = macho.parse(image)
    after = macho.inject_dylib(image, target, backup=False)

    assert after.ncmds == before.ncmds + 1
    assert after.has_dylib(target)
    assert after.sizeofcmds > before.sizeofcmds
    assert after.padding == before.padding - (
        after.sizeofcmds - before.sizeofcmds
    )
    assert image.stat().st_size == image.stat().st_size


def test_inject_is_idempotent(image):
    target = "@executable_path/libdstmlauncher.dylib"
    first = macho.inject_dylib(image, target, backup=False)
    second = macho.inject_dylib(image, target, backup=False)
    assert second.ncmds == first.ncmds


def test_inject_preserves_existing_dylibs(image):
    target = "@executable_path/libdstmlauncher.dylib"
    before = macho.parse(image)
    after = macho.inject_dylib(image, target, backup=False)
    assert set(before.dylib_paths) <= set(after.dylib_paths)


def test_inject_writes_backup(image):
    macho.inject_dylib(image, "@executable_path/x.dylib")
    backup = image.with_suffix(image.suffix + ".orig")
    assert backup.is_file()
    assert backup.read_bytes() == build_macho()


def test_inject_without_padding_raises(tmp_path):
    p = tmp_path / "nopad"
    p.write_bytes(build_macho(padding=0))
    with pytest.raises(macho.NoPaddingError):
        macho.inject_dylib(p, "@executable_path/x.dylib", backup=False)


def test_rejects_32_bit(tmp_path):
    p = tmp_path / "fat"
    p.write_bytes(struct.pack("<II", MH_MAGIC_32, 0) + b"\x00" * 60)
    with pytest.raises(macho.NotMachOError):
        macho.parse(p)


def test_rejects_fat_binary(tmp_path):
    p = tmp_path / "fat"
    p.write_bytes(struct.pack(">I", 0xCAFEBABE) + b"\x00" * 60)
    with pytest.raises(macho.FatBinaryError):
        macho.parse(p)


def test_rejects_non_macho(tmp_path):
    p = tmp_path / "text"
    p.write_text("hello", encoding="utf-8")
    with pytest.raises(macho.NotMachOError):
        macho.parse(p)


def test_rejects_wrong_arch(tmp_path):
    header = struct.pack("<IIIIIIII", MH_MAGIC_64, 0x01000007, 0, 2, 0, 0, 0, 0)
    p = tmp_path / "x86"
    p.write_bytes(header + b"\x00" * 32)
    with pytest.raises(macho.UnsupportedFormatError):
        macho.parse(p)
