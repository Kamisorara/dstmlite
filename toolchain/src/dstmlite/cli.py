"""Command line entry point for dstmlite."""

from __future__ import annotations

import argparse
from dataclasses import asdict
import json
import sys

from . import (
    __version__,
    account,
    declare,
    dstpack,
    engine,
    macho,
    mods,
    room,
    tunnel,
    thin,
    version,
    workshop,
)


def _print(data) -> None:
    print(json.dumps(data, ensure_ascii=False, indent=2, default=str))


def _mod_summary(rec: mods.ModRecord) -> dict:
    info = rec.info
    return {
        "folder": rec.folder,
        "name": info.name if info else "",
        "version": info.version if info else "",
        "api_version": info.api_version if info else None,
        "client_only": info.client_only if info else None,
        "warnings": rec.warnings,
    }


def cmd_macho(args: argparse.Namespace) -> int:
    if args.action == "inject":
        before = macho.parse(args.path)
        after = macho.inject_dylib(args.path, args.dylib, backup=not args.no_backup)
        _print(
            {
                "path": str(after.path),
                "ncmds": [before.ncmds, after.ncmds],
                "sizeofcmds": [before.sizeofcmds, after.sizeofcmds],
                "dylibs": [len(before.dylibs), len(after.dylibs)],
                "padding": [before.padding, after.padding],
                "injected": args.dylib,
            }
        )
        return 0

    img = macho.parse(args.path)
    dylibs = [{"kind": d.kind, "path": d.path} for d in img.dylibs]
    _print(
        {
            "path": str(img.path),
            "arch": "arm64" if img.is_arm64 else hex(img.cputype),
            "filetype": img.filetype,
            "ncmds": img.ncmds,
            "sizeofcmds": img.sizeofcmds,
            "padding": img.padding,
            "size": img.file_size,
            "dylibs": dylibs,
        }
    )
    return 0


def cmd_pack(args: argparse.Namespace) -> int:
    if args.action == "pack":
        if not args.src or not args.out:
            raise ValueError("pack requires --src <data dir> and --out <file.dstpack>")
        build = args.build
        if build == "auto":
            build = dstpack.read_build_number(args.src) or "0"
        info = dstpack.pack(args.src, args.out, build=build)
        _print(
            {
                "path": str(info.path),
                "files": info.file_count,
                "bytes": info.total_size,
                "top_level": info.top_level(),
            }
        )
        return 0

    if args.action == "unpack":
        if not args.out:
            raise ValueError("unpack requires --out <directory>")
        count = dstpack.unpack(args.path, args.out)
        _print({"path": str(args.out), "extracted": count})
        return 0

    if args.action == "verify":
        res = dstpack.verify(args.path)
        _print(
            {
                "path": str(res.path),
                "ok": res.ok,
                "mode": res.mode,
                "checked": res.checked,
                "problems": res.problems[:20],
            }
        )
        return 0 if res.ok else 1

    info = dstpack.inspect(args.path)
    payload = {
        "path": str(info.path),
        "files": info.file_count,
        "bytes": info.total_size,
        "top_level": info.top_level(),
        "has_manifest": info.manifest is not None,
    }
    if info.manifest:
        payload["build"] = info.manifest.get("build")
    _print(payload)
    return 0


def cmd_mod(args: argparse.Namespace) -> int:
    if args.action == "import":
        rec = mods.import_zip(args.zip, args.root)
        _print(
            {
                "folder": rec.folder,
                "path": str(rec.path),
                "sha256": rec.sha256,
                "size": rec.size,
                "name": rec.info.name if rec.info else "",
                "version": rec.info.version if rec.info else "",
                "warnings": rec.warnings,
            }
        )
        return 0

    if args.action == "settings":
        records = mods.scan(args.root)
        path = mods.write_modsettings(records, args.out)
        _print({"path": str(path), "mods": [r.folder for r in records]})
        return 0

    if args.action == "check":
        records = mods.scan(args.root)
        issues = mods.validate(records)
        _print({"mods": len(records), "issues": issues})
        return 1 if issues else 0

    records = mods.scan(args.root)
    _print([_mod_summary(r) for r in records])
    return 0


