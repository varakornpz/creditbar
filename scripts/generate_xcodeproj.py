#!/usr/bin/env python3
"""
Deterministic generator for CreditBar.xcodeproj.
Builds three native macOS targets:
  1. CreditBarCore (Static Library)
  2. CreditBar (macOS SwiftUI App: Menu Bar + Dashboard + Settings)
  3. CreditBarWidgetExtension (macOS WidgetKit Desktop Widget embedded in CreditBar.app)
"""

from __future__ import annotations

import hashlib
import os
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PROJECT_DIR = ROOT / "CreditBar.xcodeproj"


def uid(seed: str) -> str:
    """Generates a deterministic 24-char uppercase hex Xcode object ID."""
    return hashlib.sha1(seed.encode("utf-8")).hexdigest()[:24].upper()


def collect_files(rel_dir: str, ext: str) -> list[str]:
    base = ROOT / rel_dir
    files = sorted(
        str(p.relative_to(ROOT)).replace("\\", "/")
        for p in base.rglob(f"*{ext}")
        if p.is_file()
    )
    return files


def main() -> None:
    core_sources = collect_files("Sources/CreditBarCore", ".swift")
    app_sources = collect_files("Sources/CreditBarApp", ".swift")
    widget_sources = collect_files("Sources/CreditBarWidget", ".swift")

    presets_resource = "Sources/CreditBarCore/Resources/default-presets.json"
    provider_icon_svgs = collect_files("Sources/CreditBarCore/Resources/ProviderIcons", ".svg")
    app_icon_icns = "Sources/CreditBarApp/Resources/AppIcon.icns"
    menu_bar_icon_svg = "Sources/CreditBarApp/Resources/MenuBarIcon.svg"
    app_info_plist = "Sources/CreditBarApp/Resources/Info.plist"
    app_entitlements = "Sources/CreditBarApp/Resources/CreditBar.entitlements"
    widget_info_plist = "Sources/CreditBarWidget/Resources/Info.plist"
    widget_entitlements = "Sources/CreditBarWidget/Resources/CreditBarWidget.entitlements"

    # File references
    all_files = (
        core_sources
        + app_sources
        + widget_sources
        + [presets_resource]
        + provider_icon_svgs
        + [
            app_icon_icns,
            menu_bar_icon_svg,
            app_info_plist,
            app_entitlements,
            widget_info_plist,
            widget_entitlements,
        ]
    )

    file_ref_ids: dict[str, str] = {path: uid(f"fileref:{path}") for path in all_files}

    # Product references
    prod_core = uid("product:libCreditBarCore.a")
    prod_app = uid("product:CreditBar.app")
    prod_widget = uid("product:CreditBarWidgetExtension.appex")

    # Build files
    def make_build_files(prefix: str, paths: list[str]) -> list[tuple[str, str]]:
        return [(uid(f"buildfile:{prefix}:{p}"), p) for p in paths]

    core_build_sources = make_build_files("core-src", core_sources)
    app_build_sources = make_build_files("app-src", app_sources)
    widget_build_sources = make_build_files("widget-src", widget_sources)

    bf_app_presets = uid("buildfile:app-res:default-presets.json")
    bf_app_icon_icns = uid("buildfile:app-res:AppIcon.icns")
    bf_menu_bar_icon = uid("buildfile:app-res:MenuBarIcon.svg")
    bf_widget_presets = uid("buildfile:widget-res:default-presets.json")
    app_icon_build_files = make_build_files("app-icon", provider_icon_svgs)
    widget_icon_build_files = make_build_files("widget-icon", provider_icon_svgs)
    bf_app_link_core = uid("buildfile:app-link:libCreditBarCore.a")
    bf_widget_link_core = uid("buildfile:widget-link:libCreditBarCore.a")
    bf_embed_widget = uid("buildfile:app-embed:CreditBarWidgetExtension.appex")

    # Build phases
    phase_core_sources = uid("phase:core:sources")
    phase_core_frameworks = uid("phase:core:frameworks")

    phase_app_sources = uid("phase:app:sources")
    phase_app_frameworks = uid("phase:app:frameworks")
    phase_app_resources = uid("phase:app:resources")
    phase_app_embed_ext = uid("phase:app:embed-ext")

    phase_widget_sources = uid("phase:widget:sources")
    phase_widget_frameworks = uid("phase:widget:frameworks")
    phase_widget_resources = uid("phase:widget:resources")

    # Targets
    target_core = uid("target:CreditBarCore")
    target_app = uid("target:CreditBar")
    target_widget = uid("target:CreditBarWidgetExtension")

    # Target dependencies & container proxies
    proxy_core_for_app = uid("proxy:core-for-app")
    dep_core_for_app = uid("dep:core-for-app")

    proxy_core_for_widget = uid("proxy:core-for-widget")
    dep_core_for_widget = uid("dep:core-for-widget")

    proxy_widget_for_app = uid("proxy:widget-for-app")
    dep_widget_for_app = uid("dep:widget-for-app")

    # Groups
    grp_root = uid("group:root")
    grp_sources = uid("group:Sources")
    grp_core = uid("group:CreditBarCore")
    grp_app = uid("group:CreditBarApp")
    grp_widget = uid("group:CreditBarWidget")
    grp_products = uid("group:Products")

    # Configurations
    project_id = uid("project:CreditBar")
    cfg_proj_debug = uid("cfg:proj:Debug")
    cfg_proj_release = uid("cfg:proj:Release")
    cfg_list_proj = uid("cfglist:proj")

    cfg_core_debug = uid("cfg:core:Debug")
    cfg_core_release = uid("cfg:core:Release")
    cfg_list_core = uid("cfglist:core")

    cfg_app_debug = uid("cfg:app:Debug")
    cfg_app_release = uid("cfg:app:Release")
    cfg_list_app = uid("cfglist:app")

    cfg_widget_debug = uid("cfg:widget:Debug")
    cfg_widget_release = uid("cfg:widget:Release")
    cfg_list_widget = uid("cfglist:widget")

    def file_type_for(path: str) -> str:
        if path.endswith(".swift"):
            return "sourcecode.swift"
        if path.endswith(".json"):
            return "text.json"
        if path.endswith(".svg"):
            return "text.xml"
        if path.endswith(".icns"):
            return "image.icns"
        if path.endswith(".plist"):
            return "text.plist.xml"
        if path.endswith(".entitlements"):
            return "text.plist.entitlements"
        return "text"

    # Build PBXBuildFile section
    build_file_lines: list[str] = []
    for bf_id, path in core_build_sources + app_build_sources + widget_build_sources:
        name = Path(path).name
        build_file_lines.append(
            f"\t\t{bf_id} /* {name} in Sources */ = {{isa = PBXBuildFile; fileRef = {file_ref_ids[path]} /* {name} */; }};"
        )
    build_file_lines.append(
        f"\t\t{bf_app_presets} /* default-presets.json in Resources */ = {{isa = PBXBuildFile; fileRef = {file_ref_ids[presets_resource]} /* default-presets.json */; }};"
    )
    build_file_lines.append(
        f"\t\t{bf_app_icon_icns} /* AppIcon.icns in Resources */ = {{isa = PBXBuildFile; fileRef = {file_ref_ids[app_icon_icns]} /* AppIcon.icns */; }};"
    )
    build_file_lines.append(
        f"\t\t{bf_menu_bar_icon} /* MenuBarIcon.svg in Resources */ = {{isa = PBXBuildFile; fileRef = {file_ref_ids[menu_bar_icon_svg]} /* MenuBarIcon.svg */; }};"
    )
    build_file_lines.append(
        f"\t\t{bf_widget_presets} /* default-presets.json in Resources */ = {{isa = PBXBuildFile; fileRef = {file_ref_ids[presets_resource]} /* default-presets.json */; }};"
    )
    for bf_id, path in app_icon_build_files + widget_icon_build_files:
        name = Path(path).name
        build_file_lines.append(
            f"\t\t{bf_id} /* {name} in Resources */ = {{isa = PBXBuildFile; fileRef = {file_ref_ids[path]} /* {name} */; }};"
        )
    build_file_lines.append(
        f"\t\t{bf_app_link_core} /* libCreditBarCore.a in Frameworks */ = {{isa = PBXBuildFile; fileRef = {prod_core} /* libCreditBarCore.a */; }};"
    )
    build_file_lines.append(
        f"\t\t{bf_widget_link_core} /* libCreditBarCore.a in Frameworks */ = {{isa = PBXBuildFile; fileRef = {prod_core} /* libCreditBarCore.a */; }};"
    )
    build_file_lines.append(
        f"\t\t{bf_embed_widget} /* CreditBarWidgetExtension.appex in Embed Foundation Extensions */ = {{isa = PBXBuildFile; fileRef = {prod_widget} /* CreditBarWidgetExtension.appex */; settings = {{ATTRIBUTES = (RemoveHeadersOnCopy, ); }}; }};"
    )

    # Build PBXFileReference section
    file_ref_lines: list[str] = []
    for path in all_files:
        name = Path(path).name
        ftype = file_type_for(path)
        file_ref_lines.append(
            f'\t\t{file_ref_ids[path]} /* {name} */ = {{isa = PBXFileReference; lastKnownFileType = {ftype}; name = "{name}"; path = "{path}"; sourceTree = SOURCE_ROOT; }};'
        )
    file_ref_lines.append(
        f'\t\t{prod_core} /* libCreditBarCore.a */ = {{isa = PBXFileReference; explicitFileType = archive.ar; includeInIndex = 0; path = libCreditBarCore.a; sourceTree = BUILT_PRODUCTS_DIR; }};'
    )
    file_ref_lines.append(
        f'\t\t{prod_app} /* CreditBar.app */ = {{isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = CreditBar.app; sourceTree = BUILT_PRODUCTS_DIR; }};'
    )
    file_ref_lines.append(
        f'\t\t{prod_widget} /* CreditBarWidgetExtension.appex */ = {{isa = PBXFileReference; explicitFileType = "wrapper.app-extension"; includeInIndex = 0; path = CreditBarWidgetExtension.appex; sourceTree = BUILT_PRODUCTS_DIR; }};'
    )

    def format_id_list(pairs: list[tuple[str, str]]) -> str:
        return "\n".join(f"\t\t\t\t{bf_id} /* {Path(path).name} */," for bf_id, path in pairs)

    def format_group_children(paths: list[str]) -> str:
        return "\n".join(
            f"\t\t\t\t{file_ref_ids[p]} /* {Path(p).name} */," for p in paths
        )

    pbxproj = f"""// !$*UTF8*$!
{{
\tarchiveVersion = 1;
\tclasses = {{
\t}};
\tobjectVersion = 56;
\tobjects = {{

/* Begin PBXBuildFile section */
{chr(10).join(build_file_lines)}
/* End PBXBuildFile section */

/* Begin PBXContainerItemProxy section */
\t\t{proxy_core_for_app} /* PBXContainerItemProxy */ = {{
\t\t\tisa = PBXContainerItemProxy;
\t\t\tcontainerPortal = {project_id} /* Project object */;
\t\t\tproxyType = 1;
\t\t\tremoteGlobalIDString = {target_core};
\t\t\tremoteInfo = CreditBarCore;
\t\t}};
\t\t{proxy_core_for_widget} /* PBXContainerItemProxy */ = {{
\t\t\tisa = PBXContainerItemProxy;
\t\t\tcontainerPortal = {project_id} /* Project object */;
\t\t\tproxyType = 1;
\t\t\tremoteGlobalIDString = {target_core};
\t\t\tremoteInfo = CreditBarCore;
\t\t}};
\t\t{proxy_widget_for_app} /* PBXContainerItemProxy */ = {{
\t\t\tisa = PBXContainerItemProxy;
\t\t\tcontainerPortal = {project_id} /* Project object */;
\t\t\tproxyType = 1;
\t\t\tremoteGlobalIDString = {target_widget};
\t\t\tremoteInfo = CreditBarWidgetExtension;
\t\t}};
/* End PBXContainerItemProxy section */

/* Begin PBXCopyFilesBuildPhase section */
\t\t{phase_app_embed_ext} /* Embed Foundation Extensions */ = {{
\t\t\tisa = PBXCopyFilesBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tdstPath = "";
\t\t\tdstSubfolderSpec = 13;
\t\t\tfiles = (
\t\t\t\t{bf_embed_widget} /* CreditBarWidgetExtension.appex in Embed Foundation Extensions */,
\t\t\t);
\t\t\tname = "Embed Foundation Extensions";
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};
/* End PBXCopyFilesBuildPhase section */

/* Begin PBXFileReference section */
{chr(10).join(file_ref_lines)}
/* End PBXFileReference section */

/* Begin PBXFrameworksBuildPhase section */
\t\t{phase_core_frameworks} /* Frameworks */ = {{
\t\t\tisa = PBXFrameworksBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};
\t\t{phase_app_frameworks} /* Frameworks */ = {{
\t\t\tisa = PBXFrameworksBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
\t\t\t\t{bf_app_link_core} /* libCreditBarCore.a in Frameworks */,
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};
\t\t{phase_widget_frameworks} /* Frameworks */ = {{
\t\t\tisa = PBXFrameworksBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
\t\t\t\t{bf_widget_link_core} /* libCreditBarCore.a in Frameworks */,
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};
/* End PBXFrameworksBuildPhase section */

/* Begin PBXGroup section */
\t\t{grp_root} = {{
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
\t\t\t\t{grp_sources} /* Sources */,
\t\t\t\t{grp_products} /* Products */,
\t\t\t);
\t\t\tsourceTree = "<group>";
\t\t}};
\t\t{grp_sources} /* Sources */ = {{
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
\t\t\t\t{grp_core} /* CreditBarCore */,
\t\t\t\t{grp_app} /* CreditBarApp */,
\t\t\t\t{grp_widget} /* CreditBarWidget */,
\t\t\t);
\t\t\tname = Sources;
\t\t\tsourceTree = "<group>";
\t\t}};
\t\t{grp_core} /* CreditBarCore */ = {{
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
{format_group_children(core_sources + [presets_resource] + provider_icon_svgs)}
\t\t\t);
\t\t\tname = CreditBarCore;
\t\t\tsourceTree = "<group>";
\t\t}};
\t\t{grp_app} /* CreditBarApp */ = {{
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
{format_group_children(app_sources + [app_icon_icns, menu_bar_icon_svg, app_info_plist, app_entitlements])}
\t\t\t);
\t\t\tname = CreditBarApp;
\t\t\tsourceTree = "<group>";
\t\t}};
\t\t{grp_widget} /* CreditBarWidget */ = {{
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
{format_group_children(widget_sources + [widget_info_plist, widget_entitlements])}
\t\t\t);
\t\t\tname = CreditBarWidget;
\t\t\tsourceTree = "<group>";
\t\t}};
\t\t{grp_products} /* Products */ = {{
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
\t\t\t\t{prod_core} /* libCreditBarCore.a */,
\t\t\t\t{prod_app} /* CreditBar.app */,
\t\t\t\t{prod_widget} /* CreditBarWidgetExtension.appex */,
\t\t\t);
\t\t\tname = Products;
\t\t\tsourceTree = "<group>";
\t\t}};
/* End PBXGroup section */

/* Begin PBXNativeTarget section */
\t\t{target_core} /* CreditBarCore */ = {{
\t\t\tisa = PBXNativeTarget;
\t\t\tbuildConfigurationList = {cfg_list_core} /* Build configuration list for PBXNativeTarget "CreditBarCore" */;
\t\t\tbuildPhases = (
\t\t\t\t{phase_core_sources} /* Sources */,
\t\t\t\t{phase_core_frameworks} /* Frameworks */,
\t\t\t);
\t\t\tbuildRules = (
\t\t\t);
\t\t\tdependencies = (
\t\t\t);
\t\t\tname = CreditBarCore;
\t\t\tproductName = CreditBarCore;
\t\t\tproductReference = {prod_core} /* libCreditBarCore.a */;
\t\t\tproductType = "com.apple.product-type.library.static";
\t\t}};
\t\t{target_app} /* CreditBar */ = {{
\t\t\tisa = PBXNativeTarget;
\t\t\tbuildConfigurationList = {cfg_list_app} /* Build configuration list for PBXNativeTarget "CreditBar" */;
\t\t\tbuildPhases = (
\t\t\t\t{phase_app_sources} /* Sources */,
\t\t\t\t{phase_app_frameworks} /* Frameworks */,
\t\t\t\t{phase_app_resources} /* Resources */,
\t\t\t\t{phase_app_embed_ext} /* Embed Foundation Extensions */,
\t\t\t);
\t\t\tbuildRules = (
\t\t\t);
\t\t\tdependencies = (
\t\t\t\t{dep_core_for_app} /* PBXTargetDependency */,
\t\t\t\t{dep_widget_for_app} /* PBXTargetDependency */,
\t\t\t);
\t\t\tname = CreditBar;
\t\t\tproductName = CreditBar;
\t\t\tproductReference = {prod_app} /* CreditBar.app */;
\t\t\tproductType = "com.apple.product-type.application";
\t\t}};
\t\t{target_widget} /* CreditBarWidgetExtension */ = {{
\t\t\tisa = PBXNativeTarget;
\t\t\tbuildConfigurationList = {cfg_list_widget} /* Build configuration list for PBXNativeTarget "CreditBarWidgetExtension" */;
\t\t\tbuildPhases = (
\t\t\t\t{phase_widget_sources} /* Sources */,
\t\t\t\t{phase_widget_frameworks} /* Frameworks */,
\t\t\t\t{phase_widget_resources} /* Resources */,
\t\t\t);
\t\t\tbuildRules = (
\t\t\t);
\t\t\tdependencies = (
\t\t\t\t{dep_core_for_widget} /* PBXTargetDependency */,
\t\t\t);
\t\t\tname = CreditBarWidgetExtension;
\t\t\tproductName = CreditBarWidgetExtension;
\t\t\tproductReference = {prod_widget} /* CreditBarWidgetExtension.appex */;
\t\t\tproductType = "com.apple.product-type.app-extension";
\t\t}};
/* End PBXNativeTarget section */

/* Begin PBXProject section */
\t\t{project_id} /* Project object */ = {{
\t\t\tisa = PBXProject;
\t\t\tattributes = {{
\t\t\t\tBuildIndependentTargetsInParallel = 1;
\t\t\t\tLastSwiftUpdateCheck = 1600;
\t\t\t\tLastUpgradeCheck = 1600;
\t\t\t}};
\t\t\tbuildConfigurationList = {cfg_list_proj} /* Build configuration list for PBXProject "CreditBar" */;
\t\t\tcompatibilityVersion = "Xcode 14.0";
\t\t\tdevelopmentRegion = en;
\t\t\thasScannedForEncodings = 0;
\t\t\tknownRegions = (
\t\t\t\ten,
\t\t\t\tBase,
\t\t\t);
\t\t\tmainGroup = {grp_root};
\t\t\tproductRefGroup = {grp_products} /* Products */;
\t\t\tprojectDirPath = "";
\t\t\tprojectRoot = "";
\t\t\ttargets = (
\t\t\t\t{target_core} /* CreditBarCore */,
\t\t\t\t{target_app} /* CreditBar */,
\t\t\t\t{target_widget} /* CreditBarWidgetExtension */,
\t\t\t);
\t\t}};
/* End PBXProject section */

/* Begin PBXResourcesBuildPhase section */
\t\t{phase_app_resources} /* Resources */ = {{
\t\t\tisa = PBXResourcesBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
\t\t\t\t{bf_app_presets} /* default-presets.json in Resources */,
\t\t\t\t{bf_app_icon_icns} /* AppIcon.icns in Resources */,
\t\t\t\t{bf_menu_bar_icon} /* MenuBarIcon.svg in Resources */,
{format_id_list(app_icon_build_files)}
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};
\t\t{phase_widget_resources} /* Resources */ = {{
\t\t\tisa = PBXResourcesBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
\t\t\t\t{bf_widget_presets} /* default-presets.json in Resources */,
{format_id_list(widget_icon_build_files)}
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};
/* End PBXResourcesBuildPhase section */

/* Begin PBXSourcesBuildPhase section */
\t\t{phase_core_sources} /* Sources */ = {{
\t\t\tisa = PBXSourcesBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
{format_id_list(core_build_sources)}
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};
\t\t{phase_app_sources} /* Sources */ = {{
\t\t\tisa = PBXSourcesBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
{format_id_list(app_build_sources)}
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};
\t\t{phase_widget_sources} /* Sources */ = {{
\t\t\tisa = PBXSourcesBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
{format_id_list(widget_build_sources)}
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};
/* End PBXSourcesBuildPhase section */

/* Begin PBXTargetDependency section */
\t\t{dep_core_for_app} /* PBXTargetDependency */ = {{
\t\t\tisa = PBXTargetDependency;
\t\t\ttarget = {target_core} /* CreditBarCore */;
\t\t\ttargetProxy = {proxy_core_for_app} /* PBXContainerItemProxy */;
\t\t}};
\t\t{dep_core_for_widget} /* PBXTargetDependency */ = {{
\t\t\tisa = PBXTargetDependency;
\t\t\ttarget = {target_core} /* CreditBarCore */;
\t\t\ttargetProxy = {proxy_core_for_widget} /* PBXContainerItemProxy */;
\t\t}};
\t\t{dep_widget_for_app} /* PBXTargetDependency */ = {{
\t\t\tisa = PBXTargetDependency;
\t\t\ttarget = {target_widget} /* CreditBarWidgetExtension */;
\t\t\ttargetProxy = {proxy_widget_for_app} /* PBXContainerItemProxy */;
\t\t}};
/* End PBXTargetDependency section */

/* Begin XCBuildConfiguration section */
\t\t{cfg_proj_debug} /* Debug */ = {{
\t\t\tisa = XCBuildConfiguration;
\t\t\tbuildSettings = {{
\t\t\t\tALWAYS_SEARCH_USER_PATHS = NO;
\t\t\t\tCLANG_ENABLE_MODULES = YES;
\t\t\t\tCLANG_ENABLE_OBJC_ARC = YES;
\t\t\t\tCODE_SIGN_IDENTITY = "-";
\t\t\t\tCOPY_PHASE_STRIP = NO;
\t\t\t\tDEBUG_INFORMATION_FORMAT = dwarf;
\t\t\t\tENABLE_STRICT_OBJC_MSGSEND = YES;
\t\t\t\tGCC_OPTIMIZATION_LEVEL = 0;
\t\t\t\tMACOSX_DEPLOYMENT_TARGET = 14.0;
\t\t\t\tMTL_ENABLE_DEBUG_INFO = INCLUDE_SOURCE;
\t\t\t\tONLY_ACTIVE_ARCH = YES;
\t\t\t\tSDKROOT = macosx;
\t\t\t\tSWIFT_ACTIVE_COMPILATION_CONDITIONS = "DEBUG $(inherited)";
\t\t\t\tSWIFT_OPTIMIZATION_LEVEL = "-Onone";
\t\t\t\tSWIFT_VERSION = 6.0;
\t\t\t}};
\t\t\tname = Debug;
\t\t}};
\t\t{cfg_proj_release} /* Release */ = {{
\t\t\tisa = XCBuildConfiguration;
\t\t\tbuildSettings = {{
\t\t\t\tALWAYS_SEARCH_USER_PATHS = NO;
\t\t\t\tCLANG_ENABLE_MODULES = YES;
\t\t\t\tCLANG_ENABLE_OBJC_ARC = YES;
\t\t\t\tCODE_SIGN_IDENTITY = "-";
\t\t\t\tCODE_SIGN_INJECT_BASE_ENTITLEMENTS = NO;
\t\t\t\tCOPY_PHASE_STRIP = NO;
\t\t\t\tDEAD_CODE_STRIPPING = YES;
\t\t\t\tDEBUG_INFORMATION_FORMAT = "dwarf-with-dsym";
\t\t\t\tENABLE_NS_ASSERTIONS = NO;
\t\t\t\tENABLE_STRICT_OBJC_MSGSEND = YES;
\t\t\t\tMACOSX_DEPLOYMENT_TARGET = 14.0;
\t\t\t\tSDKROOT = macosx;
\t\t\t\tSWIFT_COMPILATION_MODE = wholemodule;
\t\t\t\tSWIFT_VERSION = 6.0;
\t\t\t}};
\t\t\tname = Release;
\t\t}};
\t\t{cfg_core_debug} /* Debug */ = {{
\t\t\tisa = XCBuildConfiguration;
\t\t\tbuildSettings = {{
\t\t\t\tPRODUCT_NAME = CreditBarCore;
\t\t\t\tSKIP_INSTALL = YES;
\t\t\t}};
\t\t\tname = Debug;
\t\t}};
\t\t{cfg_core_release} /* Release */ = {{
\t\t\tisa = XCBuildConfiguration;
\t\t\tbuildSettings = {{
\t\t\t\tPRODUCT_NAME = CreditBarCore;
\t\t\t\tSKIP_INSTALL = YES;
\t\t\t}};
\t\t\tname = Release;
\t\t}};
\t\t{cfg_app_debug} /* Debug */ = {{
\t\t\tisa = XCBuildConfiguration;
\t\t\tbuildSettings = {{
\t\t\t\tCODE_SIGN_ENTITLEMENTS = "{app_entitlements}";
\t\t\t\tCODE_SIGN_IDENTITY = "-";
\t\t\t\tCOMBINE_HIDPI_IMAGES = YES;
\t\t\t\tCREDITBAR_SEMVER = 0.1.0;
\t\t\t\tCURRENT_PROJECT_VERSION = 1;
\t\t\t\tGENERATE_INFOPLIST_FILE = NO;
\t\t\t\tINFOPLIST_FILE = "{app_info_plist}";
\t\t\t\tLD_RUNPATH_SEARCH_PATHS = (
\t\t\t\t\t"$(inherited)",
\t\t\t\t\t"@executable_path/../Frameworks",
\t\t\t\t);
\t\t\t\tMARKETING_VERSION = 0.1.0;
\t\t\t\tPRODUCT_BUNDLE_IDENTIFIER = com.creditbar.app;
\t\t\t\tPRODUCT_NAME = CreditBar;
\t\t\t}};
\t\t\tname = Debug;
\t\t}};
\t\t{cfg_app_release} /* Release */ = {{
\t\t\tisa = XCBuildConfiguration;
\t\t\tbuildSettings = {{
\t\t\t\tCODE_SIGN_ENTITLEMENTS = "{app_entitlements}";
\t\t\t\tCODE_SIGN_IDENTITY = "-";
\t\t\t\tCODE_SIGN_INJECT_BASE_ENTITLEMENTS = NO;
\t\t\t\tCOMBINE_HIDPI_IMAGES = YES;
\t\t\t\tCREDITBAR_SEMVER = 0.1.0;
\t\t\t\tCURRENT_PROJECT_VERSION = 1;
\t\t\t\tGENERATE_INFOPLIST_FILE = NO;
\t\t\t\tINFOPLIST_FILE = "{app_info_plist}";
\t\t\t\tLD_RUNPATH_SEARCH_PATHS = (
\t\t\t\t\t"$(inherited)",
\t\t\t\t\t"@executable_path/../Frameworks",
\t\t\t\t);
\t\t\t\tMARKETING_VERSION = 0.1.0;
\t\t\t\tPRODUCT_BUNDLE_IDENTIFIER = com.creditbar.app;
\t\t\t\tPRODUCT_NAME = CreditBar;
\t\t\t}};
\t\t\tname = Release;
\t\t}};
\t\t{cfg_widget_debug} /* Debug */ = {{
\t\t\tisa = XCBuildConfiguration;
\t\t\tbuildSettings = {{
\t\t\t\tAPPLICATION_EXTENSION_API_ONLY = YES;
\t\t\t\tCODE_SIGN_ENTITLEMENTS = "{widget_entitlements}";
\t\t\t\tCODE_SIGN_IDENTITY = "-";
\t\t\t\tCURRENT_PROJECT_VERSION = 1;
\t\t\t\tGENERATE_INFOPLIST_FILE = NO;
\t\t\t\tINFOPLIST_FILE = "{widget_info_plist}";
\t\t\t\tLD_RUNPATH_SEARCH_PATHS = (
\t\t\t\t\t"$(inherited)",
\t\t\t\t\t"@executable_path/../Frameworks",
\t\t\t\t\t"@executable_path/../../../../Frameworks",
\t\t\t\t);
\t\t\t\tMARKETING_VERSION = 0.1.0;
\t\t\t\tPRODUCT_BUNDLE_IDENTIFIER = com.creditbar.app.widget;
\t\t\t\tPRODUCT_NAME = CreditBarWidgetExtension;
\t\t\t\tSKIP_INSTALL = YES;
\t\t\t}};
\t\t\tname = Debug;
\t\t}};
\t\t{cfg_widget_release} /* Release */ = {{
\t\t\tisa = XCBuildConfiguration;
\t\t\tbuildSettings = {{
\t\t\t\tAPPLICATION_EXTENSION_API_ONLY = YES;
\t\t\t\tCODE_SIGN_ENTITLEMENTS = "{widget_entitlements}";
\t\t\t\tCODE_SIGN_IDENTITY = "-";
\t\t\t\tCODE_SIGN_INJECT_BASE_ENTITLEMENTS = NO;
\t\t\t\tCURRENT_PROJECT_VERSION = 1;
\t\t\t\tGENERATE_INFOPLIST_FILE = NO;
\t\t\t\tINFOPLIST_FILE = "{widget_info_plist}";
\t\t\t\tLD_RUNPATH_SEARCH_PATHS = (
\t\t\t\t\t"$(inherited)",
\t\t\t\t\t"@executable_path/../Frameworks",
\t\t\t\t\t"@executable_path/../../../../Frameworks",
\t\t\t\t);
\t\t\t\tMARKETING_VERSION = 0.1.0;
\t\t\t\tPRODUCT_BUNDLE_IDENTIFIER = com.creditbar.app.widget;
\t\t\t\tPRODUCT_NAME = CreditBarWidgetExtension;
\t\t\t\tSKIP_INSTALL = YES;
\t\t\t}};
\t\t\tname = Release;
\t\t}};
/* End XCBuildConfiguration section */

/* Begin XCConfigurationList section */
\t\t{cfg_list_proj} /* Build configuration list for PBXProject "CreditBar" */ = {{
\t\t\tisa = XCConfigurationList;
\t\t\tbuildConfigurations = (
\t\t\t\t{cfg_proj_debug} /* Debug */,
\t\t\t\t{cfg_proj_release} /* Release */,
\t\t\t);
\t\t\tdefaultConfigurationIsVisible = 0;
\t\t\tdefaultConfigurationName = Release;
\t\t}};
\t\t{cfg_list_core} /* Build configuration list for PBXNativeTarget "CreditBarCore" */ = {{
\t\t\tisa = XCConfigurationList;
\t\t\tbuildConfigurations = (
\t\t\t\t{cfg_core_debug} /* Debug */,
\t\t\t\t{cfg_core_release} /* Release */,
\t\t\t);
\t\t\tdefaultConfigurationIsVisible = 0;
\t\t\tdefaultConfigurationName = Release;
\t\t}};
\t\t{cfg_list_app} /* Build configuration list for PBXNativeTarget "CreditBar" */ = {{
\t\t\tisa = XCConfigurationList;
\t\t\tbuildConfigurations = (
\t\t\t\t{cfg_app_debug} /* Debug */,
\t\t\t\t{cfg_app_release} /* Release */,
\t\t\t);
\t\t\tdefaultConfigurationIsVisible = 0;
\t\t\tdefaultConfigurationName = Release;
\t\t}};
\t\t{cfg_list_widget} /* Build configuration list for PBXNativeTarget "CreditBarWidgetExtension" */ = {{
\t\t\tisa = XCConfigurationList;
\t\t\tbuildConfigurations = (
\t\t\t\t{cfg_widget_debug} /* Debug */,
\t\t\t\t{cfg_widget_release} /* Release */,
\t\t\t);
\t\t\tdefaultConfigurationIsVisible = 0;
\t\t\tdefaultConfigurationName = Release;
\t\t}};
/* End XCConfigurationList section */
\t}};
\trootObject = {project_id} /* Project object */;
}}
"""

    scheme_xml = f"""<?xml version="1.0" encoding="UTF-8"?>
<Scheme
   LastUpgradeVersion = "1600"
   version = "1.7">
   <BuildAction
      parallelizeBuildables = "YES"
      buildImplicitDependencies = "YES">
      <BuildActionEntries>
         <BuildActionEntry
            buildForTesting = "YES"
            buildForRunning = "YES"
            buildForProfiling = "YES"
            buildForArchiving = "YES"
            buildForAnalyzing = "YES">
            <BuildableReference
               BuildableIdentifier = "primary"
               BlueprintIdentifier = "{target_app}"
               BuildableName = "CreditBar.app"
               BlueprintName = "CreditBar"
               ReferencedContainer = "container:CreditBar.xcodeproj">
            </BuildableReference>
         </BuildActionEntry>
      </BuildActionEntries>
   </BuildAction>
   <LaunchAction
      buildConfiguration = "Debug"
      selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB"
      selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB"
      launchStyle = "0"
      useCustomWorkingDirectory = "NO"
      ignoresPersistentStateOnLaunch = "NO"
      debugDocumentVersioning = "YES"
      allowLocationSimulation = "YES">
      <BuildableProductRunnable
         runnableDebuggingMode = "0">
         <BuildableReference
            BuildableIdentifier = "primary"
            BlueprintIdentifier = "{target_app}"
            BuildableName = "CreditBar.app"
            BlueprintName = "CreditBar"
            ReferencedContainer = "container:CreditBar.xcodeproj">
         </BuildableReference>
      </BuildableProductRunnable>
   </LaunchAction>
   <ProfileAction
      buildConfiguration = "Release"
      shouldUseLaunchSchemeArgsEnv = "YES"
      savedToolIdentifier = ""
      useCustomWorkingDirectory = "NO"
      debugDocumentVersioning = "YES">
      <BuildableProductRunnable
         runnableDebuggingMode = "0">
         <BuildableReference
            BuildableIdentifier = "primary"
            BlueprintIdentifier = "{target_app}"
            BuildableName = "CreditBar.app"
            BlueprintName = "CreditBar"
            ReferencedContainer = "container:CreditBar.xcodeproj">
         </BuildableReference>
      </BuildableProductRunnable>
   </ProfileAction>
   <ArchiveAction
      buildConfiguration = "Release"
      revealArchiveInOrganizer = "YES">
   </ArchiveAction>
</Scheme>
"""

    PROJECT_DIR.mkdir(parents=True, exist_ok=True)
    (PROJECT_DIR / "project.pbxproj").write_text(pbxproj, encoding="utf-8")

    schemes_dir = PROJECT_DIR / "xcshareddata" / "xcschemes"
    schemes_dir.mkdir(parents=True, exist_ok=True)
    (schemes_dir / "CreditBar.xcscheme").write_text(scheme_xml, encoding="utf-8")

    print(f"Generated {PROJECT_DIR / 'project.pbxproj'}")
    print(f"  CreditBarCore sources: {len(core_sources)}")
    print(f"  CreditBarApp sources:  {len(app_sources)}")
    print(f"  CreditBarWidget srcs:  {len(widget_sources)}")


if __name__ == "__main__":
    main()
