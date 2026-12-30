#!/usr/bin/env python3
"""Run the image gallery and share preview suites against the built Debug app."""
import os
import platform
from pathlib import Path
from regression_resources import built_app_link_args, copy_core_resources
import subprocess
import sys
import plistlib
import shutil
import tempfile

root = Path(__file__).resolve().parents[2]
environment = os.environ.copy()
environment.setdefault("DEVELOPER_DIR", "/Applications/Xcode.app/Contents/Developer")

derived_data = Path(os.environ.get("ASKY_DERIVED_DATA", root / "build/DerivedData"))
products = derived_data / "Build/Products/Debug"
if not (products / "Search.o").exists():
    sys.exit("Build the Debug app with the README command first.")

sources = [path for path in sorted((root / "App/Sources").rglob("*.swift"))
           if path.stem != "AskyApp"]
command = ["xcrun", "swiftc", "-parse-as-library", "-swift-version", "6", "-D", "DEBUG",
           "-target", platform.machine() + "-apple-macos14.0", "-I", str(products)]
command += ["-external-plugin-path", "/Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/usr/lib/swift/host/plugins#/Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/usr/bin/swift-plugin-server"]
maps = derived_data / "Build/Intermediates.noindex/GeneratedModuleMaps"
for path in sorted(maps.glob("*.modulemap")):
    command += ["-Xcc", "-fmodule-map-file=" + str(path)]
for relative in ["swift-cmark/src/include", "swift-cmark/extensions/include"]:
    command += ["-I", str(derived_data / "SourcePackages/checkouts" / relative)]
test_source = "ChatSharePreviewRegression.swift" if "--share-preview" in sys.argv else "ChatImageGalleryRegression.swift"
test_files = [root / "App/Tests" / test_source]
reused, link_args = built_app_link_args(root, derived_data, products, sources, test_files)
if not reused:
    command += ["-whole-module-optimization"]
command += link_args
artifacts = derived_data / "ImagePreviewRegression" if "ASKY_DERIVED_DATA" in os.environ else root / "build"
artifacts.mkdir(parents=True, exist_ok=True)
binary = artifacts / "image-preview-regression"
command += ["-lsqlite3", "-lcurl", "-o", str(binary)]
sdk = subprocess.check_output(["xcrun", "--sdk", "macosx", "--show-sdk-path"], env=environment, text=True).strip()
command += ["-sdk", sdk]
subprocess.run(command, env=environment, cwd=root, check=True)
bundle = artifacts / "ImagePreviewRegression.app/Contents"
(bundle / "MacOS").mkdir(parents=True, exist_ok=True)
(bundle / "Resources").mkdir(exist_ok=True)
copy_core_resources(products, bundle / "Resources")
shutil.copytree(products / "SwiftMath_SwiftMath.bundle", bundle / "Resources/SwiftMath_SwiftMath.bundle", dirs_exist_ok=True)
executable = bundle / "MacOS/ImagePreviewRegression"
executable.unlink(missing_ok=True)
shutil.copy2(binary, executable)
shutil.copy2(products / "Asky.app/Contents/Resources/Assets.car", bundle / "Resources/Assets.car")
if test_source == "ChatSharePreviewRegression.swift":
    for localization in (products / "Asky.app/Contents/Resources").glob("*.lproj"):
        shutil.copytree(localization, bundle / "Resources" / localization.name, dirs_exist_ok=True)
with (bundle / "Info.plist").open("wb") as output:
    plistlib.dump({"CFBundleExecutable": "ImagePreviewRegression", "CFBundleIdentifier": "app.asky.image-preview-regression",
                  "CFBundleName": "ImagePreviewRegression", "CFBundlePackageType": "APPL", "LSUIElement": True, "KHSourceRoot": str(root)}, output)
subprocess.run(["codesign", "--force", "--sign", "-", str(bundle.parent)], check=True)
if test_source == "ChatSharePreviewRegression.swift":
    with tempfile.TemporaryDirectory(prefix="Asky-SharePreview-") as home:
        environment.update(ASKY_ISOLATED_CREDENTIALS="1", HOME=home, CFFIXED_USER_HOME=home, TMPDIR=home)
        subprocess.run([str(executable), *sys.argv[1:]], env=environment, cwd=root, check=True)
else:
    subprocess.run([str(executable), *sys.argv[1:]], env=environment, cwd=root, check=True)
