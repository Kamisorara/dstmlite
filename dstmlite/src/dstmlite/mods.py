"""PC mod import, ``modinfo.lua`` parsing and ``modsettings.lua`` generation.

``modinfo.lua`` is a Lua file, not a data format, so this module ships a small
literal parser. It handles the subset actually used by mod authors: comments,
quoted and long strings, numbers, booleans, nil and nested tables. Anything
that is a genuine expression (function calls, arithmetic) is reported as
unresolved rather than crashing the import.
"""

from __future__ import annotations

import hashlib
import os
import re
import zipfile
from dataclasses import dataclass, field
from pathlib import Path

MODINFO = "modinfo.lua"
MODSETTINGS = "modsettings.lua"
MODMAIN = "modmain.lua"

_WORKSHOP_RE = re.compile(r"^\d+$")


class ModError(Exception):
    """Base error for mod handling."""


class NotAModError(ModError):
    """The archive does not look like a DST mod."""


class LuaParseError(ModError):
    """The Lua literal could not be parsed."""


@dataclass
class LuaTable:
    """A Lua table with both array and hash parts."""

    array: list = field(default_factory=list)
    hash: dict = field(default_factory=dict)


class _LuaLiteral:
    """Recursive-descent parser for Lua literal values."""

    def __init__(self, text: str) -> None:
        self.s = text
        self.i = 0

    # -- lexing helpers -------------------------------------------------
    def _skip_ws(self) -> None:
        s, n = self.s, len(self.s)
        while self.i < n:
            c = s[self.i]
            if c in " \t\r\n":
                self.i += 1
            elif s.startswith("--", self.i):
                if s.startswith("--[[", self.i):
                    end = s.find("]]", self.i + 4)
                    self.i = n if end < 0 else end + 2
                else:
                    nl = s.find("\n", self.i)
                    self.i = n if nl < 0 else nl + 1
            else:
                break

    def _peek(self) -> str:
        self._skip_ws()
        return self.s[self.i] if self.i < len(self.s) else ""

    def _expect(self, ch: str) -> None:
        if self._peek() != ch:
            raise LuaParseError(
                f"expected {ch!r} at offset {self.i}, got {self.s[self.i:self.i+10]!r}"
            )
        self.i += 1

    # -- value parsing --------------------------------------------------
    def value(self):
        c = self._peek()
        if c in "\"'":
            return self._string(c)
        if c == "[" and self._is_long_bracket(self.s, self.i):
            return self._long_string()
        if c == "{":
            return self._table()
        if c.isdigit() or c in "-.":
            return self._number()
        word = self._word()
        if word == "true":
            return True
        if word == "false":
            return False
        if word == "nil":
            return None
        raise LuaParseError(f"non-literal value {word!r} at offset {self.i}")

    def _string(self, quote: str) -> str:
        self.i += 1
        out: list[str] = []
        while self.i < len(self.s):
            c = self.s[self.i]
            if c == quote:
                self.i += 1
                return "".join(out)
            if c == "\\":
                self.i += 1
                esc = self.s[self.i] if self.i < len(self.s) else ""
                out.append(
                    {"n": "\n", "t": "\t", "r": "\r", '"': '"', "'": "'"}.get(
                        esc, esc
                    )
                )
                self.i += 1
            else:
                out.append(c)
                self.i += 1
        raise LuaParseError("unterminated string")

    @staticmethod
    def _is_long_bracket(s: str, at: int) -> bool:
        """True when ``at`` opens a Lua long bracket such as ``[[`` or ``[=[``."""

        j = at + 1
        while j < len(s) and s[j] == "=":
            j += 1
        return j < len(s) and s[j] == "["

    def _long_string(self) -> str:
        j = self.i + 1
        level = 0
        while j < len(self.s) and self.s[j] == "=":
            level += 1
            j += 1
        body_start = j + 1
        close = "]" + "=" * level + "]"
        end = self.s.find(close, body_start)
        if end < 0:
            raise LuaParseError("unterminated long string")
        self.i = end + len(close)
        body = self.s[body_start:end]
        # Lua drops a leading newline right after the opening bracket.
        return body[1:] if body.startswith("\n") else body

    def _number(self):
        self._skip_ws()
        m = re.match(r"-?0[xX][0-9a-fA-F]+|-?\d+\.?\d*(?:[eE][+-]?\d+)?", self.s[self.i :])
        if not m:
            raise LuaParseError(f"bad number at offset {self.i}")
        token = m.group(0)
        self.i += len(token)
        if token.lower().startswith(("0x", "-0x")):
            return int(token, 16)
        if any(ch in token for ch in ".eE"):
            return float(token)
        return int(token)

    def _word(self) -> str:
        self._skip_ws()
        m = re.match(r"[A-Za-z_][A-Za-z0-9_]*", self.s[self.i :])
        if not m:
            return ""
        self.i += m.end()
        return m.group(0)

    def _table(self):
        self._expect("{")
        array: list = []
        hash_: dict = {}
        while True:
            c = self._peek()
            if c == "}":
                self.i += 1
                break
            if c == "," or c == ";":
                self.i += 1
                continue
            if c == "[":
                self.i += 1
                key = self.value()
                self._expect("]")
                self._expect("=")
                hash_[key] = self.value()
            else:
                save = self.i
                word = self._word()
                if word and self._peek() == "=":
                    self.i += 1
                    hash_[word] = self.value()
                else:
                    self.i = save
                    array.append(self.value())

        if array and not hash_:
            return array
        if hash_ and not array:
            return hash_
        return LuaTable(array=array, hash=hash_)


