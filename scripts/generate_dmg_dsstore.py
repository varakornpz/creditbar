#!/usr/bin/env python3
"""Generates a Finder .DS_Store for the styled CreditBar DMG installer without requiring Finder GUI.

Used as a deterministic fallback on headless CI runners (such as GitHub Actions macos-15)
where AppleEvents to Finder may be denied or time out.
Requires `ds_store` and `mac_alias` (`pip install ds-store mac-alias`).
"""

import os
import plistlib
import sys
from pathlib import Path

try:
    from ds_store import DSStore
    from mac_alias import Alias
except ImportError as exc:
    sys.stderr.write(f"ds_store/mac_alias unavailable: {exc}\n")
    sys.exit(2)


def main() -> int:
    if len(sys.argv) != 4:
        sys.stderr.write("Usage: generate_dmg_dsstore.py <mount_point> <app_name> <bg_file_name>\n")
        return 1

    mount_point = Path(sys.argv[1]).resolve()
    app_name = sys.argv[2]
    bg_file_name = sys.argv[3]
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
        store[app_name]["Iloc"] = (168, 184)
        store["Applications"]["Iloc"] = (432, 184)

    os.chmod(ds_store_path, 0o644)
    print(f"Generated headless .DS_Store at {ds_store_path}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
