"""Read, build and verify ``.dstpack`` resource containers.

An original DSTM pack is a plain ZIP resource tree with no integrity metadata.
This module keeps that readable and adds an *optional* ``manifest.json`` for
packs built here, so verification degrades gracefully:

* manifest present -> per-file SHA-256 comparison;
* manifest absent  -> ZIP CRC check only.
"""

from __future__ import annotations

import hashlib
import json
import os
import zipfile
from dataclasses import dataclass, field
from datetime import datetime, timezone
from pathlib import Path

MANIFEST_NAME = "manifest.json"
FORMAT_NAME = "dstpack"
FORMAT_VERSION = 1
CHUNK = 1 << 20

# Platform-bound bundles that must never travel with a resource pack:
#   scripts.zip  - the iOS engine runs its own script set
#   shaders.zip  - shader binaries are platform specific
PLATFORM_FILES = (
    "databundles/scripts.zip",
    "databundles/shaders.zip",
)
#
# PC-tree stubs and tooling leftovers. The mobile engine reads klump.zip and
# hashes.txt from its own bundle, so a PC stub in the sandbox would shadow it;
# *.dstbak files are DSTM-PC launcher backups, not game content.
STUB_FILES = (
    "databundles/klump.zip",
    "databundles/hashes.txt",
    "scripts_readme.txt",
    "unsafedata_readme.txt",
)
BACKUP_SUFFIXES = (".dstbak", ".bak")


class PackError(Exception):
    """Base error for dstpack handling."""


class NotAPackError(PackError):
    """The file is not a ZIP container."""


class VerifyError(PackError):
    """Verification failed."""


@dataclass(frozen=True)
class PackEntry:
    path: str
    size: int
    compressed: int
    crc: int


@dataclass
class PackInfo:
    path: Path
    entries: list[PackEntry] = field(default_factory=list)
    manifest: dict | None = None

    @property
    def file_count(self) -> int:
        return len(self.entries)

    @property
    def total_size(self) -> int:
        return sum(e.size for e in self.entries)

    def top_level(self) -> dict[str, int]:
        counts: dict[str, int] = {}
        for e in self.entries:
            head = e.path.split("/", 1)[0]
            counts[head] = counts.get(head, 0) + 1
        return counts


@dataclass
class VerifyResult:
    path: Path
    ok: bool
    mode: str
    checked: int = 0
    problems: list[str] = field(default_factory=list)


def _open(path: str | os.PathLike[str]) -> zipfile.ZipFile:
    p = Path(path)
    if not zipfile.is_zipfile(p):
        raise NotAPackError(f"{p} is not a ZIP container")
    return zipfile.ZipFile(p)


def inspect(path: str | os.PathLike[str]) -> PackInfo:
    """Read the central directory only; safe on multi-gigabyte packs."""

    p = Path(path)
    with _open(p) as zf:
        info = PackInfo(path=p)
        for zi in zf.infolist():
            # The manifest is metadata, not a resource entry.
            if zi.is_dir() or zi.filename == MANIFEST_NAME:
                continue
            info.entries.append(
                PackEntry(
                    path=zi.filename,
                    size=zi.file_size,
                    compressed=zi.compress_size,
                    crc=zi.CRC,
                )
            )
        if MANIFEST_NAME in zf.namelist():
            info.manifest = json.loads(zf.read(MANIFEST_NAME))
    return info


def _sha256_of(zf: zipfile.ZipFile, name: str) -> str:
    h = hashlib.sha256()
    with zf.open(name) as fh:
        while True:
            block = fh.read(CHUNK)
            if not block:
                break
            h.update(block)
    return h.hexdigest()


