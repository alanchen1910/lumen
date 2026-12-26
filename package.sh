#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
./build.sh
version=$(plutil -extract CFBundleShortVersionString raw dist/Lumen.app/Contents/Info.plist)
name="Lumen-$version-arm64"
stage=$(mktemp -d "./.build.XXXXXXXX")
mkdir "$stage/image"
ditto dist/Lumen.app "$stage/image/Lumen.app"
ln -s /Applications "$stage/image/Applications"
cp Install.txt "$stage/image/Install.txt"
for file in "$stage/image/Lumen.app/Contents"/{MacOS/*,Frameworks/*.dylib}; do
  lipo -verify_arch arm64 "$file"
  xcrun vtool -show-build "$file" | awk '/minos/ {seen=1; if ($2+0>14) exit 1} END {if (!seen) exit 1}' || {
    echo "Check the deployment target of $file" >&2
    exit 1
  }
done
codesign --verify --strict --deep "$stage/image/Lumen.app"
hdiutil create -quiet -volname "Lumen $version" -srcfolder "$stage/image" -format UDZO -fs HFS+ "$stage/$name.dmg"
hdiutil verify -quiet "$stage/$name.dmg"
mv "$stage/$name.dmg" dist/
cd dist
shasum -a 256 "$name.dmg" > "$name.dmg.sha256"
echo "Created dist/$name.dmg"
