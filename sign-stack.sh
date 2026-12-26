#!/bin/bash
set -euo pipefail
bundle="${1:?Specify the staged app bundle}"
identity="${LUMEN_SIGN_IDENTITY:-}"
if [[ -z "$identity" ]]; then
  identities=$(security find-identity -v -p codesigning | awk '/"Apple Development:/{print $2}')
  if [[ -z "$identities" || "$identities" == *$'\n'* ]]; then
    echo "Set LUMEN_SIGN_IDENTITY to one development identity, or - for ad hoc builds." >&2
    exit 1
  fi
  identity="$identities"
fi
for file in "$bundle"/Contents/Frameworks/*.dylib "$bundle/Contents/MacOS/BeastBridge" "$bundle/Contents/MacOS/LumenVision" "$bundle"; do
  codesign --force --timestamp=none --sign "$identity" "$file"
done
codesign --verify --deep --strict "$bundle"
