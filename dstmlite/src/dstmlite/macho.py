"""Minimal Mach-O reader and LC_LOAD_DYLIB injector.

Only the subset needed to add a dylib to a 64-bit Mach-O is implemented.
Fat binaries are rejected with a clear message: extract the arm64 slice first.
"""

from __future__ import annotations

import os
import shutil
import struct
from dataclasses import dataclass, field
from pathlib import Path

MH_MAGIC_64 = 0xFEEDFACF
FAT_MAGIC = 0xCAFEBABE
# The fat magic is stored big-endian, so a little-endian read sees it byteswapped.
FAT_MAGIC_SWAPPED = 0xBEBAFECA

LC_REQ_DYLD = 0x80000000
LC_LOAD_DYLIB = 0x0C
LC_LOAD_WEAK_DYLIB = 0x80000018
LC_REEXPORT_DYLIB = 0x8000001F
LC_ID_DYLIB = 0x0D

_DYLIB_LCMDS = {LC_LOAD_DYLIB, LC_LOAD_WEAK_DYLIB, LC_REEXPORT_DYLIB, LC_ID_DYLIB}

MH_MAGIC_SIZE = 32
LOAD_COMMAND_SIZE = 8
DYLIB_COMMAND_SIZE = 24
ALIGN = 8

CPU_TYPE_ARM64 = 0x0100000C


class MachOError(Exception):
    """Base error for Mach-O handling."""


class NotMachOError(MachOError):
    """The file is not a Mach-O image."""


class FatBinaryError(MachOError):
    """The file is a fat/universal binary; extract a single slice first."""


class UnsupportedFormatError(MachOError):
    """The Mach-O variant is not supported (e.g. 32-bit)."""


class NoPaddingError(MachOError):
    """Not enough zero padding after the load commands to inject a new one."""


@dataclass(frozen=True)
class DylibRef:
    """A dylib referenced by a load command."""

    cmd: int
    path: str

    @property
    def kind(self) -> str:
        return {
            LC_LOAD_DYLIB: "load",
            LC_LOAD_WEAK_DYLIB: "weak",
            LC_REEXPORT_DYLIB: "reexport",
            LC_ID_DYLIB: "id",
        }.get(self.cmd, hex(self.cmd))


@dataclass
class MachO:
    """Parsed view of a thin 64-bit Mach-O image."""

    path: Path
    cputype: int
    filetype: int
    ncmds: int
    sizeofcmds: int
    dylibs: list[DylibRef] = field(default_factory=list)
    padding: int = 0
    file_size: int = 0

    @property
    def dylib_paths(self) -> list[str]:
        return [d.path for d in self.dylibs]

    @property
    def is_arm64(self) -> bool:
        return self.cputype == CPU_TYPE_ARM64

    def has_dylib(self, path: str) -> bool:
        return any(d.path == path for d in self.dylibs)


def _read_cstring(buf: bytes, offset: int) -> str:
    end = buf.find(b"\x00", offset)
    if end < 0:
        end = len(buf)
    return buf[offset:end].decode("utf-8", "replace")


def parse(path: str | os.PathLike[str]) -> MachO:
    """Parse a thin 64-bit Mach-O and collect its dylib load commands."""

    p = Path(path)
    buf = p.read_bytes()
    if len(buf) < MH_MAGIC_SIZE:
        raise NotMachOError(f"{p} is too small to be a Mach-O image")

    magic = struct.unpack_from("<I", buf, 0)[0]
    if magic in (FAT_MAGIC, FAT_MAGIC_SWAPPED):
        raise FatBinaryError(
            f"{p} is a fat/universal binary; extract the arm64 slice first"
        )
    if magic != MH_MAGIC_64:
        raise NotMachOError(f"{p} is not a 64-bit Mach-O image (magic={magic:#x})")

    cputype, _cpusubtype, filetype, ncmds, sizeofcmds = struct.unpack_from(
        "<iiIII", buf, 4
    )
    if cputype != CPU_TYPE_ARM64:
        raise UnsupportedFormatError(
            f"{p} is not arm64 (cputype={cputype:#x}); this tool targets arm64 only"
        )

    image = MachO(
        path=p,
        cputype=cputype,
        filetype=filetype,
        ncmds=ncmds,
        sizeofcmds=sizeofcmds,
        file_size=len(buf),
    )

    offset = MH_MAGIC_SIZE
    end = MH_MAGIC_SIZE + sizeofcmds
    for _ in range(ncmds):
        if offset + LOAD_COMMAND_SIZE > end:
            break
        cmd, cmdsize = struct.unpack_from("<II", buf, offset)
        if cmdsize < LOAD_COMMAND_SIZE or offset + cmdsize > len(buf):
            raise MachOError(f"corrupt load command at offset {offset}")
        if cmd in _DYLIB_LCMDS and cmdsize >= DYLIB_COMMAND_SIZE:
            name_off = struct.unpack_from("<I", buf, offset + 8)[0]
            if name_off < cmdsize:
                image.dylibs.append(
                    DylibRef(cmd=cmd, path=_read_cstring(buf, offset + name_off))
                )
        offset += cmdsize

    first_nonzero = end
    while first_nonzero < len(buf) and buf[first_nonzero] == 0:
        first_nonzero += 1
    image.padding = max(0, first_nonzero - end)

    return image


def _command_size(path: str) -> int:
    raw = len(path.encode("utf-8")) + 1
    return -(-(DYLIB_COMMAND_SIZE + raw) // ALIGN) * ALIGN


def inject_dylib(
    path: str | os.PathLike[str],
    dylib_path: str,
    *,
    backup: bool = True,
) -> MachO:
    """Append an LC_LOAD_DYLIB for ``dylib_path`` into the image at ``path``.

    The new command is written into the zero padding that follows the existing
    load commands. If there is not enough padding the file is left untouched
    and :class:`NoPaddingError` is raised. Any existing code signature is
    invalidated by this edit and must be redone on macOS.
    """

    p = Path(path)
    image = parse(p)

    if image.has_dylib(dylib_path):
        return image

    cmdsize = _command_size(dylib_path)
    if image.padding < cmdsize:
        raise NoPaddingError(
            f"{p.name}: need {cmdsize} bytes of padding, only {image.padding} available; "
            "this image needs a __TEXT shift, which this tool does not perform"
        )

    if backup:
        shutil.copy2(p, p.with_suffix(p.suffix + ".orig"))

    buf = bytearray(p.read_bytes())
    at = MH_MAGIC_SIZE + image.sizeofcmds

    struct.pack_into(
        "<IIIIII",
        buf,
        at,
        LC_LOAD_DYLIB,
        cmdsize,
        DYLIB_COMMAND_SIZE,
        0,
        0,
        0,
    )
    encoded = dylib_path.encode("utf-8") + b"\x00"
    buf[at + DYLIB_COMMAND_SIZE : at + DYLIB_COMMAND_SIZE + len(encoded)] = encoded

    struct.pack_into("<II", buf, 16, image.ncmds + 1, image.sizeofcmds + cmdsize)

    tmp = p.with_suffix(p.suffix + ".tmp")
    tmp.write_bytes(bytes(buf))
    os.replace(tmp, p)

    return parse(p)
