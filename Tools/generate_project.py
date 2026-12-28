#!/usr/bin/env python3
"""Regenerate Backwater.xcodeproj (Python standard library only)."""
import hashlib
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
NAME = "Backwater"
BUNDLE_ID = "app.backwater.music"
VERSION = "1.1.0"
PRODUCTS = ("BackwaterKit", "BackwaterUI", "BackwaterGlance")


class Target:
    """One product of the project. `folders` are compiled as a whole, so a new file needs no change here."""

    def __init__(self, name, product, kind, folders, products, settings, embedded=()):
        self.name, self.product, self.kind = name, product, kind
        self.folders, self.products, self.settings, self.embedded = folders, products, settings, embedded

    @property
    def is_app(self):
        return self.kind == "application"

    @property
    def file_name(self):
        return self.product + (".app" if self.is_app else ".appex")


SIGNING = {
    "CODE_SIGN_STYLE": '"$(BACKWATER_SIGN_STYLE)"',
    "CODE_SIGN_IDENTITY": '"$(BACKWATER_SIGN_IDENTITY)"',
    "DEVELOPMENT_TEAM": '"$(BACKWATER_TEAM)"',
}

WIDGET = Target("BackwaterWidget", "BackwaterWidget", "app-extension", ("Widget", "Shared"), ("BackwaterGlance",), SIGNING | {
    "PRODUCT_BUNDLE_IDENTIFIER": BUNDLE_ID + ".widget",
    "SDKROOT": "iphoneos",
    "TARGETED_DEVICE_FAMILY": '"1,2"',
    "INFOPLIST_FILE": '"Config/Info-Widget.plist"',
    "CODE_SIGN_ENTITLEMENTS": '"Config/Backwater-Widget.entitlements"',
    "PROVISIONING_PROFILE_SPECIFIER": '"$(BACKWATER_WIDGET_PROFILE)"',
    "APPLICATION_EXTENSION_API_ONLY": "YES",
    "SKIP_INSTALL": "YES",
    "LD_RUNPATH_SEARCH_PATHS": '"$(inherited) @executable_path/Frameworks @executable_path/../../Frameworks"',
})

WATCH = Target("BackwaterWatchApp", "BackwaterWatchApp", "application", ("Watch",), ("BackwaterWatch",), SIGNING | {
    "PRODUCT_BUNDLE_IDENTIFIER": BUNDLE_ID + ".watchkitapp",
    "SDKROOT": "watchos",
    "TARGETED_DEVICE_FAMILY": "4",
    "INFOPLIST_FILE": '"Config/Info-Watch.plist"',
    "PROVISIONING_PROFILE_SPECIFIER": '"$(BACKWATER_WATCH_PROFILE)"',
    "ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon",
    "ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME": "AccentColor",
    "SKIP_INSTALL": "YES",
    "LD_RUNPATH_SEARCH_PATHS": '"$(inherited) @executable_path/Frameworks"',
})

APP = Target(NAME, NAME, "application", ("App", "Shared"), PRODUCTS, SIGNING | {
    "PRODUCT_BUNDLE_IDENTIFIER": BUNDLE_ID,
    "SDKROOT": "auto",
    "SUPPORTED_PLATFORMS": '"iphoneos iphonesimulator macosx"',
    "SUPPORTS_MACCATALYST": "NO",
    "SUPPORTS_MAC_DESIGNED_FOR_IPHONE_IPAD": "NO",
    "SUPPORTS_XR_DESIGNED_FOR_IPHONE_IPAD": "NO",
    "TARGETED_DEVICE_FAMILY": '"1,2"',
    '"INFOPLIST_FILE[sdk=iphone*]"': '"Config/Info-iOS.plist"',
    '"INFOPLIST_FILE[sdk=macosx*]"': '"Config/Info-macOS.plist"',
    '"CODE_SIGN_ENTITLEMENTS[sdk=iphone*]"': '"$(BACKWATER_IOS_ENTITLEMENTS)"',
    '"CODE_SIGN_ENTITLEMENTS[sdk=macosx*]"': '"Config/Backwater-macOS.entitlements"',
    '"ENABLE_HARDENED_RUNTIME[sdk=macosx*]"': "YES",
    "PROVISIONING_PROFILE_SPECIFIER": '"$(BACKWATER_PROFILE)"',
    "ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon",
    "ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME": "AccentColor",
    '"LD_RUNPATH_SEARCH_PATHS[sdk=iphone*]"': '"$(inherited) @executable_path/Frameworks"',
    '"LD_RUNPATH_SEARCH_PATHS[sdk=macosx*]"': '"$(inherited) @executable_path/../Frameworks"',
}, embedded=(WIDGET, WATCH))

