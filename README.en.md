# QuotaBar

See remaining quotas and reset times for multiple Codex accounts. Switch your default account from the macOS menu bar.

**[Download QuotaBar (DMG)](https://github.com/imchenhua/QuotaBar/releases/latest/download/QuotaBar-arm64.dmg)** · [Releases](https://github.com/imchenhua/QuotaBar/releases) · [简体中文](README.md)

<p align="center">
  <img src="assets/screenshots/01-多账号额度.png" width="46%" alt="Remaining quotas for two sample accounts">
  <img src="assets/screenshots/02-切换后深色模式.png" width="46%" alt="After switching the default account in dark mode">
</p>

**Upgrading from 2.6?** Version 2.7 focuses on GPT / Codex. It removes Claude features without deleting your previous account data.

## Install

1. Download and open the DMG.
2. Double-click **Install QuotaBar**, then click **Install QuotaBar**. It installs and opens the app for you.
3. Sign in to [Codex CLI](https://github.com/openai/codex) with a ChatGPT subscription. Click **Q** in the menu bar to add more accounts in Settings.

No terminal commands are needed to install the app. Signed updates are checked, downloaded, and installed automatically; change these preferences or check manually in Settings.

Requires **Apple Silicon and macOS 27 or later**. The app is locally signed and is not yet notarized by Apple. If macOS blocks it, review the app in System Settings → Privacy & Security.

## Features

- Bars and percentages show **remaining** quota. Windows come from Codex; the app checks again after a scheduled reset. A quota check does not start a conversation.
- Additional accounts use isolated directories. **Switch** verifies the two identities, swaps their `auth.json` files atomically, then verifies again. Switch back using the previous account’s row. Finish any active sign-in or token renewal first.
- Switching requires two distinct accounts with private file-based sign-ins on the same volume. Clients sharing the default Codex sign-in may need to restart. Separate OAuth, keychain and API key sign-ins do not switch.
- The terminal menu starts an isolated session without changing the default. Compatible Rebon versions can also launch a provider or host Codex.
- Switch languages, pause refreshes or reduce polling on battery. Press `⌘R` to refresh, `⌘,` for Settings and `Esc` to return.

## Subscription prices

<p align="center">
  <img src="assets/screenshots/03-订阅比价.png" width="46%" alt="Subscription prices">
  <img src="assets/screenshots/04-套餐置顶.png" width="46%" alt="Pinned plan and optional local low alerts">
</p>

Pin a plan, open its source with the arrow, or enable alerts for new lows observed on this Mac. [PriceAI](https://priceai.cc/channels) aggregates third-party offers, not official prices. Screenshots show sample accounts and historical quotes. Prices are enabled by default and can be turned off in Settings. The public feed at `data.priceai.cc` receives no Codex sign-in details.

The installer backs up an existing installation before replacing `~/Applications/QuotaBar.app`. Sparkle verifies the signed feed and update archive.

See the [development instructions](README.md#开发从源码构建) for building and publishing. Sparkle's license is included in [support/Sparkle-LICENSE](support/Sparkle-LICENSE).
