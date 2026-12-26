#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
venv="$PWD/.build-stack/vision"
if [[ ! -x "$venv/bin/python" ]]; then
  uv venv --python 3.12 "$venv"
  uv pip install --python "$venv/bin/python" opencv-python-headless==5.1.0.95 numpy==2.5.5
fi
app="dist/Lumen Tracking Lab.app"
mkdir -p "$app/Contents/"{Resources,MacOS}
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>TrackingLab</string>
<key>CFBundleIdentifier</key><string>app.lumenxr.TrackingLab</string>
<key>CFBundleName</key><string>Lumen Tracking Lab</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.1</string>
<key>CFBundleVersion</key><string>1</string>
<key>NSCameraUsageDescription</key><string>Estimate lean from the Beast camera using natural scene details or the optional marker board. Frames are processed locally and discarded.</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
cp TrackingLab/markerless.py TrackingLab/pose.py "$app/Contents/Resources/"
"$venv/bin/python" TrackingLab/pose.py --tags "$app/Contents/Resources"
swiftc -O -parse-as-library TrackingLab/Lab.swift TrackingLab/Lean.swift TrackingLab/LeanView.swift -o "$app/Contents/MacOS/TrackingLab"
identity="${LUMEN_SIGN_IDENTITY:-}"
if [[ -z "$identity" ]]; then
  identity=$(security find-identity -v -p codesigning | awk '/"Apple Development:/{print $2; exit}')
fi
test -n "$identity"
codesign --force --sign "$identity" "$app"
codesign --verify --strict "$app"
