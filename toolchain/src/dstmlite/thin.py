"""Build a DSTM-style thin base package from an extracted .app bundle.

The IPA keeps the iOS engine and the compact platform-owned data, while all
loose media is expected to arrive at runtime through an imported
``.dstpack``. ``data/databundles`` (the mobile aggregate bundles, including
the engine's own scripts.zip and shaders.zip) and the boot splash are
platform files that must never be replaced by a PC pack.
"""

from __future__ import annotations

import os
import shutil
from dataclasses import dataclass, field
from pathlib import Path

DATA_DIR = "data"
KEEP_CHILDREN = frozenset({"databundles", "splash_screen_mobile.tex"})


class ThinError(Exception):
    """Base error for thinning."""


class NotAnAppError(ThinError):
    """The given path is not an app bundle with a data directory."""


@dataclass
class ThinResult:
    """What a thin pass removed and what it deliberately kept."""

    app_dir: Path
    removed_files: list[str] = field(default_factory=list)
    removed_bytes: int = 0
    kept_files: int = 0
    kept_bytes: int = 0
    dry_run: bool = False

    @property
    def removed_count(self) -> int:
        return len(self.removed_files)


def payload(result: ThinResult) -> dict:
    return {
        "app_dir": str(result.app_dir),
        "dry_run": result.dry_run,
        "removed_count": len(result.removed_files),
        "removed_files": result.removed_files,
        "removed_bytes": result.removed_bytes,
        "kept_files": result.kept_files,
        "kept_bytes": result.kept_bytes,
    }


def _stats(root: Path) -> tuple[int, int]:
    count = 0
    total = 0
    for path in root.rglob("*"):
        if path.is_file():
            count += 1
            total += path.stat().st_size
    return count, total


def thin_app(
    app_dir: str | os.PathLike[str], *, dry_run: bool = False
) -> ThinResult:
    """Remove non-platform media under ``app_dir/data``.

    With ``dry_run`` the summary is computed but nothing is deleted.
    """

    root = Path(app_dir)
    data = root / DATA_DIR
    if not data.is_dir():
        raise NotAnAppError(f"{root} is not an app bundle with a data/ directory")

    result = ThinResult(app_dir=root, dry_run=dry_run)
    for child in sorted(data.iterdir()):
        if child.name in KEEP_CHILDREN:
            if child.is_dir():
                count, total = _stats(child)
            else:
                count, total = 1, child.stat().st_size
            result.kept_files += count
            result.kept_bytes += total
            continue

        if child.is_dir():
            count, total = _stats(child)
            result.removed_files.extend(
                str(path.relative_to(root).as_posix())
                for path in sorted(child.rglob("*"))
                if path.is_file()
            )
            result.removed_bytes += total
            if not dry_run:
                shutil.rmtree(child)
        else:
            result.removed_files.append(str(child.relative_to(root).as_posix()))
            result.removed_bytes += child.stat().st_size
            if not dry_run:
                child.unlink()
    return result