def parse_lua_literals(text: str) -> dict:
    """Parse top-level ``name = literal`` assignments into a dict."""

    parser = _LuaLiteral(text)
    out: dict = {}
    while True:
        c = parser._peek()
        if not c:
            break
        if c in ",;":
            parser.i += 1
            continue
        word = parser._word()
        if not word:
            raise LuaParseError(f"unexpected {c!r} at offset {parser.i}")
        parser._expect("=")
        out[word] = parser.value()
    return out


@dataclass
class ModInfo:
    folder: str
    name: str
    author: str
    version: str
    description: str
    api_version: int | None
    dst_compatible: bool | None
    client_only: bool | None
    server_only: bool | None
    all_clients_require: bool | None
    raw: dict = field(default_factory=dict)
    unresolved: list[str] = field(default_factory=list)


@dataclass
class ModRecord:
    folder: str
    path: Path
    sha256: str
    size: int
    info: ModInfo | None
    warnings: list[str] = field(default_factory=list)


def _as_bool(value) -> bool | None:
    return value if isinstance(value, bool) else None


def parse_modinfo(text: str) -> ModInfo:
    """Parse a ``modinfo.lua`` body into a :class:`ModInfo`."""

    try:
        data = parse_lua_literals(text)
    except LuaParseError:
        data = {}
        unresolved = ["modinfo.lua"]
    else:
        unresolved = []

    def _s(key: str) -> str:
        v = data.get(key)
        return v if isinstance(v, str) else ""

    api = data.get("api_version")
    return ModInfo(
        folder="",
        name=_s("name"),
        author=_s("author"),
        version=_s("version"),
        description=_s("description"),
        api_version=api if isinstance(api, int) else None,
        dst_compatible=_as_bool(data.get("dst_compatible")),
        client_only=_as_bool(data.get("client_only_mod")),
        server_only=_as_bool(data.get("server_only_mod")),
        all_clients_require=_as_bool(data.get("all_clients_require_mod")),
        raw=data,
        unresolved=unresolved,
    )


def _dir_sha256(root: Path) -> tuple[str, int]:
    h = hashlib.sha256()
    total = 0
    for dirpath, _dirnames, filenames in os.walk(root):
        for name in sorted(filenames):
            fp = Path(dirpath) / name
            rel = fp.relative_to(root).as_posix().encode()
            h.update(rel)
            with fp.open("rb") as fh:
                while True:
                    block = fh.read(1 << 20)
                    if not block:
                        break
                    total += len(block)
                    h.update(block)
    return h.hexdigest(), total


