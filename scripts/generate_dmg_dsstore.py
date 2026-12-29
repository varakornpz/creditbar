#!/usr/bin/env python3
"""Generates or verifies Finder .DS_Store layout metadata for the styled CreditBar DMG installer.

Usage:
  Generate (headless fallback for CI, requires ds-store + mac-alias):
    generate_dmg_dsstore.py <mount_point> <app_name> <bg_file_name>

  Verify (readback check on mounted DMG; uses ds_store when installed or binary token check):
    generate_dmg_dsstore.py --verify <mount_point> <app_name> <bg_file_name>
"""

import os
import plistlib
import struct
import sys
from pathlib import Path

EXPECTED_APP_POS = (168, 184)
EXPECTED_APPS_POS = (432, 184)


def generate_dsstore(mount_point: Path, app_name: str, bg_file_name: str) -> int:
    try:
        from ds_store import DSStore
        from mac_alias import Alias
    except ImportError as exc:
        sys.stderr.write(f"ds_store/mac_alias unavailable: {exc}\n")
        return 2

    bg_path = mount_point / ".background" / bg_file_name
    if not bg_path.is_file():
        sys.stderr.write(f"Background image not found: {bg_path}\n")
        return 1

    ds_store_path = mount_point / ".DS_Store"
    if ds_store_path.exists():
        ds_store_path.unlink()

    alias = Alias.for_file(str(bg_path))
    alias_bytes = alias.to_bytes()

    # Window geometry: 600x380 canvas (+ 28pt macOS titlebar = 408pt total window height)
    bwsp = {
        "ContainerShowSidebar": False,
        "ShowPathbar": False,
        "ShowSidebar": False,
        "ShowStatusBar": False,
        "ShowTabView": False,
        "ShowToolbar": False,
        "SidebarWidth": 0,
        "WindowBounds": "{{160, 140}, {600, 408}}",
    }

    icvp = {
        "arrangeBy": "none",
        "backgroundImageAlias": alias_bytes,
        "backgroundType": 2,
        "gridOffsetX": 0.0,
        "gridOffsetY": 0.0,
        "gridSpacing": 100.0,
        "iconSize": 116.0,
        "labelOnBottom": True,
        "showIconPreview": True,
        "showItemInfo": False,
        "textSize": 12.0,
        "viewOptionsVersion": 1,
    }

    with DSStore.open(str(ds_store_path), "w+") as store:
        store["."]["vstl"] = ("type", b"icnv")
        store["."]["bwsp"] = ("blob", plistlib.dumps(bwsp, fmt=plistlib.FMT_BINARY))
        store["."]["icvp"] = ("blob", plistlib.dumps(icvp, fmt=plistlib.FMT_BINARY))
        store[app_name]["Iloc"] = EXPECTED_APP_POS
        store["Applications"]["Iloc"] = EXPECTED_APPS_POS

    os.chmod(ds_store_path, 0o644)
    print(f"Generated headless .DS_Store at {ds_store_path}")
    return 0


def _decode_plist_value(value):
    if isinstance(value, dict):
        return value
    if isinstance(value, tuple) and len(value) >= 2:
        value = value[1]
    if isinstance(value, (bytes, bytearray)):
        return plistlib.loads(value)
    raise TypeError(f"Unsupported .DS_Store plist value type: {type(value).__name__}")


def _extract_named_blob_plist(raw: bytes, tag: bytes):
    marker = tag + b"blob"
    pos = 0
    while True:
        idx = raw.find(marker, pos)
        if idx < 0 or idx + 12 > len(raw):
            return None
        blob_len = struct.unpack(">I", raw[idx + 8 : idx + 12])[0]
        start = idx + 12
        end = start + blob_len
        if 8 <= blob_len <= len(raw) and end <= len(raw):
            payload = raw[start:end]
            if payload.startswith(b"bplist00"):
                try:
                    parsed = plistlib.loads(payload)
                    if isinstance(parsed, dict):
                        return parsed
                except Exception:
                    pass
        pos = idx + 1


def _extract_iloc(raw: bytes, entry_name: str):
    encoded = entry_name.encode("utf-16-be")
    prefix = struct.pack(">I", len(entry_name)) + encoded + b"Ilocblob"
    idx = raw.find(prefix)
    if idx < 0:
        return None
    len_pos = idx + len(prefix)
    if len_pos + 12 > len(raw):
        return None
    blob_len = struct.unpack(">I", raw[len_pos : len_pos + 4])[0]
    if blob_len != 16 or len_pos + 4 + blob_len > len(raw):
        return None
    x, y = struct.unpack(">II", raw[len_pos + 4 : len_pos + 12])
    return (x, y)


