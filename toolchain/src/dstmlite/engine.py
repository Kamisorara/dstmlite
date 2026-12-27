"""Pinned official DST iOS engine baselines.

The binary itself is user supplied and never distributed. Only its version,
size and cryptographic digest are recorded here so injection fails loudly on
an unexpected engine build.
"""

from __future__ import annotations

import hashlib
import plistlib
import struct
import zipfile
from dataclasses import asdict, dataclass
from pathlib import Path

ENGINE_VERSION = "2.3.3"
ENGINE_BUILD = "2"
ENGINE_BUNDLE_ID = "com.playdigious.dst"
EXECUTABLE_PATH = "Payload/dontstarvetogether.app/dontstarvetogether"
INFO_PLIST_PATH = "Payload/dontstarvetogether.app/Info.plist"
MACHO_MAGIC_64 = 0xFEEDFACF
MACHO_EXECUTABLE = 2
CPU_TYPE_ARM64 = 0x0100000C
CHUNK = 1 << 20


class EngineError(Exception):
    """Base error for pinned engine verification."""


class NotAnIPAError(EngineError):
    """The supplied file is not a ZIP archive."""


class EngineBaselineError(EngineError):
    """The supplied engine does not match the pinned baseline."""


class UnknownEngineBaselineError(EngineError):
    """The requested engine version has no recorded baseline."""


@dataclass(frozen=True)
class EngineBaseline:
    version: str
    build: str
    bundle_id: str
    executable_path: str
    executable_size: int
    executable_sha256: str
    cryptid: int


@dataclass
class EngineVerification:
    path: Path
    kind: str
    ok: bool
    problems: list[str]
    size: int = 0
    sha256: str = ""


BASELINE_2_3_1 = EngineBaseline(
    version="2.3.1",
    build="0",
    bundle_id=ENGINE_BUNDLE_ID,
    executable_path=EXECUTABLE_PATH,
    executable_size=14_619_365,
    executable_sha256=(
        "88acb39f1fc9517e863587039c114d4c72efc1e8be82e5b7f5902208f82e6c44"
    ),
    cryptid=0,
)

BASELINE_2_3_3 = EngineBaseline(
    version=ENGINE_VERSION,
    build=ENGINE_BUILD,
    bundle_id=ENGINE_BUNDLE_ID,
    executable_path=EXECUTABLE_PATH,
    executable_size=14_829_952,
    executable_sha256=(
        "c3c1a71ab26a0cf6e32f2e9faa0f57d5bb4365733e9431c34ec237d58da5a6c0"
    ),
    cryptid=0,
)

ENGINE_BASELINES: dict[str, EngineBaseline] = {
    "2.3.1": BASELINE_2_3_1,
    "2.3.3": BASELINE_2_3_3,
}
DEFAULT_ENGINE_VERSION = "2.3.3"
OFFICIAL_BASELINE = ENGINE_BASELINES[DEFAULT_ENGINE_VERSION]


def baseline_for_version(version: str) -> EngineBaseline:
    """Return a recorded baseline; never invent one for unknown versions."""

    normalized = version.strip()
    if normalized not in ENGINE_BASELINES:
        raise UnknownEngineBaselineError(
            f"no recorded baseline for engine {normalized}; "
            "supported versions: " + ", ".join(sorted(ENGINE_BASELINES))
        )
    return ENGINE_BASELINES[normalized]


def _hash_stream(stream) -> tuple[int, str]:
    digest = hashlib.sha256()
    size = 0
    while True:
        block = stream.read(CHUNK)
        if not block:
            break
        size += len(block)
        digest.update(block)
    return size, digest.hexdigest()


def _macho_header(data: bytes) -> tuple[int, int, int]:
    if len(data) < 32:
        return 0, 0, 0
    magic, cputype, _cpusubtype, filetype = struct.unpack_from("<IiiI", data, 0)
    return magic, cputype, filetype


