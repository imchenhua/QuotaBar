# QuotaBar

在 Mac 菜单栏查看多个 Codex 账号的剩余额度和重置时间，点「切换」更换默认账号。

**[下载 QuotaBar（DMG）](https://github.com/imchenhua/QuotaBar/releases/latest/download/QuotaBar-arm64.dmg)** · [查看版本更新](https://github.com/imchenhua/QuotaBar/releases) · [English](README.en.md)

<p align="center">
  <img src="assets/screenshots/01-多账号额度.png" width="46%" alt="多个账号的剩余额度和重置时间">
  <img src="assets/screenshots/02-切换后深色模式.png" width="46%" alt="切换默认账号后的深色界面">
</p>

截图使用示例账号与额度。**从 2.6 升级请注意：** 2.7 起专注 GPT / Codex，不再提供 Claude 功能。升级不会主动清除旧账号资料。

## 安装

需要 **Apple Silicon、macOS 27 或更新版本**。先安装 [Codex CLI](https://github.com/openai/codex)，使用 ChatGPT 订阅账号登录。仅使用 API Key 时没有订阅额度窗口。

1. 下载并打开 `QuotaBar-arm64.dmg`，双击 **Install QuotaBar** → **安装 QuotaBar**。安装器会备份原应用，安装至 `~/Applications/QuotaBar.app`。
2. 点击菜单栏的 **Q**。在「设置 → 添加 GPT 账号」中登录其他账号。新增账号采用独立登录目录，不会切走当前账号。
3. 已安装旧版可在「设置 → 检查更新」升级。应用使用 Sparkle 验证更新源和 ZIP 签名；应用尚未经过 Apple 公证。如系统拦截，请先核对下载来源，再到「系统设置 → 隐私与安全性」查看提示。

## 查看额度与切换账号

- 百分比和进度条均表示**剩余**。按接口实际返回的窗口展示 5 小时、7 天等限额。悬停查看预计重置时间；到点后复核，不把倒计时结束当成已恢复。
- 多账号时，点目标账号旁的「切换」。QuotaBar 会核对双方身份，原子交换两个 `auth.json` 并复核。原账号保留在另一行，可切回。切换前请先结束正在登录或续期的操作。
- 仅支持同一卷上、当前用户私有、使用文件登录的两个不同 Codex 账号。共用该默认登录的客户端可跟随切换；已打开的会话可能需要重启。独立 OAuth、钥匙串和 API Key 不随之切换。
- 只想临时使用另一个账号？点击终端图标选择账号启动新会话，不修改默认登录。兼容的 Rebon 版本也可选择 provider 或托管 Codex。
- `⌘R` 刷新当前页面，`⌘,` 打开设置，`Esc` 返回。支持中文、英文、深浅色模式和电池供电时降频。

## 订阅比价

<p align="center">
  <img src="assets/screenshots/03-订阅比价.png" width="46%" alt="Plus 与 Pro 四档第三方报价">
  <img src="assets/screenshots/04-套餐置顶.png" width="46%" alt="置顶套餐与本机新低提醒">
</p>

点击首页的 [PriceAI](https://priceai.cc/channels) 报价，选择一档置顶，点右侧箭头查看来源。可为置顶套餐开启本机新低提醒。截图价格仅为拍摄时的第三方报价，不是官方定价或购买保证。

账号与缓存保存在本机。额度查询通过 Codex CLI 完成，不发起模型对话。比价默认开启，通过 `data.priceai.cc` 获取公开快照，不附带 Codex 账号或凭据；可在设置中关闭。

## 开发：从源码构建

安装 Xcode Command Line Tools 后运行：

```sh
bash build.sh
bash scripts/check.sh
```

构建结果位于 `build/QuotaBar.app`。构建脚本会下载并校验固定版本的 Sparkle。发行版以 `CODEX_ONLY` 编译，不打包旧版凭据助手。`bash scripts/channels_preview.sh` 可运行比价回归测试并生成独立预览。

退出现有 QuotaBar 后，可运行 `python3 scripts/install.py` 安装，再运行 `python3 scripts/start.py` 启动并配置登录时启动。安装前会备份旧应用。

## 开发：发布更新

`Info.plist` 中的版本号、构建号必须随新版本递增。配置自己的更新签名密钥、公钥和更新源后，运行：

```sh
python3 scripts/package_release.py
python3 scripts/package_dmg.py
```

脚本验证应用签名与更新公钥，生成应用压缩包、签名的 `appcast.xml`、DMG 安装器与 SHA-256 清单。签名私钥留在发布者机器的 `~/.local/share/quotabar-update-signing/ed25519.key`，不可提交仓库或放入应用。

发布时将版本目录中的 `.zip`、`.dmg`、`appcast.xml`、`SHA256SUMS` 上传至对应 GitHub Release，核对公开下载地址。自动更新使用签名 ZIP，首次安装使用 DMG。

维护者完成代码提交并登录正确 GitHub 账号后，也可以运行 `python3 scripts/publish_release.py --notes-file CHANGELOG.md`。脚本会核对账号、公开仓库、文件摘要和版本标签，推送源码并发布，再核验公开下载内容。

Sparkle 的许可证见 [support/Sparkle-LICENSE](support/Sparkle-LICENSE)。
