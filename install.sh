#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
source_app="dist/Lumen.app"
apps="$HOME/Applications"
target="$apps/Lumen.app"
verify_bundle() {
  codesign --verify --deep --strict "$1"
  [[ "$(plutil -extract CFBundleIdentifier raw "$1/Contents/Info.plist")" == app.lumenxr.Lumen ]]
}
verify_bundle "$source_app"
if pgrep -x LumenStack >/dev/null || pgrep -x Lumen >/dev/null; then
  echo "Quit Lumen and Lumen Stack before installing." >&2
  exit 1
fi
mkdir -p "$apps"
stage=$(mktemp -d "$apps/.lumen-install.XXXXXXXX")
ditto "$source_app" "$stage/Lumen.app"
verify_bundle "$stage/Lumen.app"
if [[ -e "$target" ]]; then
  verify_bundle "$target" || { echo "A different Lumen build exists. Move it out of ~/Applications before installing this build." >&2; exit 1; }
  mv "$target" "$stage/previous-bundle"
fi
if ! mv "$stage/Lumen.app" "$target"; then
  if [[ -d "$stage/previous-bundle" ]]; then mv "$stage/previous-bundle" "$target"; fi
  exit 1
fi
echo "Installed $target"