def cmd_room(args: argparse.Namespace) -> int:
    registry = room.RoomRegistry(args.store)

    if args.action == "add":
        r = room.Room(
            id=args.id,
            ip=args.ip,
            port=args.port,
            name=args.name,
            password=args.password,
            tunnel_host=args.tunnel_host or "",
            tunnel_port=args.tunnel_port,
        )
        registry.add(r)
        _print({"added": r.id, "connect": f"{r.connect_host}:{r.connect_port}"})
        return 0

    if args.action == "remove":
        _print({"removed": registry.remove(args.id)})
        return 0

    if args.action == "autojoin":
        r = registry.get(args.id)
        if r is None:
            print(f"unknown room: {args.id}", file=sys.stderr)
            return 2
        path = room.write_auto_join(r, args.out, ts=args.ts, nonce=args.nonce)
        lua = room.render_auto_join(r, ts=args.ts, nonce=args.nonce)
        _print({"path": str(path), "lua": lua})
        return 0

    _print([r.__dict__ for r in registry.all()])
    return 0


def cmd_tunnel(args: argparse.Namespace) -> int:
    cfg = tunnel.build_for_room(
        args.remote_host,
        args.remote_port,
        local_host=args.local_host,
        local_port=args.local_port,
        network_name=args.network,
        network_secret=args.secret,
    )
    path = cfg.write(args.out)
    _print({"path": str(path), "endpoints": cfg.local_endpoints()})
    return 0


def cmd_version(args: argparse.Namespace) -> int:
    if args.action == "set":
        state = version.set_pc_version(
            args.dir,
            args.pc_version,
            pack_name=args.pack_name,
            pack_sha256=args.pack_sha256,
        )
        _print(state.__dict__)
        return 0

    state = version.read(args.dir)
    _print(state.__dict__)
    return 0


def cmd_account(args: argparse.Namespace) -> int:
    if args.action == "steam-url":
        if not args.value:
            raise ValueError("steam-url requires a return_to URL")
        _print({"url": account.build_steam_login_url(args.value, realm=args.realm)})
        return 0

    if args.action == "steam-verify":
        if not args.value:
            raise ValueError("steam-verify requires a callback URL")
        steam_id = account.verify_steam_callback(
            args.value,
            expected_return_to=args.allowed_return_to,
        )
        if args.state_dir:
            path = account.write_account_state(args.state_dir, steam_id)
            _print({"verified": True, "steam_id64": steam_id, "path": str(path)})
        else:
            _print({"verified": True, "steam_id64": steam_id})
        return 0

    if args.action == "steam-profile":
        if not args.value:
            raise ValueError("steam-profile requires a SteamID64")
        profile = account.fetch_steam_profile(args.value, api_key=args.api_key)
        _print(profile.__dict__)
        return 0

    if args.action == "steam-inventory":
        if not args.value:
            raise ValueError("steam-inventory requires a SteamID64")
        snapshot = account.fetch_steam_inventory(
            args.value,
            app_id=args.app_id,
            context_id=args.context_id,
            language=args.language,
            count=args.count,
        )
        _print(
            {
                "steam_id64": snapshot.steam_id64,
                "app_id": snapshot.app_id,
                "context_id": snapshot.context_id,
                "total_inventory_count": snapshot.total_inventory_count,
                "items": [asdict(item) for item in snapshot.items],
            }
        )
        return 0

    if args.action == "klei-url":
        _print({"login_url": account.KLEI_LOGIN_URL, "rewards_url": account.KLEI_REWARDS_URL})
        return 0

    state = account.read_account_state(args.dir)
    _print(state.__dict__ if state else {"state": None})
    return 0


def cmd_engine(args: argparse.Namespace) -> int:
    if args.action == "declare-dstpack":
        _print(declare.declare_dstpack(args.path))
        return 0

    if args.action == "thin":
        result = thin.thin_app(args.path, dry_run=args.dry_run)
        _print(thin.payload(result))
        return 0

    baseline = engine.baseline_for_version(args.baseline)
    if args.action == "show":
        _print(engine.baseline_payload(baseline))
        return 0

    if args.action == "verify":
        result = engine.verify_macho(args.path, baseline=baseline)
    else:
        result = engine.verify_ipa(args.path, baseline=baseline)

    _print(engine.verification_payload(result))
    return 0 if result.ok else 1


def cmd_workshop(args: argparse.Namespace) -> int:
    item = workshop.fetch_item_details(args.value, timeout=args.timeout)
    _print(workshop.payload(item))
    return 0


