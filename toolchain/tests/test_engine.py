from __future__ import annotations

import hashlib
import plistlib
import struct
import zipfile
import pytest

from dstmlite import engine


def build_macho_blob(content: bytes = b"engine") -> bytes:
    header = struct.pack(
        "<I i i I I I I I",
        engine.MACHO_MAGIC_64,
        engine.CPU_TYPE_ARM64,
        0,
        engine.MACHO_EXECUTABLE,
        0,
        0,
        0,
        0,
    )
    return header + content


def baseline_for(blob: bytes, version: str = "2.3.1") -> engine.EngineBaseline:
    return engine.EngineBaseline(
        version=version,
        build="0",
        bundle_id="com.playdigious.dst",
        executable_path=engine.EXECUTABLE_PATH,
        executable_size=len(blob),
        executable_sha256=hashlib.sha256(blob).hexdigest(),
        cryptid=0,
    )


def test_default_baseline_pins_decrypted_2_3_3():
    assert engine.DEFAULT_ENGINE_VERSION == "2.3.3"
    assert engine.OFFICIAL_BASELINE.version == "2.3.3"
    assert engine.OFFICIAL_BASELINE.build == "2"
    assert engine.OFFICIAL_BASELINE.bundle_id == "com.playdigious.dst"
    assert engine.OFFICIAL_BASELINE.executable_size == 14_829_952
    assert (
        engine.OFFICIAL_BASELINE.executable_sha256
        == "c3c1a71ab26a0cf6e32f2e9faa0f57d5bb4365733e9431c34ec237d58da5a6c0"
    )


def test_legacy_2_3_1_baseline_remains_selectable():
    baseline = engine.baseline_for_version("2.3.1")
    assert baseline is engine.BASELINE_2_3_1
    assert baseline.version == "2.3.1"
    assert baseline.build == "0"
    assert baseline.executable_size == 14_619_365


def test_unknown_baseline_is_rejected():
    with pytest.raises(engine.UnknownEngineBaselineError):
        engine.baseline_for_version("9.9.9")


def test_verify_macho_accepts_matching_baseline(tmp_path):
    blob = build_macho_blob()
    path = tmp_path / "engine"
    path.write_bytes(blob)

    result = engine.verify_macho(path, baseline=baseline_for(blob))
    assert result.ok
    assert result.size == len(blob)
    assert result.problems == []


def test_verify_macho_rejects_hash_mismatch(tmp_path):
    blob = build_macho_blob()
    path = tmp_path / "engine"
    path.write_bytes(blob)
    expected = baseline_for(blob)
    wrong = engine.EngineBaseline(
        version=expected.version,
        build=expected.build,
        bundle_id=expected.bundle_id,
        executable_path=expected.executable_path,
        executable_size=expected.executable_size,
        executable_sha256="0" * 64,
        cryptid=0,
    )

    result = engine.verify_macho(path, baseline=wrong)
    assert not result.ok
    assert "sha256 mismatch" in result.problems


def test_verify_ipa_accepts_matching_baseline(tmp_path):
    blob = build_macho_blob()
    plist = {
        "CFBundleShortVersionString": "2.3.1",
        "CFBundleVersion": "0",
        "CFBundleIdentifier": "com.playdigious.dst",
    }
    path = tmp_path / "engine.ipa"
    with zipfile.ZipFile(path, "w") as zf:
        zf.writestr(engine.INFO_PLIST_PATH, plistlib.dumps(plist))
        zf.writestr(engine.EXECUTABLE_PATH, blob)

    result = engine.verify_ipa(path, baseline=baseline_for(blob))
    assert result.ok
    assert result.problems == []


def test_verify_ipa_rejects_wrong_version(tmp_path):
    blob = build_macho_blob()
    plist = {
        "CFBundleShortVersionString": "2.3.3",
        "CFBundleVersion": "2",
        "CFBundleIdentifier": "com.playdigious.dst.pc",
    }
    path = tmp_path / "engine.ipa"
    with zipfile.ZipFile(path, "w") as zf:
        zf.writestr(engine.INFO_PLIST_PATH, plistlib.dumps(plist))
        zf.writestr(engine.EXECUTABLE_PATH, blob)

    result = engine.verify_ipa(path, baseline=baseline_for(blob))
    assert not result.ok
    assert any("CFBundleShortVersionString mismatch" in item for item in result.problems)


def test_verify_ipa_accepts_2_3_3_baseline(tmp_path):
    blob = build_macho_blob()
    baseline = engine.baseline_for_version("2.3.3")
    baseline = engine.EngineBaseline(
        version=baseline.version,
        build=baseline.build,
        bundle_id=baseline.bundle_id,
        executable_path=baseline.executable_path,
        executable_size=len(blob),
        executable_sha256=hashlib.sha256(blob).hexdigest(),
        cryptid=0,
    )
    plist = {
        "CFBundleShortVersionString": "2.3.3",
        "CFBundleVersion": "2",
        "CFBundleIdentifier": "com.playdigious.dst",
    }
    path = tmp_path / "engine.ipa"
    with zipfile.ZipFile(path, "w") as zf:
        zf.writestr(engine.INFO_PLIST_PATH, plistlib.dumps(plist))
        zf.writestr(engine.EXECUTABLE_PATH, blob)

    result = engine.verify_ipa(path, baseline=baseline)
    assert result.ok
    assert result.problems == []
