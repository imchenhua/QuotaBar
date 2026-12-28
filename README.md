<p align="center"><img src="assets/branding/QuotaBar.png" width="76" height="76" alt=""></p>
<h1 align="center">QuotaBar</h1>
<p align="center">在 Mac 菜单栏或 Windows 系统托盘查看 Codex 剩余额度和重置时间。<br>切换默认账号，也可以只为一次任务打开另一个账号。</p>
<p align="center"><strong>简体中文</strong> · <a href="README.en.md">English</a> · <a href="https://github.com/imchenhua/QuotaBar/releases">版本记录与校验值</a></p>

## 选择下载

| 你的电脑 | 下载 | 版本 |
| :--- | :--- | :--- |
| Mac · Apple 芯片，macOS 27 或更新版本 | **[下载 DMG](https://github.com/imchenhua/QuotaBar/releases/latest/download/QuotaBar-arm64.dmg)** | 稳定版 |
| Windows · Intel 或 AMD（大多数电脑） | **[下载 x64 ZIP](https://github.com/imchenhua/QuotaBar/releases/download/windows-v2.7.0-preview.2/QuotaBar-Windows-x64-Preview2.zip)** | Preview 2 |
| Windows · 骁龙等 ARM 电脑 | **[下载 ARM64 ZIP](https://github.com/imchenhua/QuotaBar/releases/download/windows-v2.7.0-preview.2/QuotaBar-Windows-ARM64-Preview2.zip)** | Preview 2 |

**不知道选哪个 Windows 版本？** 按 `Win+I`，在 **系统 → 系统信息（关于）** 中查看「系统类型」。显示 x64 选 x64，显示 ARM 选 ARM64。

Windows 版尚未数字签名，Mac 版尚未通过 Apple 公证。请核对下载来源。

## 第一次使用

查看真实额度需要先安装 [Codex CLI](https://github.com/openai/codex)，并用 ChatGPT 订阅账号登录。仅使用 API Key 不会显示订阅额度。

- **Mac**：打开 DMG，双击 **Install QuotaBar** → **安装 QuotaBar**，然后点菜单栏的 **Q**。
- **Windows**：解压 ZIP，双击 **QuotaBar.exe**，然后点任务栏右下角的图标。看不到图标时展开隐藏图标。无需另装 .NET。若未自动连接，点「选择 codex.exe」指定已安装的 Codex CLI。

点 **设置 → 添加 GPT 账号** 可以继续添加账号。添加不会改变当前默认账号。

## 看懂额度，选对账号

进度条和百分比都表示**剩余**。例如，5 小时窗口剩余 20% 时，7 天窗口可能还剩 80%。悬停在倒计时上可查看预计重置时间。到点后以 Codex 返回的新额度为准。

<p align="center">
  <img src="assets/screenshots/01-多账号额度.png" width="46%" alt="多个账号的剩余额度和重置时间">
  <img src="assets/screenshots/02-切换后深色模式.png" width="46%" alt="切换默认账号后的深色界面">
</p>

<p align="center"><sub>macOS 实际界面 · 示例账号 · 浅色与深色模式</sub></p>

| 你想做什么 | 操作 | 对默认账号的影响 |
| :--- | :--- | :--- |
| 只用另一个账号跑一次任务 | 点击终端图标，使用指定账号启动 Codex | 不变 |
| 让以后新开的终端使用另一个账号 | 在目标账号旁点 **切换**，再新开终端 | 更改默认账号 |

<details>
<summary><strong>切换会影响哪些客户端？如何切回？</strong></summary>

只有共用 Codex 默认登录或继承相应 `CODEX_HOME` 的客户端才可能跟随。已打开的终端或客户端可能需要完全退出后重开。独立 OAuth、钥匙串和 API Key 登录不会跟随。兼容的 Rebon 版本在 Mac 上也可选择 provider 或托管 Codex。

- **Mac**：先结束登录或续期操作。两个不同账号须使用同一卷上、当前用户私有的文件登录。QuotaBar 核对双方身份，原子交换 `auth.json` 后再核对。点原账号旁的「切换」即可切回。
- **Windows**：首次切换会请求确认，修改当前用户的 `CODEX_HOME`。不同目录有独立配置和历史，不复制登录文件。用 **设置 → 恢复原来的 Codex 目录** 还原。移除账号只从列表移除，保留本地目录。

</details>

## 订阅比价与新低提醒

点面板上的 [PriceAI](https://priceai.cc/channels) 查看四档套餐，点套餐置顶，点右侧箭头查看来源。新低提醒只看置顶套餐，比较的是**这台设备记录过的最低价**。以下是 macOS 截图，第三方历史报价不代表官方定价或当前成交价。

<p align="center">
  <img src="assets/screenshots/03-订阅比价.png" width="46%" alt="Plus 与 Pro 四档第三方报价">
  <img src="assets/screenshots/04-套餐置顶.png" width="46%" alt="置顶套餐与本机新低提醒">
</p>

## 常用操作

| 面板内操作 | Mac | Windows |
| :--- | :--- | :--- |
| 刷新额度或报价 | `⌘R` | `Ctrl+R` 或 `F5` |
| 打开设置 | `⌘,` | `Ctrl+,` |
| 比价页置顶套餐 | `⌘1` 至 `⌘4` | `Ctrl+1` 至 `Ctrl+4` |
| 返回首页 | `Esc` | `Esc` |

<details>
<summary><strong>数据发给谁？可以关掉比价吗？</strong></summary>

账号与缓存保存在本机。QuotaBar 通过 Codex CLI 查询额度，不发起模型对话。比价默认开启，从 `data.priceai.cc` 读取公开报价，不附带 Codex 账号或凭据。可在设置中关闭比价、暂停后台刷新或在电池供电时降低刷新频率。

</details>

<details>
<summary><strong>怎么更新？</strong></summary>

- **Mac**：在「设置 → 检查更新」升级，Sparkle 会验证更新源和 ZIP 签名。DMG 安装器会备份原应用，安装至 `~/Applications/QuotaBar.app`。从 2.6 升级请注意：2.7 起不再提供 Claude 功能，不主动删除旧账号资料。
- **Windows**：先在托盘菜单退出旧版，再解压并启动新版。请使用上表或 [Windows 预览版发布页](https://github.com/imchenhua/QuotaBar/releases/tag/windows-v2.7.0-preview.2) 的安装包。GitHub 标记为 Latest 的是 Mac 稳定版。Windows 预览版尚未完成实机验收。

</details>

<details>
<summary><strong>开发：从源码构建与发布</strong></summary>

### Windows

安装 .NET 10 SDK，在仓库根目录执行以下命令。ARM 设备将 `win-x64` 改为 `win-arm64`。

```sh
cd windows
dotnet run --project tests/Checks.csproj -c Release
dotnet publish QuotaBar.csproj -c Release -r win-x64 --self-contained true
```

在 Windows 上运行 `QuotaBar.exe --demo` 可离线查看示例，不会切换真实账号。

### macOS

安装 Xcode Command Line Tools 后运行：

```sh
bash build.sh
bash scripts/check.sh
```

构建结果位于 `build/QuotaBar.app`。构建脚本会下载并校验固定版本的 Sparkle。发行版以 `CODEX_ONLY` 编译，不打包旧版凭据助手。`bash scripts/channels_preview.sh` 可运行比价回归测试并生成独立预览。

退出现有 QuotaBar 后，可运行 `python3 scripts/install.py` 安装，再运行 `python3 scripts/start.py` 启动并配置登录时启动。安装前会备份旧应用。

### 发布 macOS 更新

`Info.plist` 中的版本号、构建号必须随新版本递增。配置自己的更新签名密钥、公钥和更新源后，运行：

```sh
python3 scripts/package_release.py
python3 scripts/package_dmg.py
```

脚本验证应用签名与更新公钥，生成应用压缩包、签名的 `appcast.xml`、DMG 安装器与 SHA-256 清单。签名私钥留在发布者机器的 `~/.local/share/quotabar-update-signing/ed25519.key`，不可提交仓库或放入应用。

发布时将版本目录中的 `.zip`、`.dmg`、`appcast.xml`、`SHA256SUMS` 上传至对应 GitHub Release，核对公开下载地址。自动更新使用签名 ZIP，首次安装使用 DMG。

维护者完成代码提交并登录正确 GitHub 账号后，也可以运行 `python3 scripts/publish_release.py --notes-file CHANGELOG.md`。脚本会核对账号、公开仓库、文件摘要和版本标签，推送源码并发布，再核验公开下载内容。

</details>

Sparkle 的许可证见 [support/Sparkle-LICENSE](support/Sparkle-LICENSE)。
