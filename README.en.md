<p align="center"><img src="assets/branding/QuotaBar.png" width="76" height="76" alt=""></p>
<h1 align="center">QuotaBar</h1>
<p align="center">Check remaining Codex quota and reset times in the Mac menu bar or Windows system tray.<br>Switch your default account or use another account for just one task.</p>
<p align="center"><a href="README.md">简体中文</a> · <strong>English</strong> · <a href="https://github.com/imchenhua/QuotaBar/releases">Releases and checksums</a></p>

## Choose a download

| Your computer | Download | Channel |
| :--- | :--- | :--- |
| Mac · Apple silicon, macOS 27 or later | **[Download DMG](https://github.com/imchenhua/QuotaBar/releases/latest/download/QuotaBar-arm64.dmg)** | Stable |
| Windows · Intel or AMD (most PCs) | **[Download x64 ZIP](https://github.com/imchenhua/QuotaBar/releases/download/windows-v2.7.0-preview.3/QuotaBar-Windows-x64-Preview3.zip)** | Preview 3 |
| Windows · Snapdragon or other Arm processor | **[Download ARM64 ZIP](https://github.com/imchenhua/QuotaBar/releases/download/windows-v2.7.0-preview.3/QuotaBar-Windows-ARM64-Preview3.zip)** | Preview 3 |

Not sure which Windows build to pick? Check **Settings → System → About → System type** for **x64** or **ARM**. The Windows preview is unsigned and the Mac app is not notarized by Apple. Verify your download source.

## Get started

Install [Codex CLI](https://github.com/openai/codex) and sign in with a ChatGPT subscription to see quotas. An API key alone does not provide subscription quotas.

- **Mac:** Open the DMG, double-click **Install QuotaBar**, then select **Install QuotaBar**. Click **Q** in the menu bar.
- **Windows:** Extract the ZIP and run **QuotaBar.exe**. Click the tray icon near the clock, expanding hidden icons if necessary. No separate .NET installation is needed. If Codex is not detected, use **Select codex.exe** to locate your CLI.

Use **Settings → Add GPT account** to add accounts without changing your default.

## Read quotas and choose an account

Bars and percentages show **remaining** quota. Hover over a countdown to see the reset time. When the timer expires, QuotaBar waits for Codex to confirm the new quota.

<p align="center">
  <img src="assets/screenshots/01-多账号额度.png" width="46%" alt="Remaining quotas for two sample accounts">
  <img src="assets/screenshots/02-切换后深色模式.png" width="46%" alt="After switching the default account in dark mode">
</p>

<p align="center"><sub>macOS interface · Sample accounts · Light and dark modes</sub></p>

| Goal | Action | Default account |
| :--- | :--- | :--- |
| Use another account for one task | Use the terminal icon to launch Codex with that account | Unchanged |
| Use another account in future terminals | Click **Switch** next to that account, then open a new terminal | Changed |

<details>
<summary><strong>Which clients follow a switch? How do I switch back?</strong></summary>

Only clients sharing the default Codex sign-in or inheriting the relevant `CODEX_HOME` can follow. Restart open terminals and clients if needed. Independent OAuth, keychain and API key sign-ins do not change. Compatible Rebon versions on Mac can also launch a provider or host Codex.

- **Mac:** Finish sign-in or token renewal first. Switching requires two distinct accounts with private file-based sign-ins on the same volume. QuotaBar verifies their identities, swaps their `auth.json` files atomically and verifies them again. Click **Switch** on the original account to go back.
- **Windows:** The first switch asks for confirmation before changing the user variable `CODEX_HOME`. Each directory has separate settings and history. Sign-in files are not copied. Choose **Settings → Restore original Codex home** to go back. Removing an account from the list keeps its directory.

</details>

## Subscription prices and low alerts

Select [PriceAI](https://priceai.cc/channels) to compare four plans. Click a plan to pin it or the arrow to check the source. Optional alerts track new lows for the pinned plan **on this device**. These Mac screenshots show past third-party offers, not official or current prices.

<p align="center">
  <img src="assets/screenshots/03-订阅比价.png" width="46%" alt="Subscription prices">
  <img src="assets/screenshots/04-套餐置顶.png" width="46%" alt="Pinned plan and optional local low alerts">
</p>

## Keyboard shortcuts

| In the panel | Mac | Windows |
| :--- | :--- | :--- |
| Refresh quotas or prices | `⌘R` | `Ctrl+R` or `F5` |
| Open Settings | `⌘,` | `Ctrl+,` |
| Pin a plan on the prices page | `⌘1` to `⌘4` | `Ctrl+1` to `Ctrl+4` |
| Return home | `Esc` | `Esc` |

<details>
<summary><strong>What data is shared? Can I disable prices?</strong></summary>

Account settings and caches stay on your device. Quota checks use Codex CLI without starting a model conversation. Prices are enabled by default. Requests to `data.priceai.cc` do not include Codex sign-in details. Settings let you turn off prices, pause background refreshes or reduce polling on battery.

</details>

<details>
<summary><strong>How do I update?</strong></summary>

- **Mac:** Choose **Settings → Check for Updates**. Sparkle verifies the signed feed and update archive. The DMG installer backs up an existing app before replacing `~/Applications/QuotaBar.app`. Since 2.7, Claude features are no longer available. Upgrading does not remove old account data.
- **Windows:** Quit the old app from the tray, then extract and run the new build. Use the table above or the [Windows preview release](https://github.com/imchenhua/QuotaBar/releases/tag/windows-v2.7.0-preview.3). GitHub’s Latest label points to the stable Mac release. Native Windows testing is still pending.

</details>

<details>
<summary><strong>Build from source</strong></summary>

For Windows, install the .NET 10 SDK and run these commands from the repository root. Replace `win-x64` with `win-arm64` for Arm.

```sh
cd windows
dotnet run --project tests/Checks.csproj -c Release
dotnet publish QuotaBar.csproj -c Release -r win-x64 --self-contained true
```

Run `QuotaBar.exe --demo` on Windows to preview sample data offline without changing your real accounts.

For Mac, install Xcode Command Line Tools and run `bash build.sh` and `bash scripts/check.sh` from the repository root. The output is `build/QuotaBar.app`. See the [Chinese README](README.md) for publishing instructions.

</details>

[Sparkle license](support/Sparkle-LICENSE)