def verify_macho(
    path: str | Path,
    *,
    baseline: EngineBaseline = OFFICIAL_BASELINE,
) -> EngineVerification:
    """Verify a standalone engine binary against ``baseline``."""

    p = Path(path)
    result = EngineVerification(path=p, kind="macho", ok=True, problems=[])

    if not p.is_file():
        result.ok = False
        result.problems.append("file not found")
        return result

    with p.open("rb") as fh:
        header = fh.read(32)
        fh.seek(0)
        result.size, result.sha256 = _hash_stream(fh)

    magic, cputype, filetype = _macho_header(header)
    if magic != MACHO_MAGIC_64:
        result.ok = False
        result.problems.append(f"not a 64-bit Mach-O (magic={magic:#x})")
    if cputype != CPU_TYPE_ARM64:
        result.ok = False
        result.problems.append(f"not arm64 (cputype={cputype:#x})")
    if filetype != MACHO_EXECUTABLE:
        result.ok = False
        result.problems.append(f"not an executable (filetype={filetype})")

    if result.size != baseline.executable_size:
        result.ok = False
        result.problems.append(
            f"size mismatch: {result.size} != {baseline.executable_size}"
        )
    if result.sha256 != baseline.executable_sha256:
        result.ok = False
        result.problems.append("sha256 mismatch")

    return result


def verify_ipa(
    path: str | Path,
    *,
    baseline: EngineBaseline = OFFICIAL_BASELINE,
) -> EngineVerification:
    """Verify the engine and Info.plist inside a user-supplied IPA."""

    p = Path(path)
    result = EngineVerification(path=p, kind="ipa", ok=True, problems=[])

    if not p.is_file():
        result.ok = False
        result.problems.append("file not found")
        return result
    if not zipfile.is_zipfile(p):
        result.ok = False
        result.problems.append("not a ZIP/IPA container")
        return result

    try:
        with zipfile.ZipFile(p) as zf:
            names = set(zf.namelist())
            missing = [name for name in (
                baseline.executable_path,
                INFO_PLIST_PATH,
            ) if name not in names]
            if missing:
                result.ok = False
                result.problems.extend(f"missing: {name}" for name in missing)
                return result

            with zf.open(baseline.executable_path) as member:
                header = member.read(32)
                member.seek(0)
                result.size, result.sha256 = _hash_stream(member)

            plist_data = zf.read(INFO_PLIST_PATH)
    except (OSError, zipfile.BadZipFile, KeyError) as exc:
        result.ok = False
        result.problems.append(f"IPA read failed: {exc}")
        return result

    try:
        plist = plistlib.loads(plist_data)
    except plistlib.InvalidFileException:
        result.ok = False
        result.problems.append("Info.plist is invalid")
        return result

    magic, _cputype, filetype = _macho_header(header)
    if magic != MACHO_MAGIC_64 or filetype != MACHO_EXECUTABLE:
        result.ok = False
        result.problems.append("engine member is not an arm64 Mach-O executable")

    if result.size != baseline.executable_size:
        result.ok = False
        result.problems.append(
            f"engine size mismatch: {result.size} != {baseline.executable_size}"
        )
    if result.sha256 != baseline.executable_sha256:
        result.ok = False
        result.problems.append("engine sha256 mismatch")

    version = str(plist.get("CFBundleShortVersionString", ""))
    build = str(plist.get("CFBundleVersion", ""))
    bundle_id = str(plist.get("CFBundleIdentifier", ""))
    if version != baseline.version:
        result.problems.append(f"CFBundleShortVersionString mismatch: {version}")
    if build != baseline.build:
        result.problems.append(f"CFBundleVersion mismatch: {build}")
    if bundle_id != baseline.bundle_id:
        result.problems.append(f"CFBundleIdentifier mismatch: {bundle_id}")
    result.ok = result.ok and not result.problems

    return result


def baseline_payload(baseline: EngineBaseline = OFFICIAL_BASELINE) -> dict:
    return asdict(baseline)


def verification_payload(result: EngineVerification) -> dict:
    payload = asdict(result)
    payload["path"] = str(result.path)
    return payload