def verify(path: str | os.PathLike[str]) -> VerifyResult:
    """Verify integrity, preferring the manifest when one exists."""

    p = Path(path)
    result = VerifyResult(path=p, ok=True, mode="manifest")

    with _open(p) as zf:
        bad_crc = zf.testzip()
        if bad_crc is not None:
            result.ok = False
            result.problems.append(f"CRC mismatch: {bad_crc}")

        if MANIFEST_NAME not in zf.namelist():
            result.mode = "crc-only"
            result.checked = len(zf.namelist())
            return result

        manifest = json.loads(zf.read(MANIFEST_NAME))
        expected = {f["path"]: f for f in manifest.get("files", [])}
        actual = {n for n in zf.namelist() if n != MANIFEST_NAME}

        for missing in sorted(set(expected) - actual):
            result.problems.append(f"missing: {missing}")
        for extra in sorted(actual - set(expected)):
            result.problems.append(f"unexpected: {extra}")

        for name in sorted(set(expected) & actual):
            want = expected[name]
            got_size = zf.getinfo(name).file_size
            if got_size != want["size"]:
                result.problems.append(
                    f"size mismatch: {name} {got_size} != {want['size']}"
                )
                continue
            got_hash = _sha256_of(zf, name)
            if got_hash != want["sha256"]:
                result.problems.append(f"hash mismatch: {name}")
            result.checked += 1

    result.ok = not result.problems
    return result


def pack(
    src: str | os.PathLike[str],
    dst: str | os.PathLike[str],
    *,
    build: str = "0",
    exclude_dirs: tuple[str, ...] = ("haptics", "unsafedata"),
    exclude_files: tuple[str, ...] = PLATFORM_FILES + STUB_FILES,
    exclude_backup_suffixes: tuple[str, ...] = BACKUP_SUFFIXES,
) -> PackInfo:
    """Build a pack from a DST ``data`` directory, appending a manifest."""

    root = Path(src)
    if not root.is_dir():
        raise PackError(f"{root} is not a directory")

    out = Path(dst)
    out.parent.mkdir(parents=True, exist_ok=True)

    files: list[Path] = []
    for dirpath, dirnames, filenames in os.walk(root):
        dirnames[:] = sorted(d for d in dirnames if d not in exclude_dirs)
        for name in sorted(filenames):
            fp = Path(dirpath) / name
            relative = fp.relative_to(root).as_posix()
            if relative in exclude_files:
                continue
            if name.endswith(exclude_backup_suffixes):
                continue
            files.append(fp)

    manifest_files = []
    with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED, allowZip64=True) as zf:
        for fp in files:
            arcname = fp.relative_to(root).as_posix()
            h = hashlib.sha256()
            with fp.open("rb") as fh:
                while True:
                    block = fh.read(CHUNK)
                    if not block:
                        break
                    h.update(block)
            manifest_files.append(
                {"path": arcname, "size": fp.stat().st_size, "sha256": h.hexdigest()}
            )
            zf.write(fp, arcname)

        manifest = {
            "format": FORMAT_NAME,
            "version": FORMAT_VERSION,
            "build": str(build),
            "created": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
            "file_count": len(manifest_files),
            "files": manifest_files,
        }
        zf.writestr(MANIFEST_NAME, json.dumps(manifest, ensure_ascii=False, indent=2))

    return inspect(out)


def unpack(path: str | os.PathLike[str], dst: str | os.PathLike[str]) -> int:
    """Extract a pack, skipping the manifest. Returns the file count."""

    p = Path(path)
    out = Path(dst)
    out.mkdir(parents=True, exist_ok=True)

    count = 0
    with _open(p) as zf:
        for zi in zf.infolist():
            if zi.is_dir() or zi.filename == MANIFEST_NAME:
                continue
            zf.extract(zi, out)
            count += 1
    return count


def read_build_number(data_dir: str | os.PathLike[str]) -> str | None:
    """Read the Klei build number from a PC ``data/version.txt``.

    Returns None when the file is absent, which keeps the tool usable on
    partial trees.
    """

    p = Path(data_dir) / "version.txt"
    if not p.is_file():
        return None
    text = p.read_text(encoding="utf-8", errors="replace").strip()
    return text or None