def _validate_layout_values(app_name: str, app_loc, apps_loc, bwsp: dict, icvp: dict) -> int:
    if app_loc != EXPECTED_APP_POS or apps_loc != EXPECTED_APPS_POS:
        sys.stderr.write(
            f"Verify failed: unexpected icon coordinates (app={app_loc}, Applications={apps_loc})\n"
        )
        return 1
    if bwsp.get("ShowToolbar") is not False or bwsp.get("ShowSidebar") is not False:
        sys.stderr.write(f"Verify failed: unexpected window chrome in bwsp: {bwsp}\n")
        return 1
    if not bwsp.get("WindowBounds"):
        sys.stderr.write("Verify failed: bwsp missing WindowBounds\n")
        return 1
    if icvp.get("backgroundType") != 2 or not icvp.get("backgroundImageAlias"):
        sys.stderr.write("Verify failed: icvp missing background image alias\n")
        return 1
    if abs(float(icvp.get("iconSize", 0)) - 116.0) > 1.0:
        sys.stderr.write(f"Verify failed: unexpected iconSize {icvp.get('iconSize')}\n")
        return 1

    print(
        f"Verified .DS_Store layout: bounds={bwsp.get('WindowBounds')}, "
        f"{app_name}={app_loc}, Applications={apps_loc}, iconSize={icvp.get('iconSize')}"
    )
    return 0


def verify_dsstore(mount_point: Path, app_name: str, bg_file_name: str) -> int:
    ds_store_path = mount_point / ".DS_Store"
    bg_path = mount_point / ".background" / bg_file_name

    if not bg_path.is_file():
        sys.stderr.write(f"Verify failed: missing background image {bg_path}\n")
        return 1
    if not ds_store_path.is_file():
        sys.stderr.write(f"Verify failed: missing {ds_store_path}\n")
        return 1

    raw = ds_store_path.read_bytes()
    if len(raw) < 36 or raw[4:8] != b"Bud1":
        sys.stderr.write("Verify failed: .DS_Store does not have valid Bud1 header\n")
        return 1

    try:
        from ds_store import DSStore
    except ImportError:
        # Strict pure-stdlib Bud1 binary & embedded bplist00 verification (rejects fake placeholders).
        if len(raw) < 512 or raw[0:4] != b"\x00\x00\x00\x01":
            sys.stderr.write("Verify failed: .DS_Store is not a valid Bud1 version 1 file\n")
            return 1
        root_offset, root_size, root_offset2 = struct.unpack(">III", raw[8:20])
        if root_offset != root_offset2 or root_offset < 32 or root_size < 32 or 4 + root_offset + root_size > len(raw):
            sys.stderr.write("Verify failed: .DS_Store Bud1 allocator header is invalid\n")
            return 1

        bwsp = _extract_named_blob_plist(raw, b"bwsp")
        icvp = _extract_named_blob_plist(raw, b"icvp")
        app_loc = _extract_iloc(raw, app_name)
        apps_loc = _extract_iloc(raw, "Applications")
        if bwsp is None or icvp is None or app_loc is None or apps_loc is None:
            sys.stderr.write(
                f"Verify failed: .DS_Store missing valid plist/Iloc records "
                f"(bwsp={bwsp is not None}, icvp={icvp is not None}, app={app_loc}, Applications={apps_loc})\n"
            )
            return 1
        return _validate_layout_values(app_name, app_loc, apps_loc, bwsp, icvp)

    with DSStore.open(str(ds_store_path), "r") as store:
        app_loc = store[app_name]["Iloc"]
        apps_loc = store["Applications"]["Iloc"]
        bwsp = _decode_plist_value(store["."]["bwsp"])
        icvp = _decode_plist_value(store["."]["icvp"])

    return _validate_layout_values(app_name, app_loc, apps_loc, bwsp, icvp)


def main() -> int:
    if len(sys.argv) == 5 and sys.argv[1] == "--verify":
        return verify_dsstore(Path(sys.argv[2]).resolve(), sys.argv[3], sys.argv[4])
    if len(sys.argv) == 4:
        return generate_dsstore(Path(sys.argv[1]).resolve(), sys.argv[2], sys.argv[3])
    sys.stderr.write(
        "Usage: generate_dmg_dsstore.py [--verify] <mount_point> <app_name> <bg_file_name>\n"
    )
    return 1


if __name__ == "__main__":
    raise SystemExit(main())
