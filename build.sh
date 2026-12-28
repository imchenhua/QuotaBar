#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build
python3 scripts/fetch_sparkle.py
# 从干净目录组装，避免旧版凭据助手残留在应用包中。
app=$(mktemp -d build/quotabar.XXXXXX)/QuotaBar.app
contents="$app/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources/Localization" "$contents/Frameworks"
ditto vendor/Sparkle-2.10.1/Sparkle.framework "$contents/Frameworks/Sparkle.framework"
swiftc -O -D CODEX_ONLY -parse-as-library -F vendor/Sparkle-2.10.1 -framework Sparkle -Xlinker -rpath -Xlinker @executable_path/../Frameworks App.swift AppUpdater.swift MenuBarLogo.swift CodexUsage.swift CodexAccounts.swift CLISessions.swift Localization.swift Core.swift Settings.swift System.swift Views.swift PriceRadar.swift preview/Channels.swift preview/ChannelViews.swift -o "$contents/MacOS/QuotaBar"
cp QuotaBar.icns "$contents/Resources/QuotaBar-Mint.icns"
cp support/Sparkle-LICENSE "$contents/Resources/Sparkle-LICENSE"
python3 -c '
import json, pathlib, sys
catalog = json.loads(pathlib.Path("Localization/en.json").read_text())
entries = {k: v for k, v in catalog.items() if "claude" not in (k + v).lower()}
pathlib.Path(sys.argv[1]).write_text(json.dumps(entries, ensure_ascii=False))
' "$contents/Resources/Localization/en.json"
cp Info.plist "$contents/Info.plist"
codesign --force --sign - --identifier dev.rebon.quotabar "$app"
codesign --verify --deep --strict "$app"
if [ -d build/QuotaBar.app ]; then mv build/QuotaBar.app "${app%/*}/previous.noindex"; fi
mv "$app" build/QuotaBar.app
