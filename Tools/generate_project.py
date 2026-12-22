#!/usr/bin/env python3
"""Regenerate Backwater.xcodeproj (Python standard library only)."""
import hashlib
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
NAME = "Backwater"
BUNDLE_ID = "app.backwater.music"
VERSION = "0.1.0"
PRODUCTS = ("BackwaterKit", "BackwaterUI")


def ident(value):
    return hashlib.sha256(value.encode()).hexdigest()[:24].upper()


def settings(pairs):
    return " ".join(f"{key} = {value};" for key, value in pairs.items())


def main():
    objects = []

    def put(key, value):
        objects.append(f"\t\t{ident(key)} = {{ {value} }};")
        return ident(key)

    for product in PRODUCTS:
        put("dependency:" + product, f"isa = XCSwiftPackageProductDependency; productName = {product};")
        put("build:" + product, f'isa = PBXBuildFile; productRef = {ident("dependency:" + product)};')
    put("package", 'isa = XCLocalSwiftPackageReference; relativePath = .;')
    put("product", f'isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = {NAME}.app; sourceTree = BUILT_PRODUCTS_DIR;')
    put("app", 'isa = PBXFileSystemSynchronizedRootGroup; path = App; sourceTree = "<group>";')
    put("config", 'isa = PBXFileSystemSynchronizedRootGroup; path = Config; sourceTree = "<group>";')
    put("products", f'isa = PBXGroup; children = ({ident("product")},); name = Products; sourceTree = "<group>";')
    put("root", f'isa = PBXGroup; children = ({ident("app")},{ident("config")},{ident("products")},); sourceTree = "<group>";')
    put("Sources", "isa = PBXSourcesBuildPhase; buildActionMask = 2147483647; files = (); runOnlyForDeploymentPostprocessing = 0;")
    put("Resources", "isa = PBXResourcesBuildPhase; buildActionMask = 2147483647; files = (); runOnlyForDeploymentPostprocessing = 0;")
    frameworks = ",".join(ident("build:" + product) for product in PRODUCTS)
    put("Frameworks", f"isa = PBXFrameworksBuildPhase; buildActionMask = 2147483647; files = ({frameworks},); runOnlyForDeploymentPostprocessing = 0;")

    for config in ("Debug", "Release"):
        project = {
            "ALWAYS_SEARCH_USER_PATHS": "NO",
            "CLANG_ENABLE_MODULES": "YES",
            "ENABLE_USER_SCRIPT_SANDBOXING": "YES",
            "IPHONEOS_DEPLOYMENT_TARGET": "26.0",
            "MACOSX_DEPLOYMENT_TARGET": "26.0",
            "LOCALIZATION_PREFERS_STRING_CATALOGS": "YES",
            "SWIFT_EMIT_LOC_STRINGS": "YES",
            "SWIFT_VERSION": "5.0",
            "BACKWATER_FEATURE_FLAGS": "CARPLAY_LYRICS",
            "BACKWATER_IOS_ENTITLEMENTS": '"Config/Backwater-iOS.entitlements"',
            "BACKWATER_SIGN_STYLE": "Automatic",
            "BACKWATER_SIGN_IDENTITY": '"Apple Development"',
            "BACKWATER_TEAM": '""',
            "BACKWATER_PROFILE": '""',
        }
        if config == "Debug":
            project |= {
                "DEBUG_INFORMATION_FORMAT": "dwarf",
                "ENABLE_TESTABILITY": "YES",
                "ONLY_ACTIVE_ARCH": "YES",
                "SWIFT_OPTIMIZATION_LEVEL": '"-Onone"',
                "SWIFT_ACTIVE_COMPILATION_CONDITIONS": '"$(inherited) DEBUG $(BACKWATER_FEATURE_FLAGS)"',
            }
        else:
            project |= {
                "DEBUG_INFORMATION_FORMAT": '"dwarf-with-dsym"',
                "SWIFT_COMPILATION_MODE": "wholemodule",
                "VALIDATE_PRODUCT": "YES",
                "SWIFT_ACTIVE_COMPILATION_CONDITIONS": '"$(inherited) $(BACKWATER_FEATURE_FLAGS)"',
            }
        put("project:" + config, f"isa = XCBuildConfiguration; buildSettings = {{ {settings(project)} }}; name = {config};")
        target = {
            "PRODUCT_NAME": NAME,
            "PRODUCT_BUNDLE_IDENTIFIER": BUNDLE_ID,
            "MARKETING_VERSION": VERSION,
            "CURRENT_PROJECT_VERSION": "1",
            "SDKROOT": "auto",
            "SUPPORTED_PLATFORMS": '"iphoneos iphonesimulator macosx"',
            "SUPPORTS_MACCATALYST": "NO",
            "SUPPORTS_MAC_DESIGNED_FOR_IPHONE_IPAD": "NO",
            "SUPPORTS_XR_DESIGNED_FOR_IPHONE_IPAD": "NO",
            "TARGETED_DEVICE_FAMILY": '"1,2"',
            "GENERATE_INFOPLIST_FILE": "NO",
            '"INFOPLIST_FILE[sdk=iphone*]"': '"Config/Info-iOS.plist"',
            '"INFOPLIST_FILE[sdk=macosx*]"': '"Config/Info-macOS.plist"',
            '"CODE_SIGN_ENTITLEMENTS[sdk=iphone*]"': '"$(BACKWATER_IOS_ENTITLEMENTS)"',
            '"CODE_SIGN_ENTITLEMENTS[sdk=macosx*]"': '"Config/Backwater-macOS.entitlements"',
            '"ENABLE_HARDENED_RUNTIME[sdk=macosx*]"': "YES",
            "CODE_SIGN_STYLE": '"$(BACKWATER_SIGN_STYLE)"',
            "CODE_SIGN_IDENTITY": '"$(BACKWATER_SIGN_IDENTITY)"',
            "DEVELOPMENT_TEAM": '"$(BACKWATER_TEAM)"',
            "PROVISIONING_PROFILE_SPECIFIER": '"$(BACKWATER_PROFILE)"',
            "ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon",
            "ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME": "AccentColor",
            '"LD_RUNPATH_SEARCH_PATHS[sdk=iphone*]"': '"$(inherited) @executable_path/Frameworks"',
            '"LD_RUNPATH_SEARCH_PATHS[sdk=macosx*]"': '"$(inherited) @executable_path/../Frameworks"',
        }
        put("target:" + config, f"isa = XCBuildConfiguration; buildSettings = {{ {settings(target)} }}; name = {config};")
    for prefix in ("project", "target"):
        put(prefix + "Configs", f"isa = XCConfigurationList; buildConfigurations = ({ident(prefix + ':Debug')},{ident(prefix + ':Release')},); defaultConfigurationIsVisible = 0; defaultConfigurationName = Release;")

    exceptions = put("configExceptions", f'isa = PBXFileSystemSynchronizedBuildFileExceptionSet; membershipExceptions = ("Info-iOS.plist","Info-macOS.plist","Backwater-iOS.entitlements","Backwater-iOS-CarPlay.entitlements","Backwater-macOS.entitlements",); target = {ident("target")};')
    objects[:] = [line.replace('path = Config; sourceTree = "<group>";', f'exceptions = ({exceptions},); path = Config; sourceTree = "<group>";') for line in objects]
    dependencies = ",".join(ident("dependency:" + product) for product in PRODUCTS)
    put("target", f'''isa = PBXNativeTarget; buildConfigurationList = {ident("targetConfigs")};
        buildPhases = ({ident("Sources")},{ident("Frameworks")},{ident("Resources")},);
        buildRules = (); dependencies = (); fileSystemSynchronizedGroups = ({ident("app")},{ident("config")},);
        name = {NAME}; packageProductDependencies = ({dependencies},); productName = {NAME};
        productReference = {ident("product")}; productType = "com.apple.product-type.application";''')
    put("project", f'''isa = PBXProject; attributes = {{ BuildIndependentTargetsInParallel = 1; LastUpgradeCheck = 2700; }};
        buildConfigurationList = {ident("projectConfigs")}; developmentRegion = en; hasScannedForEncodings = 0;
        knownRegions = (en,it,Base,); mainGroup = {ident("root")}; minimizedProjectReferenceProxies = 1;
        packageReferences = ({ident("package")},); preferredProjectObjectVersion = 77;
        productRefGroup = {ident("products")}; projectDirPath = ""; projectRoot = ""; targets = ({ident("target")},);''')

    folder = ROOT / f"{NAME}.xcodeproj"
    folder.mkdir(exist_ok=True)
    (folder / "project.pbxproj").write_text(
        "// !$*UTF8*$!\n{\n\tarchiveVersion = 1;\n\tclasses = {};\n\tobjectVersion = 77;\n\tobjects = {\n"
        + "\n".join(objects) + "\n\t};\n\trootObject = " + ident("project") + ";\n}\n")
    schemes = folder / "xcshareddata" / "xcschemes"
    schemes.mkdir(parents=True, exist_ok=True)
    reference = (f'<BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{ident("target")}" '
                 f'BuildableName="{NAME}.app" BlueprintName="{NAME}" ReferencedContainer="container:{NAME}.xcodeproj"/>')
    (schemes / f"{NAME}.xcscheme").write_text(f'''<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion="2700" version="1.7">
 <BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES"><BuildActionEntries><BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES">{reference}</BuildActionEntry></BuildActionEntries></BuildAction>
 <TestAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.IDEFoundation.Launcher.LLDB" shouldUseLaunchSchemeArgsEnv="YES"/>
 <LaunchAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.IDEFoundation.Launcher.LLDB" launchStyle="0" useCustomWorkingDirectory="NO" ignoresPersistentStateOnLaunch="NO" debugDocumentVersioning="YES" allowLocationSimulation="YES"><BuildableProductRunnable runnableDebuggingMode="0">{reference}</BuildableProductRunnable></LaunchAction>
 <ProfileAction buildConfiguration="Release" shouldUseLaunchSchemeArgsEnv="YES" savedToolIdentifier="" useCustomWorkingDirectory="NO" debugDocumentVersioning="YES"><BuildableProductRunnable runnableDebuggingMode="0">{reference}</BuildableProductRunnable></ProfileAction>
 <AnalyzeAction buildConfiguration="Debug"/><ArchiveAction buildConfiguration="Release" revealArchiveInOrganizer="YES"/>
</Scheme>
''')
    print(f"wrote {folder.relative_to(ROOT)}")


if __name__ == "__main__":
    main()