TARGETS = (APP, WIDGET, WATCH)


def ident(value):
    return hashlib.sha256(value.encode()).hexdigest()[:24].upper()


def settings(pairs):
    return " ".join(f"{key} = {value};" for key, value in pairs.items())


def listing(keys):
    return "(" + "".join(ident(key) + "," for key in keys) + ")"


def main():
    objects = []

    def put(key, value):
        objects.append(f"\t\t{ident(key)} = {{ {value} }};")
        return ident(key)

    put("package", 'isa = XCLocalSwiftPackageReference; relativePath = .;')
    folders = sorted({folder for target in TARGETS for folder in target.folders} | {"Config"})
    for folder in folders:
        put("folder:" + folder, f'isa = PBXFileSystemSynchronizedRootGroup; path = {folder}; sourceTree = "<group>";')
    put("products", f'isa = PBXGroup; children = {listing("product:" + target.name for target in TARGETS)}; name = Products; sourceTree = "<group>";')
    put("root", f'isa = PBXGroup; children = {listing(["folder:" + folder for folder in folders] + ["products"])}; sourceTree = "<group>";')

    for config in ("Debug", "Release"):
        project = {
            "ALWAYS_SEARCH_USER_PATHS": "NO",
            "CLANG_ENABLE_MODULES": "YES",
            "ENABLE_USER_SCRIPT_SANDBOXING": "YES",
            "IPHONEOS_DEPLOYMENT_TARGET": "26.0",
            "MACOSX_DEPLOYMENT_TARGET": "26.0",
            "WATCHOS_DEPLOYMENT_TARGET": "26.0",
            "LOCALIZATION_PREFERS_STRING_CATALOGS": "YES",
            "SWIFT_EMIT_LOC_STRINGS": "YES",
            "SWIFT_VERSION": "5.0",
            "GENERATE_INFOPLIST_FILE": "NO",
            "MARKETING_VERSION": VERSION,
            "CURRENT_PROJECT_VERSION": "1",
            "BACKWATER_FEATURE_FLAGS": "CARPLAY_LYRICS",
            "BACKWATER_IOS_ENTITLEMENTS": '"Config/Backwater-iOS.entitlements"',
            "BACKWATER_SIRI": "NO",
            "BACKWATER_PUSH": "development" if config == "Debug" else "production",
            "BACKWATER_BUNDLE_ID": BUNDLE_ID,
            "BACKWATER_SIGN_STYLE": "Automatic",
            "BACKWATER_SIGN_IDENTITY": '"Apple Development"',
            "BACKWATER_TEAM": '""',
            "BACKWATER_PROFILE": '""',
            "BACKWATER_WIDGET_PROFILE": '""',
            "BACKWATER_WATCH_PROFILE": '""',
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
        for target in TARGETS:
            values = {"PRODUCT_NAME": target.product} | target.settings
            put(f"target:{target.name}:{config}", f"isa = XCBuildConfiguration; buildSettings = {{ {settings(values)} }}; name = {config};")
    for owner in ["project"] + ["target:" + target.name for target in TARGETS]:
        put(owner + ":configs", f'isa = XCConfigurationList; buildConfigurations = {listing([owner + ":Debug", owner + ":Release"])}; defaultConfigurationIsVisible = 0; defaultConfigurationName = Release;')

    for target in TARGETS:
        name = target.name
        explicit = "wrapper.application" if target.is_app else '"wrapper.app-extension"'
        put("product:" + name, f"isa = PBXFileReference; explicitFileType = {explicit}; includeInIndex = 0; path = {target.file_name}; sourceTree = BUILT_PRODUCTS_DIR;")
        for product in target.products:
            put(f"dependency:{name}:{product}", f"isa = XCSwiftPackageProductDependency; productName = {product};")
            put(f"build:{name}:{product}", f'isa = PBXBuildFile; productRef = {ident(f"dependency:{name}:{product}")};')
        phase = "buildActionMask = 2147483647; runOnlyForDeploymentPostprocessing = 0;"
        put("Sources:" + name, f"isa = PBXSourcesBuildPhase; files = (); {phase}")
        put("Resources:" + name, f"isa = PBXResourcesBuildPhase; files = (); {phase}")
        put("Frameworks:" + name, f'isa = PBXFrameworksBuildPhase; files = {listing(f"build:{name}:{product}" for product in target.products)}; {phase}')
        phases = [kind + name for kind in ("Sources:", "Frameworks:", "Resources:")]
        dependencies = []
        for part in target.embedded:
            put("proxy:" + part.name, f'isa = PBXContainerItemProxy; containerPortal = {ident("project")}; proxyType = 1; remoteGlobalIDString = {ident("target:" + part.name)}; remoteInfo = {part.name};')
            # The Mac app has neither a widget nor a watch.
            put("needs:" + part.name, f'isa = PBXTargetDependency; platformFilter = ios; target = {ident("target:" + part.name)}; targetProxy = {ident("proxy:" + part.name)};')
            put("embed:" + part.name, f'isa = PBXBuildFile; fileRef = {ident("product:" + part.name)}; platformFilter = ios; settings = {{ATTRIBUTES = (RemoveHeadersOnCopy,); }};')
            place = 'dstPath = "$(CONTENTS_FOLDER_PATH)/Watch"; dstSubfolderSpec = 16; name = "Embed Watch Content";' if part.is_app else 'dstPath = ""; dstSubfolderSpec = 13; name = "Embed Foundation Extensions";'
            put("copy:" + part.name, f'isa = PBXCopyFilesBuildPhase; files = {listing(["embed:" + part.name])}; {place} {phase}')
            dependencies.append("needs:" + part.name)
            phases.append("copy:" + part.name)
        put("target:" + name, f'''isa = PBXNativeTarget; buildConfigurationList = {ident(f"target:{name}:configs")};
        buildPhases = {listing(phases)}; buildRules = (); dependencies = {listing(dependencies)};
        fileSystemSynchronizedGroups = {listing("folder:" + folder for folder in target.folders)};
        name = {name}; packageProductDependencies = {listing(f"dependency:{name}:{product}" for product in target.products)}; productName = {name};
        productReference = {ident("product:" + name)}; productType = "com.apple.product-type.{target.kind}";''')
    put("project", f'''isa = PBXProject; attributes = {{ BuildIndependentTargetsInParallel = 1; LastUpgradeCheck = 2700; }};
        buildConfigurationList = {ident("project:configs")}; developmentRegion = en; hasScannedForEncodings = 0;
        knownRegions = (en,it,Base,); mainGroup = {ident("root")}; minimizedProjectReferenceProxies = 1;
        packageReferences = ({ident("package")},); preferredProjectObjectVersion = 77;
        productRefGroup = {ident("products")}; projectDirPath = ""; projectRoot = ""; targets = {listing("target:" + target.name for target in TARGETS)};''')

    folder = ROOT / f"{NAME}.xcodeproj"
    folder.mkdir(exist_ok=True)
    (folder / "project.pbxproj").write_text(
        "// !$*UTF8*$!\n{\n\tarchiveVersion = 1;\n\tclasses = {};\n\tobjectVersion = 77;\n\tobjects = {\n"
        + "\n".join(objects) + "\n\t};\n\trootObject = " + ident("project") + ";\n}\n")
    schemes = folder / "xcshareddata" / "xcschemes"
    schemes.mkdir(parents=True, exist_ok=True)
    reference = (f'<BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{ident("target:" + NAME)}" '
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
