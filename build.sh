#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
sdk="${LUMEN_SDK:-SDK}"
if [[ ! -f "$sdk/include/viture_glasses_provider.h" || ! -f "$sdk/aarch64/libglasses.dylib" ]]; then
  echo "Unpack the VITURE XR Glasses SDK for macOS arm64 in SDK/ or set LUMEN_SDK." >&2
  exit 1
fi
stage=$(mktemp -d "./.build.XXXXXXXX")
app="$stage/Lumen.app/Contents"
mkdir -p "$app/MacOS" "$app/Frameworks" "$app/Resources"
cat > "$app/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>Lumen</string>
<key>CFBundleIdentifier</key><string>app.lumenxr.Lumen</string>
<key>CFBundleName</key><string>Lumen</string>
<key>CFBundleDisplayName</key><string>Lumen</string>
<key>CFBundleIconFile</key><string>Lumen.icns</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.4.1</string>
<key>CFBundleVersion</key><string>7</string>
<key>NSCameraUsageDescription</key><string>Estimate lean from the VITURE Beast camera to magnify your desktop. Frames are processed locally while lean-to-zoom is enabled.</string>
<key>LSUIElement</key><true/>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSHumanReadableCopyright</key><string>Lumen · Independent community build for Apple silicon</string>
</dict></plist>
PLIST
icons="$stage/Lumen.iconset"
mkdir "$icons"
for n in 16 32 128 256 512; do
  sips -z "$n" "$n" Assets/Lumen.png --out "$icons/icon_${n}x${n}.png" >/dev/null
  sips -z "$((2*n))" "$((2*n))" Assets/Lumen.png --out "$icons/icon_${n}x${n}@2x.png" >/dev/null
done
iconutil -c icns "$icons" -o "$app/Resources/Lumen.icns"
if [[ ! -x .build-stack/frozen/LumenVision || TrackingLab/markerless.py -nt .build-stack/frozen/LumenVision || build-vision.sh -nt .build-stack/frozen/LumenVision ]]; then
  ./build-vision.sh
fi
cp .build-stack/frozen/LumenVision "$app/MacOS/"
cp .build-stack/frozen/Vision-Notices.txt "$app/Resources/"
cp README.md LICENSE "$app/Resources/"
cp -L "$sdk"/aarch64/*.dylib "$app/Frameworks/"
cp "$sdk/LICENSE" "$app/Resources/VITURE-LICENSE.txt"
cp "$sdk/NOTICE" "$app/Resources/VITURE-NOTICE.txt"
clang++ -std=c++17 -target arm64-apple-macos14 -I"$sdk/include" Bridge.cpp -L"$sdk/aarch64" -lglasses -framework IOKit -framework CoreFoundation -Wl,-rpath,@executable_path/../Frameworks -o "$app/MacOS/BeastBridge"
clang -fobjc-arc -mmacosx-version-min=14 -c Virtual.m -o "$stage/Virtual.o"
swiftc -O -parse-as-library -module-cache-path "${TMPDIR:-/tmp}/LumenCache" -target arm64-apple-macos14 -import-objc-header Virtual.h Lumen.swift Stack.swift Login.swift LeanCamera.swift TrackingLab/Lean.swift Pointer.swift Renderer.swift "$stage/Virtual.o" -o "$app/MacOS/Lumen"
./sign-stack.sh "$stage/Lumen.app"
mkdir -p dist
if [[ -d dist/Lumen.app ]]; then mv dist/Lumen.app "$stage/previous.app"; fi
mv "$stage/Lumen.app" dist/
ditto -c -k --keepParent dist/Lumen.app "$stage/Lumen.zip"
mv "$stage/Lumen.zip" dist/Lumen.zip
echo "Built dist/Lumen.app and dist/Lumen.zip"