def _find_modinfo(extract_root: Path) -> Path | None:
    if (extract_root / MODINFO).is_file():
        return extract_root / MODINFO
    for dirpath, dirnames, filenames in os.walk(extract_root):
        depth = len(Path(dirpath).relative_to(extract_root).parts)
        if depth > 2:
            dirnames[:] = []
            continue
        if MODINFO in filenames:
            return Path(dirpath) / MODINFO
    return None


def import_zip(zip_path: str | os.PathLike[str], mods_root: str | os.PathLike[str]) -> ModRecord:
    """Extract a mod archive into ``mods_root`` and index it."""

    zp = Path(zip_path)
    root = Path(mods_root)
    root.mkdir(parents=True, exist_ok=True)

    if not zipfile.is_zipfile(zp):
        raise NotAModError(f"{zp} is not a ZIP archive")

    with zipfile.ZipFile(zp) as zf:
        staged = root / f".incoming-{zp.stem}"
        if staged.exists():
            raise ModError(f"stale staging directory in the way: {staged}")
        staged.mkdir(parents=True)
        try:
            zf.extractall(staged)
            found = _find_modinfo(staged)
            if found is None:
                raise NotAModError(f"no {MODINFO} found in {zp.name}")
            mod_dir = found.parent
            folder = mod_dir.name
            final = root / folder
            if final.exists():
                raise ModError(f"mod already installed: {folder}")
            mod_dir.replace(final)
        finally:
            if staged.exists():
                for p in sorted(staged.rglob("*"), reverse=True):
                    p.unlink() if p.is_file() else p.rmdir()
                staged.rmdir()

    digest, size = _dir_sha256(final)
    info = parse_modinfo((final / MODINFO).read_text(encoding="utf-8", errors="replace"))
    info.folder = folder

    record = ModRecord(
        folder=folder, path=final, sha256=digest, size=size, info=info
    )
    if info.name == "":
        record.warnings.append("modinfo.lua has no name field")
    if info.api_version is None:
        record.warnings.append("api_version missing or non-literal")
    return record


def scan(mods_root: str | os.PathLike[str]) -> list[ModRecord]:
    """Index every mod directory under ``mods_root``."""

    root = Path(mods_root)
    if not root.is_dir():
        return []

    records: list[ModRecord] = []
    for child in sorted(root.iterdir()):
        if not child.is_dir() or child.name.startswith("."):
            continue
        modinfo = child / MODINFO
        if not modinfo.is_file():
            continue
        digest, size = _dir_sha256(child)
        info = parse_modinfo(modinfo.read_text(encoding="utf-8", errors="replace"))
        info.folder = child.name
        records.append(
            ModRecord(folder=child.name, path=child, sha256=digest, size=size, info=info)
        )
    return records


def write_modsettings(records: list[ModRecord], path: str | os.PathLike[str]) -> Path:
    """Write a ``modsettings.lua`` that force-enables the given mods."""

    out = Path(path)
    out.parent.mkdir(parents=True, exist_ok=True)
    lines = [
        "-- Generated by dstmlite. ForceEnableMod makes the mod load in every",
        "-- world regardless of per-world modoverrides.lua settings.",
    ]
    for rec in records:
        folder = rec.folder
        ident = f"workshop-{folder}" if _WORKSHOP_RE.match(folder) else folder
        lines.append(f'ForceEnableMod("{ident}")')
    out.write_text("\n".join(lines) + "\n", encoding="utf-8")
    return out


def validate(records: list[ModRecord]) -> dict[str, list[str]]:
    """Report per-mod compatibility problems without mutating anything."""

    issues: dict[str, list[str]] = {}
    for rec in records:
        problems = list(rec.warnings)
        info = rec.info
        if info is not None:
            if info.dst_compatible is False:
                problems.append("declares dst_compatible = false")
            if info.api_version is not None and info.api_version < 10:
                problems.append(f"old api_version {info.api_version} (DST expects >= 10)")
            if info.client_only and info.server_only:
                problems.append("both client_only_mod and server_only_mod set")
        if problems:
            issues[rec.folder] = problems
    return issues
