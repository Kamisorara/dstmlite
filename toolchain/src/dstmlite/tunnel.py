"""EasyTier tunnel configuration.

The original launcher embeds EasyTier and configures it with a listener pair
plus a UDP whitelist covering the usual DST ports. This module emits the same
shape so the generated config can be diffed against a known-good one.
"""

from __future__ import annotations
from dataclasses import dataclass, field
from pathlib import Path

DEFAULT_UDP_RANGE = "10998-11005"
DEFAULT_GAME_PORT = 10999

LISTENERS = ('"udp://0.0.0.0:0"', '"tcp://0.0.0.0:0"')


@dataclass
class PortForward:
    """A single local endpoint mapped onto a remote game port."""

    local_host: str
    local_port: int
    remote_host: str
    remote_port: int

    def render(self) -> str:
        return (
            f'{{ bind_addr = "{self.local_host}:{self.local_port}", '
            f'dst_addr = "{self.remote_host}:{self.remote_port}" }}'
        )


@dataclass
class TunnelConfig:
    """Renderable EasyTier configuration."""

    network_name: str = "dst-room"
    network_secret: str = ""
    udp_whitelist: tuple[str, ...] = (DEFAULT_UDP_RANGE,)
    forwards: list[PortForward] = field(default_factory=list)

    def to_toml(self) -> str:
        lines = [
            f'network_name = "{self.network_name}"',
            f'network_secret = "{self.network_secret}"',
            f"listeners = [{', '.join(LISTENERS)}]",
            f"udp_whitelist = [{', '.join(f'\"{r}\"' for r in self.udp_whitelist)}]",
        ]
        if self.forwards:
            lines.append("")
            lines.append("[[port_forwards]]")
            for i, fw in enumerate(self.forwards):
                if i:
                    lines.append("")
                    lines.append("[[port_forwards]]")
                lines.append(f"bind_addr = \"{fw.local_host}:{fw.local_port}\"")
                lines.append(f"dst_addr = \"{fw.remote_host}:{fw.remote_port}\"")
        return "\n".join(lines) + "\n"

    def write(self, path: str | Path) -> Path:
        out = Path(path)
        out.parent.mkdir(parents=True, exist_ok=True)
        out.write_text(self.to_toml(), encoding="utf-8")
        return out

    def local_endpoints(self) -> list[str]:
        return [f"{fw.local_host}:{fw.local_port}" for fw in self.forwards]


def build_for_room(
    remote_host: str,
    remote_port: int = DEFAULT_GAME_PORT,
    *,
    local_host: str = "127.0.0.1",
    local_port: int = DEFAULT_GAME_PORT,
    network_name: str = "dst-room",
    network_secret: str = "",
) -> TunnelConfig:
    """Build a config that maps a local port onto a remote game port."""

    return TunnelConfig(
        network_name=network_name,
        network_secret=network_secret,
        forwards=[
            PortForward(
                local_host=local_host,
                local_port=local_port,
                remote_host=remote_host,
                remote_port=remote_port,
            )
        ],
    )
