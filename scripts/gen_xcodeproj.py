#!/usr/bin/env python3
"""Generate a minimal Xcode project (pbxproj) for the MusicUnlock iOS app."""
import hashlib
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PROJ_NAME = "MusicUnlock"
BUNDLE_ID = "com.yangbin.musicunlock"
DEPLOY = "15.0"

def oid(key: str) -> str:
    return hashlib.md5(key.encode()).hexdigest()[:24].upper()

APP_SWIFT = sorted((ROOT / "MusicUnlock/App").glob("*.swift"))
ENGINE_C = sorted((ROOT / "MusicUnlock/engine").glob("*.c"))
ENGINE_H = sorted((ROOT / "MusicUnlock/engine").glob("*.h"))
RESOURCES = [
    ROOT / "MusicUnlock/Assets.xcassets",
    ROOT / "MusicUnlock/Resources/kugou_key.bin",
]
INFO = ROOT / "MusicUnlock/Info.plist"
BRIDGE = ROOT / "MusicUnlock/MusicUnlock-Bridging-Header.h"
XCCONFIG = ROOT / "MusicUnlock/Vendor.xcconfig"


def rel(p: Path) -> str:
    return str(p.relative_to(ROOT))


def main():
    out_dir = ROOT / f"{PROJ_NAME}.xcodeproj"
    out_dir.mkdir(exist_ok=True)

    lines = []
    add = lines.append

    add("// !$*UTF8*$!")
    add("{")
    add("\tarchiveVersion = 1;")
    add("\tclasses = {")
    add("\t};")
    add("\tobjectVersion = 56;")
    add("\tobjects = {")
    add("")

    # ---- PBXBuildFile ----
    add("/* Begin PBXBuildFile section */")
    for f in APP_SWIFT + ENGINE_C:
        add(f"\t\t{oid('bf:' + rel(f))} /* {f.name} in Sources */ = {{isa = PBXBuildFile; fileRef = {oid('fr:' + rel(f))} /* {f.name} */; }};")
    for f in RESOURCES:
        add(f"\t\t{oid('bf:' + rel(f))} /* {f.name} in Resources */ = {{isa = PBXBuildFile; fileRef = {oid('fr:' + rel(f))} /* {f.name} */; }};")
    add("/* End PBXBuildFile section */")
    add("")

    # ---- PBXFileReference ----
    add("/* Begin PBXFileReference section */")
    app_ref = oid("product")
    add(f"\t\t{app_ref} /* {PROJ_NAME}.app */ = {{isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = {PROJ_NAME}.app; sourceTree = BUILT_PRODUCTS_DIR; }};")
    all_files = APP_SWIFT + ENGINE_C + ENGINE_H + [INFO, BRIDGE, XCCONFIG] + RESOURCES
    type_map = {
        ".swift": "sourcecode.swift",
        ".c": "sourcecode.c.c",
        ".h": "sourcecode.c.h",
        ".plist": "text.plist.xml",
        ".xcconfig": "text.xcconfig",
        ".xcassets": "folder.assetcatalog",
        ".bin": "file",
    }
    for f in all_files:
        ext = f.suffix if f.suffix else ""
        ftype = type_map.get(ext, "file")
        add(f"\t\t{oid('fr:' + rel(f))} /* {f.name} */ = {{isa = PBXFileReference; lastKnownFileType = {ftype}; name = \"{f.name}\"; path = \"{rel(f)}\"; sourceTree = \"<group>\"; }};")
    add("/* End PBXFileReference section */")
    add("")

    # ---- PBXFrameworksBuildPhase ----
    add("/* Begin PBXFrameworksBuildPhase section */")
    fw_phase = oid("phase:fw")
    add(f"\t\t{fw_phase} /* Frameworks */ = {{")
    add("\t\t\tisa = PBXFrameworksBuildPhase;")
    add("\t\t\tbuildActionMask = 2147483647;")
    add("\t\t\tfiles = (")
    add("\t\t\t);")
    add("\t\t\trunOnlyForDeploymentPostprocessing = 0;")
    add("\t\t};")
    add("/* End PBXFrameworksBuildPhase section */")
    add("")

    # ---- PBXGroup ----
    main_group = oid("group:main")
    app_group = oid("group:App")
    engine_group = oid("group:engine")
    res_group = oid("group:Resources")
    prod_group = oid("group:Products")
    add("/* Begin PBXGroup section */")
    add(f"\t\t{main_group} = {{")
    add("\t\t\tisa = PBXGroup;")
    add("\t\t\tchildren = (")
    add(f"\t\t\t\t{app_group} /* App */,")
    add(f"\t\t\t\t{engine_group} /* engine */,")
    add(f"\t\t\t\t{res_group} /* Resources */,")
    add(f"\t\t\t\t{oid('fr:' + rel(INFO))} /* Info.plist */,")
    add(f"\t\t\t\t{oid('fr:' + rel(BRIDGE))} /* MusicUnlock-Bridging-Header.h */,")
    add(f"\t\t\t\t{oid('fr:' + rel(XCCONFIG))} /* Vendor.xcconfig */,")
    add(f"\t\t\t\t{prod_group} /* Products */,")
    add("\t\t\t);")
    add("\t\t\tsourceTree = \"<group>\";")
    add("\t\t};")
    add(f"\t\t{app_group} /* App */ = {{")
    add("\t\t\tisa = PBXGroup;")
    add("\t\t\tchildren = (")
    for f in APP_SWIFT:
        add(f"\t\t\t\t{oid('fr:' + rel(f))} /* {f.name} */,")
    add("\t\t\t);")
    add("\t\t\tsourceTree = \"<group>\";")
    add("\t\t};")
    add(f"\t\t{engine_group} /* engine */ = {{")
    add("\t\t\tisa = PBXGroup;")
    add("\t\t\tchildren = (")
    for f in ENGINE_C + ENGINE_H:
        add(f"\t\t\t\t{oid('fr:' + rel(f))} /* {f.name} */,")
    add("\t\t\t);")
    add("\t\t\tsourceTree = \"<group>\";")
    add("\t\t};")
    add(f"\t\t{res_group} /* Resources */ = {{")
    add("\t\t\tisa = PBXGroup;")
    add("\t\t\tchildren = (")
    for f in RESOURCES:
        add(f"\t\t\t\t{oid('fr:' + rel(f))} /* {f.name} */,")
    add("\t\t\t);")
    add("\t\t\tsourceTree = \"<group>\";")
    add("\t\t};")
    add(f"\t\t{prod_group} /* Products */ = {{")
    add("\t\t\tisa = PBXGroup;")
    add("\t\t\tchildren = (")
    add(f"\t\t\t\t{app_ref} /* {PROJ_NAME}.app */,")
    add("\t\t\t);")
    add("\t\t\tname = Products;")
    add("\t\t\tsourceTree = \"<group>\";")
    add("\t\t};")
    add("/* End PBXGroup section */")
    add("")

    # ---- PBXNativeTarget ----
    target = oid("target")
    src_phase = oid("phase:src")
    res_phase = oid("phase:res")
    add("/* Begin PBXNativeTarget section */")
    add(f"\t\t{target} /* {PROJ_NAME} */ = {{")
    add("\t\t\tisa = PBXNativeTarget;")
    add(f"\t\t\tbuildConfigurationList = {oid('cfglist:target')} /* Build configuration list for PBXNativeTarget \"{PROJ_NAME}\" */;")
    add("\t\t\tbuildPhases = (")
    add(f"\t\t\t\t{src_phase} /* Sources */,")
    add(f"\t\t\t\t{fw_phase} /* Frameworks */,")
    add(f"\t\t\t\t{res_phase} /* Resources */,")
    add("\t\t\t);")
    add("\t\t\tbuildRules = (")
    add("\t\t\t);")
    add("\t\t\tdependencies = (")
    add("\t\t\t);")
    add(f"\t\t\tname = {PROJ_NAME};")
    add(f"\t\t\tproductName = {PROJ_NAME};")
    add(f"\t\t\tproductReference = {app_ref} /* {PROJ_NAME}.app */;")
    add("\t\t\tproductType = \"com.apple.product-type.application\";")
    add("\t\t};")
    add("/* End PBXNativeTarget section */")
    add("")

    # ---- PBXProject ----
    project = oid("project")
    add("/* Begin PBXProject section */")
    add(f"\t\t{project} /* Project object */ = {{")
    add("\t\t\tisa = PBXProject;")
    add("\t\t\tattributes = {")
    add("\t\t\t\tBuildIndependentTargetsInParallel = 1;")
    add("\t\t\t\tLastUpgradeCheck = 1500;")
    add("\t\t\t\tTargetAttributes = {")
    add(f"\t\t\t\t\t{target} = {{")
    add("\t\t\t\t\t\tCreatedOnToolsVersion = 15.0;")
    add("\t\t\t\t\t};")
    add("\t\t\t\t};")
    add("\t\t\t};")
    add(f"\t\t\tbuildConfigurationList = {oid('cfglist:project')} /* Build configuration list for PBXProject \"{PROJ_NAME}\" */;")
    add("\t\t\tcompatibilityVersion = \"Xcode 14.0\";")
    add("\t\t\tdevelopmentRegion = \"zh-Hans\";")
    add("\t\t\thasScannedForEncodings = 0;")
    add("\t\t\tknownRegions = (")
    add("\t\t\t\tBase,")
    add("\t\t\t\t\"zh-Hans\",")
    add("\t\t\t\ten,")
    add("\t\t\t);")
    add(f"\t\t\tmainGroup = {main_group};")
    add(f"\t\t\tproductRefGroup = {prod_group} /* Products */;")
    add("\t\t\tprojectDirPath = \"\";")
    add("\t\t\tprojectRoot = \"\";")
    add("\t\t\ttargets = (")
    add(f"\t\t\t\t{target} /* {PROJ_NAME} */,")
    add("\t\t\t);")
    add("\t\t};")
    add("/* End PBXProject section */")
    add("")

    # ---- PBXResourcesBuildPhase ----
    add("/* Begin PBXResourcesBuildPhase section */")
    add(f"\t\t{res_phase} /* Resources */ = {{")
    add("\t\t\tisa = PBXResourcesBuildPhase;")
    add("\t\t\tbuildActionMask = 2147483647;")
    add("\t\t\tfiles = (")
    for f in RESOURCES:
        add(f"\t\t\t\t{oid('bf:' + rel(f))} /* {f.name} in Resources */,")
    add("\t\t\t);")
    add("\t\t\trunOnlyForDeploymentPostprocessing = 0;")
    add("\t\t};")
    add("/* End PBXResourcesBuildPhase section */")
    add("")

    # ---- PBXSourcesBuildPhase ----
    add("/* Begin PBXSourcesBuildPhase section */")
    add(f"\t\t{src_phase} /* Sources */ = {{")
    add("\t\t\tisa = PBXSourcesBuildPhase;")
    add("\t\t\tbuildActionMask = 2147483647;")
    add("\t\t\tfiles = (")
    for f in APP_SWIFT + ENGINE_C:
        add(f"\t\t\t\t{oid('bf:' + rel(f))} /* {f.name} in Sources */,")
    add("\t\t\t);")
    add("\t\t\trunOnlyForDeploymentPostprocessing = 0;")
    add("\t\t};")
    add("/* End PBXSourcesBuildPhase section */")
    add("")

    # ---- XCBuildConfiguration ----
    def proj_settings(config):
        return [
            ("ALWAYS_SEARCH_USER_PATHS", "NO"),
            ("CLANG_ANALYZER_NONNULL", "YES"),
            ("CLANG_ENABLE_MODULES", "YES"),
            ("CLANG_ENABLE_OBJC_ARC", "YES"),
            ("COPY_PHASE_STRIP", "NO"),
            ("ENABLE_STRICT_OBJC_MSGSEND", "YES"),
            ("ENABLE_USER_SCRIPT_SANDBOXING", "NO"),
            ("GCC_C_LANGUAGE_STANDARD", "gnu11"),
            ("GCC_NO_COMMON_BLOCKS", "YES"),
            ("GCC_WARN_64_TO_32_BIT_CONVERSION", "NO"),
            ("GCC_WARN_ABOUT_RETURN_TYPE", "YES"),
            ("GCC_WARN_UNINITIALIZED_AUTOS", "NO"),
            ("GCC_WARN_UNUSED_VARIABLE", "NO"),
            ("IPHONEOS_DEPLOYMENT_TARGET", DEPLOY),
            ("ONLY_ACTIVE_ARCH", "NO"),
            ("SDKROOT", "iphoneos"),
            ("SWIFT_VERSION", "5.0"),
            ("TARGETED_DEVICE_FAMILY", "\"1,2\""),
        ]

    add("/* Begin XCBuildConfiguration section */")
    for name in ("Debug", "Release"):
        add(f"\t\t{oid('cfg:project:' + name)} /* {name} */ = {{")
        add("\t\t\tisa = XCBuildConfiguration;")
        add("\t\t\tbuildSettings = {")
        for k, v in proj_settings(name):
            add(f"\t\t\t\t{k} = {v};")
        add("\t\t\t};")
        add(f"\t\t\tname = {name};")
        add("\t\t};")
        add(f"\t\t{oid('cfg:target:' + name)} /* {name} */ = {{")
        add(f"\t\t\tisa = XCBuildConfiguration;")
        add(f"\t\t\tbaseConfigurationReference = {oid('fr:' + rel(XCCONFIG))} /* Vendor.xcconfig */;")
        add("\t\t\tbuildSettings = {")
        ts = [
            ("ASSETCATALOG_COMPILER_APPICON_NAME", "AppIcon"),
            ("ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME", "AccentColor"),
            ("CODE_SIGNING_ALLOWED", "NO"),
            ("CODE_SIGNING_REQUIRED", "NO"),
            ("CODE_SIGN_IDENTITY", "\"\""),
            ("CURRENT_PROJECT_VERSION", "1"),
            ("DEVELOPMENT_TEAM", "\"\""),
            ("ENABLE_BITCODE", "NO"),
            ("GENERATE_INFOPLIST_FILE", "NO"),
            ("HEADER_SEARCH_PATHS", "\"$(SRCROOT)/MusicUnlock/engine\""),
            ("INFOPLIST_FILE", "MusicUnlock/Info.plist"),
            ("IPHONEOS_DEPLOYMENT_TARGET", DEPLOY),
            ("LD_RUNPATH_SEARCH_PATHS", "\"$(inherited) @executable_path/Frameworks\""),
            ("MARKETING_VERSION", "1.0.0"),
            ("PRODUCT_BUNDLE_IDENTIFIER", BUNDLE_ID),
            ("PRODUCT_NAME", "\"$(TARGET_NAME)\""),
            ("SWIFT_OBJC_BRIDGING_HEADER", "MusicUnlock/MusicUnlock-Bridging-Header.h"),
            ("SWIFT_VERSION", "5.0"),
            ("TARGETED_DEVICE_FAMILY", "\"1,2\""),
            ("DEAD_CODE_STRIPPING", "NO"),
        ]
        if name == "Debug":
            ts += [("SWIFT_OPTIMIZATION_LEVEL", "\"-Onone\""), ("GCC_OPTIMIZATION_LEVEL", "0")]
        else:
            ts += [("SWIFT_COMPILATION_MODE", "wholemodule"), ("SWIFT_OPTIMIZATION_LEVEL", "\"-O\""), ("GCC_OPTIMIZATION_LEVEL", "s")]
        for k, v in ts:
            add(f"\t\t\t\t{k} = {v};")
        add("\t\t\t};")
        add(f"\t\t\tname = {name};")
        add("\t\t};")
    add("/* End XCBuildConfiguration section */")
    add("")

    # ---- XCConfigurationList ----
    add("/* Begin XCConfigurationList section */")
    for key in ("project", "target"):
        add(f"\t\t{oid('cfglist:' + key)} /* Build configuration list */ = {{")
        add("\t\t\tisa = XCConfigurationList;")
        add("\t\t\tbuildConfigurations = (")
        add(f"\t\t\t\t{oid('cfg:' + key + ':Debug')} /* Debug */,")
        add(f"\t\t\t\t{oid('cfg:' + key + ':Release')} /* Release */,")
        add("\t\t\t);")
        add("\t\t\tdefaultConfigurationIsVisible = 0;")
        add("\t\t\tdefaultConfigurationName = Release;")
        add("\t\t};")
    add("/* End XCConfigurationList section */")
    add("\t};")
    add(f"\trootObject = {project} /* Project object */;")
    add("}")

    (out_dir / "project.pbxproj").write_text("\n".join(lines) + "\n")
    print("wrote", out_dir / "project.pbxproj")


if __name__ == "__main__":
    main()
