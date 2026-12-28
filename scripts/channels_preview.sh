#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
target="build/QuotaBar Price Radar 预览.app"
app="$(mktemp -d build/radar.XXXXXX)/QuotaBar Price Radar 预览.app"
id=dev.rebon.quotabar.radar-preview
files=(Localization.swift Core.swift Settings.swift System.swift CodexUsage.swift CodexAccounts.swift CLISessions.swift Views.swift PriceRadar.swift preview/Channels.swift preview/ChannelViews.swift preview/PricePreview.swift)
flags=(-D CODEX_ONLY -D PRICE_PREVIEW -D CHANNELS_PREVIEW -parse-as-library)
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/Localization"
python3 -c '
import json, pathlib, sys
entries = json.loads(pathlib.Path("Localization/en.json").read_text())
pathlib.Path(sys.argv[1]).write_text(json.dumps({k:v for k,v in entries.items() if "claude" not in (k+v).lower()}, ensure_ascii=False))
' "$app/Contents/Resources/Localization/en.json"
swiftc "${flags[@]}" -D PRICE_RENDER "${files[@]}" tests/ChannelsRegression.swift -o build/test-channels
build/test-channels
swiftc "${flags[@]}" -O "${files[@]}" -o "$app/Contents/MacOS/ChannelsPreview"
plist="$app/Contents/Info.plist"
cp preview/Info.plist "$plist"
plutil -replace CFBundleIdentifier -string "$id" "$plist"
plutil -replace CFBundleExecutable -string ChannelsPreview "$plist"
plutil -replace CFBundleName -string 'QuotaBar Price Radar 预览' "$plist"
cp QuotaBar.icns "$app/Contents/Resources/"
codesign --force --sign - --identifier "$id" "$app"
codesign --verify --deep --strict "$app"
if [ -d "$target" ]; then mv "$target" "${app%/*}/previous.noindex"; fi
mv "$app" "$target"
