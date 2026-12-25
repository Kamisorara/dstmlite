"""PC build version state.

Three files are kept in sync so the state can be read by shell tooling
(``dstm-version.txt``), by Lua (``dstm_pc_version.lua``) and by this toolchain
(``version.json``).
"""

from __future__ import annotations

import json
from dataclasses import asdict, dataclass
from datetime import datetime, timezone
from pathlib import Path

VERSION_TXT = "dstm-version.txt"
VERSION_LUA = "dstm_pc_version.lua"
VERSION_JSON = "version.json"


@dataclass
class VersionState:
    """Which PC build the installed content pack corresponds to."""

    pc_version: str = "0"
    pack_name: str = ""
    pack_sha256: str = ""
    updated_at: str = ""

    def touch(self) -> None:
        self.updated_at = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def _lua_quote(value: str) -> str:
    return '"' + value.replace("\\", "\\\\").replace('"', '\\"') + '"'


def write(state: VersionState, directory: str | Path) -> Path:
    """Write all three version files into ``directory``."""

    out = Path(directory)
    out.mkdir(parents=True, exist_ok=True)

    (out / VERSION_TXT).write_text(state.pc_version + "\n", encoding="utf-8")

    lua = (
        "return {\n"
        f"    pc_version = {_lua_quote(state.pc_version)},\n"
        f"    pack_name = {_lua_quote(state.pack_name)},\n"
        f"    updated_at = {_lua_quote(state.updated_at)},\n"
        "}\n"
    )
    (out / VERSION_LUA).write_text(lua, encoding="utf-8")

    json_path = out / VERSION_JSON
    json_path.write_text(
        json.dumps(asdict(state), ensure_ascii=False, indent=2) + "\n",
        encoding="utf-8",
    )
    return json_path


def read(directory: str | Path) -> VersionState:
    """Load the version state, preferring ``version.json``."""

    out = Path(directory)
    json_path = out / VERSION_JSON
    if json_path.is_file():
        data = json.loads(json_path.read_text(encoding="utf-8"))
        return VersionState(**data)

    state = VersionState()
    txt = out / VERSION_TXT
    if txt.is_file():
        state.pc_version = txt.read_text(encoding="utf-8").strip()
    return state


def set_pc_version(
    directory: str | Path,
    pc_version: str,
    *,
    pack_name: str = "",
    pack_sha256: str = "",
) -> VersionState:
    """Convenience helper: build, stamp and persist a new state."""

    state = VersionState(
        pc_version=str(pc_version),
        pack_name=pack_name,
        pack_sha256=pack_sha256,
    )
    state.touch()
    write(state, directory)
    return state