def build_parser() -> argparse.ArgumentParser:
    p = argparse.ArgumentParser(
        prog="dstmlite",
        description="Clean-room launcher toolchain for DST (bring your own IPA).",
    )
    p.add_argument("--version", action="version", version=__version__)
    sub = p.add_subparsers(dest="group", required=True)

    m = sub.add_parser("macho", help="inspect or patch a Mach-O image")
    m.add_argument("action", choices=["inspect", "inject"])
    m.add_argument("path")
    m.add_argument("--dylib", default="@executable_path/libdstmlauncher.dylib")
    m.add_argument("--no-backup", action="store_true")
    m.set_defaults(func=cmd_macho)

    k = sub.add_parser("pack", help="build, inspect, unpack or verify a .dstpack")
    k.add_argument("action", choices=["inspect", "pack", "unpack", "verify"])
    k.add_argument("path", nargs="?")
    k.add_argument("--src")
    k.add_argument("--out")
    k.add_argument(
        "--build",
        default="auto",
        help="build number for the manifest, or 'auto' to read data/version.txt",
    )
    k.set_defaults(func=cmd_pack)

    d = sub.add_parser("mod", help="import and manage PC mods")
    d.add_argument("action", choices=["import", "list", "settings", "check"])
    d.add_argument("zip", nargs="?")
    d.add_argument("--root", default="mods")
    d.add_argument("--out", default="modsettings.lua")
    d.set_defaults(func=cmd_mod)

    r = sub.add_parser("room", help="manage rooms and auto-join state")
    r.add_argument("action", choices=["add", "remove", "list", "autojoin"])
    r.add_argument("id", nargs="?")
    r.add_argument("--ip", default="")
    r.add_argument("--port", type=int, default=10999)
    r.add_argument("--name", default="")
    r.add_argument("--password", default="")
    r.add_argument("--tunnel-host", default="")
    r.add_argument("--tunnel-port", type=int, default=0)
    r.add_argument("--store", default="rooms.json")
    r.add_argument("--out", default="dstm_auto_join.lua")
    r.add_argument("--ts", type=int, default=None)
    r.add_argument("--nonce", default=None)
    r.set_defaults(func=cmd_room)

    t = sub.add_parser("tunnel", help="generate an EasyTier config")
    t.add_argument("action", choices=["config"])
    t.add_argument("remote_host")
    t.add_argument("remote_port", type=int, nargs="?", default=10999)
    t.add_argument("--local-host", default="127.0.0.1")
    t.add_argument("--local-port", type=int, default=10999)
    t.add_argument("--network", default="dst-room")
    t.add_argument("--secret", default="")
    t.add_argument("--out", default="easytier.toml")
    t.set_defaults(func=cmd_tunnel)

    v = sub.add_parser("version", help="show or set the PC build version")
    v.add_argument("action", choices=["show", "set"])
    v.add_argument("dir", nargs="?", default=".")
    v.add_argument("pc_version", nargs="?")
    v.add_argument("--pack-name", default="")
    v.add_argument("--pack-sha256", default="")
    v.set_defaults(func=cmd_version)

    a = sub.add_parser("account", help="Steam identity and Klei account state")
    a.add_argument("action", choices=[
        "steam-url", "steam-verify", "steam-profile", "steam-inventory",
        "klei-url", "state",
    ])
    a.add_argument("value", nargs="?", help="action-specific URL, callback or SteamID64")
    a.add_argument("--return-to")
    a.add_argument("--realm")
    a.add_argument("--allowed-return-to")
    a.add_argument("--api-key")
    a.add_argument("--state-dir", default="")
    a.add_argument("--dir", default=".")
    a.add_argument("--steam-id64")
    a.add_argument("--app-id", type=int, default=account.DST_APP_ID)
    a.add_argument("--context-id", default="2")
    a.add_argument("--language", default="english")
    a.add_argument("--count", type=int, default=2000)
    a.set_defaults(func=cmd_account)

    e = sub.add_parser("engine", help="show or verify a pinned engine baseline")
    e.add_argument(
        "action",
        choices=["show", "verify", "verify-ipa", "thin", "declare-dstpack"],
    )
    e.add_argument("path", nargs="?")
    e.add_argument("--dry-run", action="store_true")
    e.add_argument(
        "--baseline",
        choices=sorted(engine.ENGINE_BASELINES),
        default=engine.DEFAULT_ENGINE_VERSION,
    )
    e.set_defaults(func=cmd_engine)

    w = sub.add_parser("workshop", help="inspect public Steam Workshop metadata")
    w.add_argument("action", choices=["info"])
    w.add_argument("value", help="Workshop item ID or sharedfiles URL")
    w.add_argument("--timeout", type=float, default=20.0)
    w.set_defaults(func=cmd_workshop)

    return p


def main(argv: list[str] | None = None) -> int:
    args = build_parser().parse_args(argv)
    try:
        return args.func(args)
    except Exception as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
