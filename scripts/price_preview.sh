#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app="build/QuotaBar 比价预览.app"
files=(Localization.swift Core.swift Settings.swift Views.swift preview/PriceBook.swift preview/PricePreview.swift)
flags=(-D CODEX_ONLY -D PRICE_PREVIEW -parse-as-library)
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
swiftc "${flags[@]}" -O "${files[@]}" -o "$app/Contents/MacOS/PricePreview"
cp preview/Info.plist "$app/Contents/Info.plist"
cp QuotaBar.icns "$app/Contents/Resources/"
codesign --force --sign - --identifier dev.rebon.quotabar.price-preview "$app"
codesign --verify --deep --strict "$app"
swiftc "${flags[@]}" -D PRICE_RENDER "${files[@]}" tests/PricePreviewRegression.swift -o build/test-price-preview
build/test-price-preview
