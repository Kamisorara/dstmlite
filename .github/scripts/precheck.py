#!/usr/bin/env python3
"""Run the local checks that can execute without macOS."""

from __future__ import annotations

import argparse
import os
import plistlib
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
STUBS = ROOT / ".github" / "syntax-stubs"
OBJC_STRICT = [
    "-Werror=incompatible-pointer-types",
    "-Werror=incompatible-pointer-types-discards-qualifiers",
    "-Werror=implicit-function-declaration",
    "-Werror=return-type",
]
PLISTS = [
    ROOT / "app" / "Info.plist",
    ROOT / "app" / "launcher.entitlements",
]


def clang_command() -> list[str]:
    if sys.platform == "darwin" and shutil.which("xcrun"):
        sdk = subprocess.check_output(
            ["xcrun", "--sdk", "iphoneos", "--show-sdk-path"],
            cwd=ROOT,
            text=True,
        ).strip()
        return ["xcrun", "clang", "-target", "arm64-apple-ios15.0", "-isysroot", sdk]

    clang = shutil.which("clang")
    if clang is None:
        raise FileNotFoundError("clang is required for local syntax checks")
    return [
        clang,
        "-target",
        "arm64-apple-ios15.0",
        "-isystem",
        str(STUBS),
    ]


def run(label: str, args: list[str], *, cwd: Path | None = None) -> bool:
    printable = " ".join(args)
    print(f"[precheck] {label}: {printable}")
    result = subprocess.run(args, cwd=cwd or ROOT)
    if result.returncode == 0:
        print(f"[precheck] ok: {label}")
    else:
        print(f"[precheck] FAILED: {label}", file=sys.stderr)
    return result.returncode == 0


def syntax_objective_c(base: list[str]) -> bool:
    args = [
        *base,
        "-fsyntax-only",
        "-fobjc-arc",
        "-Wall",
        "-Wextra",
        *OBJC_STRICT,
    ]
    if sys.platform != "darwin":
        args.extend(["-isystem", str(STUBS)])

    files = sorted((ROOT / "app").glob("*.m"))
    files.extend(
        [
            ROOT / "inject" / "libdstmlauncher" / "dstm_launcher.m",
            ROOT / "inject" / "libdstmlauncher" / "dstm_pack_importer.m",
            ROOT / "inject" / "tests" / "dstm_pack_importer_test.m",
            ROOT / "inject" / "DSTModImport" / "ShareViewController.m",
        ]
    )
    return all(
        run(
            f"objc syntax {path.relative_to(ROOT).as_posix()}",
            [*args, str(path)],
        )
        for path in files
    )


def syntax_c(base: list[str]) -> bool:
    common = [
        *base,
        "-fsyntax-only",
        "-Wall",
        "-Wextra",
        "-Werror",
    ]
    if sys.platform != "darwin":
        common.extend(["-isystem", str(STUBS)])

    paths = [
        ROOT / "inject" / "changmods" / "changmods.c",
        ROOT / "inject" / "tests" / "changmods_test.c",
        ROOT / "inject" / "libdstmlauncher" / "dstm_zip.c",
        ROOT / "inject" / "tests" / "dstm_zip_test.c",
    ]
    return all(
        run(
            f"c syntax {path.relative_to(ROOT).as_posix()}",
            [*common, str(path)],
        )
        for path in paths
    )


def validate_plists() -> bool:
    ok = True
    for path in PLISTS:
        print(f"[precheck] plist parse: {path.relative_to(ROOT).as_posix()}")
        try:
            with path.open("rb") as fh:
                plistlib.load(fh)
        except Exception as exc:
            print(f"[precheck] FAILED: {exc}", file=sys.stderr)
            ok = False
        else:
            print("[precheck] ok: plist parse")
    return ok


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--skip-tests", action="store_true")
    parser.add_argument("--skip-python", action="store_true")
    options = parser.parse_args()

    failures: list[str] = []

    try:
        base = clang_command()
        if not syntax_c(base):
            failures.append("C syntax")
        if not syntax_objective_c(base):
            failures.append("Objective-C syntax")
    except FileNotFoundError as exc:
        print(f"[precheck] clang unavailable: {exc}", file=sys.stderr)
        return 2

    if not validate_plists():
        failures.append("plist")

    if not options.skip_python and not run(
        "python tests", [sys.executable, "-m", "pytest", "-q"], cwd=ROOT / "toolchain"
    ):
        failures.append("python tests")

    if shutil.which("git") and not run(
        "whitespace", ["git", "diff", "--check"]
    ):
        failures.append("whitespace")

    if failures:
        print("[precheck] failed: " + ", ".join(failures), file=sys.stderr)
        return 1

    print("[precheck] all local checks passed")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
