"""Room registry and auto-join state generation.

The generated Lua mirrors the shape recovered from the original launcher:

.. code-block:: lua

    return { ip="1.2.3.4", port=10999, password="pw", ts=1735123456, nonce="..." }
"""

from __future__ import annotations

import json
import secrets
import time
from dataclasses import asdict, dataclass, field
from pathlib import Path

AUTO_JOIN_LUA = "dstm_auto_join.lua"
ROOMS_JSON = "rooms.json"


@dataclass
class Room:
    """A joinable room as seen by the launcher."""

    id: str
    ip: str
    port: int
    name: str = ""
    password: str = ""
    # Local endpoint exposed by the tunnel, if one is in use.
    tunnel_host: str = ""
    tunnel_port: int = 0

    @property
    def connect_host(self) -> str:
        return self.tunnel_host or self.ip

    @property
    def connect_port(self) -> int:
        return self.tunnel_port or self.port


def _lua_quote(value: str) -> str:
    """Escape a Python string as a double-quoted Lua string."""

    out: list[str] = []
    for ch in value:
        if ch == '"':
            out.append('\\"')
        elif ch == "\\":
            out.append("\\\\")
        elif ch == "\n":
            out.append("\\n")
        elif ch == "\r":
            out.append("\\r")
        elif ch == "\t":
            out.append("\\t")
        elif ord(ch) < 0x20:
            out.append(f"\\{ord(ch):03d}")
        else:
            out.append(ch)
    return '"' + "".join(out) + '"'


def render_auto_join(room: Room, *, ts: int | None = None, nonce: str | None = None) -> str:
    """Render the Lua table the engine reads on launch."""

    ts = int(time.time()) if ts is None else ts
    nonce = secrets.token_hex(16) if nonce is None else nonce

    return (
        "return { "
        f"ip={_lua_quote(room.connect_host)}, "
        f"port={room.connect_port}, "
        f"password={_lua_quote(room.password)}, "
        f"ts={ts}, "
        f"nonce={_lua_quote(nonce)} "
        "}"
    )


def write_auto_join(
    room: Room,
    path: str | Path,
    *,
    ts: int | None = None,
    nonce: str | None = None,
) -> Path:
    out = Path(path)
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(
        render_auto_join(room, ts=ts, nonce=nonce) + "\n", encoding="utf-8"
    )
    return out


class RoomRegistry:
    """A JSON-backed list of known rooms."""

    def __init__(self, path: str | Path) -> None:
        self.path = Path(path)
        self.path.parent.mkdir(parents=True, exist_ok=True)
        self._rooms: list[Room] = []
        self._load()

    def _load(self) -> None:
        if not self.path.is_file():
            return
        raw = json.loads(self.path.read_text(encoding="utf-8"))
        self._rooms = [Room(**item) for item in raw.get("rooms", [])]

    def _save(self) -> None:
        self.path.write_text(
            json.dumps(
                {"rooms": [asdict(r) for r in self._rooms]},
                ensure_ascii=False,
                indent=2,
            )
            + "\n",
            encoding="utf-8",
        )

    def add(self, room: Room) -> Room:
        self._rooms = [r for r in self._rooms if r.id != room.id]
        self._rooms.append(room)
        self._save()
        return room

    def remove(self, room_id: str) -> bool:
        before = len(self._rooms)
        self._rooms = [r for r in self._rooms if r.id != room_id]
        changed = len(self._rooms) != before
        if changed:
            self._save()
        return changed

    def get(self, room_id: str) -> Room | None:
        return next((r for r in self._rooms if r.id == room_id), None)

    def all(self) -> list[Room]:
        return list(self._rooms)
