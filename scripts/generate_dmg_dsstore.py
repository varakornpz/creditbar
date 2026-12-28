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
        # Pure-stdlib structural check when ds_store package is not installed locally
        required_tokens = [b"bwsp", b"icvp", b"Iloc", bg_file_name.encode("utf-8")]
        missing = [t.decode("utf-8", "ignore") for t in required_tokens if t not in raw]
        if missing:
            sys.stderr.write(f"Verify failed: .DS_Store missing required records: {missing}\n")
            return 1
        print(f"Verified .DS_Store binary structure ({len(raw)} bytes, background & icon layout present)")
        return 0

    with DSStore.open(str(ds_store_path), "r") as store:
        app_loc = store[app_name]["Iloc"]
        apps_loc = store["Applications"]["Iloc"]
        bwsp_blob = store["."]["bwsp"]
        icvp_blob = store["."]["icvp"]

    if app_loc != EXPECTED_APP_POS or apps_loc != EXPECTED_APPS_POS:
        sys.stderr.write(
            f"Verify failed: unexpected icon coordinates (app={app_loc}, Applications={apps_loc})\n"
        )
        return 1

    bwsp = plistlib.loads(bwsp_blob[1] if isinstance(bwsp_blob, tuple) else bwsp_blob)
    icvp = plistlib.loads(icvp_blob[1] if isinstance(icvp_blob, tuple) else icvp_blob)

    if bwsp.get("ShowToolbar") is not False or bwsp.get("ShowSidebar") is not False:
        sys.stderr.write(f"Verify failed: unexpected window chrome in bwsp: {bwsp}\n")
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
