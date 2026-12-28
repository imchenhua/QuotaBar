// 菜单栏面板与设置。
// 单列布局，不加侧边栏和筛选器。

import AppKit
import SwiftUI

private struct LocalizedText: View {
    @ObservedObject private var settings = AppSettings.shared
    let source: String
    init(_ source: String) { self.source = source }
    var body: some View { Text(verbatim: TranslationCatalog.bundled.text(source, language: settings.language)) }
}

#if !PRICE_PREVIEW
// MARK: - 面板

final class PanelNavigation: ObservableObject {
    @Published var showingSettings = false
    @Published var comparing = false
}

private struct PanelBody<Content: View>: View {
    let limit: CGFloat
    @ViewBuilder var content: () -> Content

    var body: some View {
        ViewThatFits(in: .vertical) {
            content().fixedSize(horizontal: false, vertical: true)
            ScrollView { content() }.scrollBounceBehavior(.basedOnSize).frame(height: limit)
        }
        .frame(maxHeight: limit, alignment: .top)
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct ContentView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var settings = AppSettings.shared
    @ObservedObject var codexAccounts = CodexAccounts.shared
    let prices = ChannelStore.shared
    var isPreview = false
    @StateObject private var navigation = PanelNavigation()
    var initialSettings = false

    var viewportHeight: CGFloat? = nil

    private var limit: CGFloat {
        viewportHeight ?? min(720, max(200, (NSScreen.main?.visibleFrame.height ?? 880) - 64))
    }

    var body: some View {
        ZStack(alignment: .top) {
            if navigation.comparing {
                VStack(spacing: 0) {
                    HStack(spacing: 8) {
                        Button { navigation.comparing = false } label: {
                            Image(systemName: "chevron.left").frame(width: 26, height: 26).contentShape(Rectangle())
                        }.buttonStyle(.plain).keyboardShortcut(.cancelAction).accessibilityLabel(L("返回仪表"))
                        LocalizedText("ChatGPT 代充比价").font(.headline).lineLimit(1).layoutPriority(1)
                        Spacer(minLength: 0)
                        ChannelRefresh(store: prices)
                    }
                    .padding(.horizontal, 14).frame(height: 42)
                    Divider()
                    PanelBody(limit: limit - 43) {
                        ChannelList(store: prices).padding(.horizontal, 14).padding(.vertical, 15)
                    }
                }.transition(.opacity)
            } else if navigation.showingSettings {
                VStack(spacing: 0) {
                    HStack {
                        Button { navigation.showingSettings = false } label: {
                            Image(systemName: "chevron.left").frame(width: 22, height: 22)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(L("返回仪表"))
                        .keyboardShortcut(.cancelAction)
                        LocalizedText("设置").font(.headline)
                        Spacer()
                        Text("QuotaBar \(appVersion)").font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    Divider()
                    SettingsView()
                }
                .frame(height: min(limit, 510))
                .transition(.opacity)
            } else {
                dashboard.transition(.opacity)
            }
        }
        .frame(width: 360, alignment: .top)
        .fixedSize(horizontal: false, vertical: true)
        .clipped()
        .animation(reduceMotion ? nil : .smooth(duration: 0.18), value: navigation.showingSettings)
        .animation(reduceMotion ? nil : .smooth(duration: 0.18), value: navigation.comparing)
        .background(Color(nsColor: .windowBackgroundColor))
        .environment(\.locale, settings.language.locale)
        .onDisappear { navigation.showingSettings = false; navigation.comparing = false }
        .onAppear { navigation.showingSettings = initialSettings }
        .priceRefresh(prices, active: !settings.paused && !isPreview)
    }

    private var dashboard: some View {
        VStack(spacing: 0) {
            header
                .padding(.horizontal, 14)
                .frame(height: 44)
            Divider()
            let available = limit - 45
            let minimum = CGFloat(codexAccounts.stores.count) * 60 + 4 + (prices.enabled ? 68 : 0)
            if !isPreview && minimum > available {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) { dashboardRows }.padding(14)
                }.frame(height: available)
            } else {
                PanelBody(limit: available) {
                    VStack(alignment: .leading, spacing: 12) { dashboardRows }
                        .frame(minHeight: 87, alignment: .center)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                }
            }
        }
    }

    @ViewBuilder private var dashboardRows: some View {
        ForEach(isPreview ? [CodexQuotaStore.preview] : codexAccounts.stores) { codex in
            if !isPreview && codex.id != codexAccounts.stores.first?.id { Divider() }
            CodexQuotaSection(store: codex, accounts: codexAccounts, showsSwitch: !isPreview && codexAccounts.stores.count > 1)
        }
        if let failure = codexAccounts.switchFailure, !isPreview {
            LocalizedText(failure).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
        }
        if prices.enabled && !isPreview {
            Divider()
            ChannelSummary(store: prices) { navigation.comparing = true }
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            LocalizedText("GPT 额度").font(.headline)
            if settings.paused {
                LocalizedText("已暂停").font(.caption2)
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(Color.orange.opacity(0.18), in: Capsule())
                    .foregroundStyle(.orange)
            }
            Spacer()
            if !isPreview { CLIMenu(accounts: codexAccounts) }
            Button {
                codexAccounts.refreshNow()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .symbolEffect(.rotate, options: .repeating, isActive: codexAccounts.refreshing && !reduceMotion)
                    .frame(width: 20, height: 20)
            }
            .buttonStyle(.borderless)
            .keyboardShortcut("r", modifiers: .command)
            .accessibilityLabel(L("刷新额度"))
            .help(L("立即重新获取额度；接口限流期间需等待"))
            .disabled(codexAccounts.busy)
            Button {
                navigation.showingSettings = true
            } label: {
                Image(systemName: "gearshape").frame(width: 22, height: 22).contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .keyboardShortcut(",", modifiers: .command)
            .accessibilityLabel(L("打开设置"))
            .help(L("设置"))
        }
    }
}

#if !CODEX_ONLY
// MARK: - 账号行

struct AccountRow: View {
    @ObservedObject private var settings = AppSettings.shared
    let account: Account
    let snapshot: Snapshot?
    let isActive: Bool
    let hasCredential: Bool
    let warning: String?
    let lastAttempt: Date?
    let nextAttempt: Date?
    let onSwitch: () -> Void
    let onLogin: () -> Void
    let onAdopt: () -> Void
    let onRemove: () -> Void
    var switching = false
    var switchingDisabled = false
    var switchMessage: String?
    var switchNeedsLogin = false

    private func bar(_ label: String, _ window: UsageWindow?, now: Date) -> some View {
        QuotaUsageBar(label: label, usedPercent: window?.utilization, resetsAt: window?.resetsAt)
    }

    var body: some View {
        let _ = settings.language
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text(account.name).font(.subheadline.weight(.semibold))
                if isActive {
                    LocalizedText("当前").font(.caption2)
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(Color.green.opacity(0.18), in: Capsule())
                        .foregroundStyle(.green)
                } else if !account.hasSession && !hasCredential {
                    LocalizedText("未登录").font(.caption2)
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(Color.secondary.opacity(0.15), in: Capsule())
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if let plan = snapshot?.plan {
                    Text(plan).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                if !isActive && hasCredential {
                    Button(L(switching ? "切换中…" : "切换")) { onSwitch() }
                        .buttonStyle(.bordered).controlSize(.small)
                        .disabled(switchingDisabled)
                        .help(L("切换 Claude Code 登录，不会直接切换 Rebon 或已有会话"))
                }
            }
            if let message = switchMessage {
                HStack(alignment: .top, spacing: 6) {
                    if switching { ProgressView().controlSize(.mini) }
                    LocalizedText(message).font(.caption2).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if switchNeedsLogin {
                        Button(L("重新登录")) { onLogin() }.controlSize(.small)
                            .disabled(switchingDisabled)
                    }
                }
            }
            if let warning {
                LocalizedText(warning).font(.caption2).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let snap = snapshot, snap.error == nil {
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    VStack(alignment: .leading, spacing: 7) {
                        ForEach(snap.quotaWindows) { quota in
                            if let title = quota.title {
                                LocalizedText(title).font(.caption.weight(.medium))
                            }
                            bar(quota.label, quota.window, now: context.date)
                        }
                    }
                }
            } else if let snap = snapshot, let error = snap.error {
                LocalizedText(error).font(.caption2).foregroundStyle(.orange)
            } else {
                LocalizedText("尚未取到数据").font(.caption2).foregroundStyle(.secondary)
            }
        }
    }
}

#endif
#endif

// MARK: - 额度

struct QuotaCountdownSchedule: TimelineSchedule {
    let reset: Date?

    func entries(from startDate: Date, mode: Mode) -> AnySequence<Date> {
        AnySequence(sequence(first: startDate) { current -> Date? in
            guard let reset, reset > current else { return nil }
            let remaining = reset.timeIntervalSince(current)
            if remaining < 60 { return reset }
            let minutes = ceil(remaining / 60) - 1
            return reset.addingTimeInterval(minutes > 1 ? -60 * minutes : -59.95)
        })
    }
}

struct QuotaUsageBar: View {
    let label: String
    let usedPercent: Double?
    let resetsAt: Date?
    @Environment(\.locale) private var locale

    private var resetHelp: String {
        guard let resetsAt else { return L("接口未提供重置时间") }
        let local = resetsAt.formatted(.dateTime.month().day().weekday().hour().minute().locale(locale))
        return L("预计重置：" + local)
    }

    static func remaining(_ used: Double?) -> Double? {
        guard let used, used.isFinite, used >= 0 else { return nil }
        return max(0, 100 - used)
    }

    static func remainingText(_ remaining: Double?) -> String {
        guard let remaining else { return "—" }
        let value = remaining > 0 && remaining < 1 ? "<1" : String(Int(remaining))
        return "剩余 \(value)%"
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        let remaining = Self.remaining(usedPercent)
        let pct = remaining ?? 0
        let tone: Color = pct <= 5 ? .red : (pct <= 20 ? .orange : .mint)
        HStack(spacing: 8) {
            LocalizedText(label).font(.caption).frame(width: 40, alignment: .leading)
            GeometryReader { geometry in
                Capsule().fill(Color.secondary.opacity(0.14))
                    .overlay(alignment: .leading) {
                        Capsule().fill(tone)
                            .frame(width: geometry.size.width * min(max(pct, 0), 100) / 100)
                            .animation(reduceMotion ? nil : .smooth(duration: 0.18), value: pct)
                    }
            }
            .frame(minWidth: 24, maxWidth: .infinity, minHeight: 6, maxHeight: 6)
            .accessibilityHidden(true)
            LocalizedText(Self.remainingText(remaining))
                .font(.system(size: 14, weight: .semibold).monospacedDigit())
                .foregroundStyle(remaining != nil && pct <= 20 ? tone : Color.primary)
                .lineLimit(1).minimumScaleFactor(0.86).frame(width: 84, alignment: .trailing)
                .contentTransition(.numericText(value: pct))
                .animation(reduceMotion ? nil : .smooth(duration: 0.18), value: pct)
            TimelineView(QuotaCountdownSchedule(reset: resetsAt)) { context in
                HStack(spacing: 4) {
                    if let resetsAt, resetsAt > context.date { Image(systemName: "clock").accessibilityHidden(true) }
                    let countdown = resetCountdown(resetsAt, now: context.date, chinese: locale.language.languageCode?.identifier == "zh")
                    Text(verbatim: countdown == "待刷新" ? L(countdown) : countdown)
                }.lineLimit(1).minimumScaleFactor(0.85)
            }
            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            .frame(width: 92, alignment: .trailing)
            .help(resetHelp).accessibilityHint(resetHelp)
        }
        .accessibilityElement(children: .combine)
    }
}

struct DefaultAccountAction: View {
    let current: Bool
    let switching: Bool
    let action: () -> Void

    var body: some View {
        Group {
            if current {
                Text(L("当前")).foregroundStyle(Color(nsColor: .systemTeal))
            } else if switching {
                ProgressView().controlSize(.mini).accessibilityLabel(L("切换中…"))
            } else {
                Button(L("切换"), action: action).buttonStyle(.borderless).controlSize(.small)
            }
        }
        .font(.caption.weight(.medium)).frame(minWidth: 44, minHeight: 22)
        .help(L(current ? "Codex 默认账号" : "切换 Codex 默认账号。已打开的客户端可能需要重启。"))
    }
}

#if !PRICE_PREVIEW
struct CodexQuotaSection: View {
    @ObservedObject var store: CodexQuotaStore
    @ObservedObject var accounts: CodexAccounts
    let showsSwitch: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                if let email = store.snapshot?.email {
                    Text(verbatim: email).font(.subheadline.weight(.semibold))
                        .lineLimit(1).truncationMode(.middle).textSelection(.enabled).help(email)
                } else {
                    LocalizedText(store.id == "current" ? "GPT 当前登录" : "新 GPT 账号")
                        .font(.subheadline.weight(.semibold))
                }
                Spacer(minLength: 0)
                if let message = store.message, message.contains("重试") {
                    LocalizedText(message).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        .lineLimit(1).layoutPriority(1)
                } else if let plan = store.snapshot?.plan {
                    LocalizedText(["prolite": "Pro Lite", "plus": "Plus", "pro": "Pro", "free": "Free",
                          "business": "Business", "team": "Team", "enterprise": "Enterprise", "edu": "Edu"][plan] ?? plan)
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1).layoutPriority(1)
                }
                if showsSwitch, let email = store.snapshot?.email {
                    DefaultAccountAction(current: store.id == "current", switching: accounts.switchingID == store.id) {
                        Task {
                            guard store.snapshot?.email == email, !CLISwitcher.shared.opening else { return }
                            if await accounts.switchDefault(to: store) { CLISwitcher.shared.followDefaultAccount() }
                        }
                    }
                    .disabled(store.id != "current" && !accounts.canSwitch(to: store))
                    .accessibilityLabel(L(store.id == "current" ? "Codex 默认账号" : "切换") + " " + email)
                    .layoutPriority(2)
                }
            }
            if let snapshot = store.snapshot {
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(Array(snapshot.windows.enumerated()), id: \.element.id) { index, window in
                        if window.bucket != "Codex" && (index == 0 || snapshot.windows[index - 1].bucket != window.bucket) {
                            Text(window.bucket).font(.caption.weight(.medium))
                        }
                        QuotaUsageBar(label: window.label, usedPercent: window.usedPercent, resetsAt: window.resetsAt)
                    }
                    if store.error == nil {
                        let staleAt = snapshot.fetchedAt.addingTimeInterval(1800)
                        TimelineView(.explicit([staleAt])) { _ in
                            if Date() >= staleAt {
                                LocalizedText("历史数据，等待成功刷新").font(.caption2).foregroundStyle(.orange)
                            }
                        }
                    }
                }
            } else if store.error == nil {
                LocalizedText(store.refreshing ? "正在获取额度…" : "等待获取 GPT 额度")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let error = store.error {
                LocalizedText(error + (store.snapshot == nil ? "" : "；保留上次数据"))
                    .font(.caption2).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

#if !CODEX_ONLY
struct TokenSection: View {
    @ObservedObject var settings = AppSettings.shared
    @ObservedObject var tokens = TokenStats.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                LocalizedText("Token 用量").font(.caption.weight(.semibold))
                Spacer()
                Picker(L(""), selection: Binding(
                    get: { settings.chartStyle.rawValue },
                    set: { settings.chartStyle = ChartStyle(rawValue: $0) ?? .wave })) {
                    ForEach(ChartStyle.allCases) { style in
                        LocalizedText(style.title).tag(style.rawValue)
                    }
                }
                .labelsHidden().pickerStyle(.segmented).controlSize(.mini).fixedSize()
            }

            if settings.chartStyle == .wave {
                HStack(spacing: 6) {
                    Picker(L(""), selection: Binding(
                        get: { settings.chartGranularity.rawValue },
                        set: { settings.chartGranularity = ChartGranularity(rawValue: $0) ?? .day })) {
                        ForEach(ChartGranularity.allCases) { item in
                            LocalizedText(item.title).tag(item.rawValue).help(L(item.rangeDescription))
                        }
                    }
                    .labelsHidden().pickerStyle(.segmented).controlSize(.mini).fixedSize()
                    Spacer()
                    LocalizedText("今日 \(formatTokens(tokens.totals.today))")
                        .font(.caption2).foregroundStyle(.secondary)
                }
                WaveChart(points: tokens.series(for: settings.chartGranularity))
                    .frame(height: 64)
            } else {
                HeatmapChart(points: tokens.heat)
                    .frame(height: 96)
                LocalizedText("最近 17 周 · 今日 \(formatTokens(tokens.totals.today)) · 本周 \(formatTokens(tokens.totals.week))")
                    .font(.caption2).foregroundStyle(.secondary)
            }

            HStack(spacing: 6) {
                LocalizedText("累计 \(formatTokens(tokens.totals.all))").help(tokens.source)
                LocalizedText("· \(tokens.totals.requests) 次请求")
                Spacer()
                if tokens.scanning {
                    LocalizedText("统计中…")
                } else if let stamp = tokens.lastScan {
                    LocalizedText(stamp.formatted(date: .omitted, time: .shortened))
                }
            }
            .font(.caption2).foregroundStyle(.tertiary)
        }
    }
}

struct WaveChart: View {
    let points: [TokenPoint]

    var body: some View {
        GeometryReader { geo in
            let maxValue = max(points.map(\.total).max() ?? 1, 1)
            let width = geo.size.width
            let height = geo.size.height
            let step = points.count > 1 ? width / CGFloat(points.count - 1) : width

            ZStack(alignment: .bottomLeading) {
                Path { path in
                    path.move(to: CGPoint(x: 0, y: height))
                    for (index, point) in points.enumerated() {
                        let x = CGFloat(index) * step
                        let ratio = CGFloat(point.total) / CGFloat(maxValue)
                        let y = height - ratio * (height - 4) - 1
                        if index == 0 {
                            path.addLine(to: CGPoint(x: x, y: y))
                        } else {
                            path.addLine(to: CGPoint(x: x, y: y))
                        }
                    }
                    path.addLine(to: CGPoint(x: CGFloat(points.count - 1) * step, y: height))
                    path.closeSubpath()
                }
                .fill(LinearGradient(colors: [Color.accentColor.opacity(0.35),
                                              Color.accentColor.opacity(0.04)],
                                     startPoint: .top, endPoint: .bottom))

                Path { path in
                    for (index, point) in points.enumerated() {
                        let x = CGFloat(index) * step
                        let ratio = CGFloat(point.total) / CGFloat(maxValue)
                        let y = height - ratio * (height - 4) - 1
                        if index == 0 { path.move(to: CGPoint(x: x, y: y)) }
                        else { path.addLine(to: CGPoint(x: x, y: y)) }
                    }
                }
                .stroke(Color.accentColor, lineWidth: 1.5)
            }
        }
    }
}

struct HeatmapChart: View {
    let points: [TokenPoint]

    var body: some View {
        let maxValue = max(points.map(\.total).max() ?? 1, 1)
        let columns = max(1, (points.count + 6) / 7)
        GeometryReader { geo in
            let spacing: CGFloat = 3
            let cell = min((geo.size.width - spacing * CGFloat(columns - 1)) / CGFloat(columns),
                           (geo.size.height - spacing * 6) / 7)
            HStack(alignment: .top, spacing: spacing) {
                ForEach(0..<columns, id: \.self) { column in
                    VStack(spacing: spacing) {
                        ForEach(0..<7, id: \.self) { row in
                            let index = column * 7 + row
                            RoundedRectangle(cornerRadius: 2)
                                .fill(color(at: index, maxValue: maxValue))
                                .frame(width: cell, height: cell)
                        }
                    }
                }
            }
        }
    }

    private func color(at index: Int, maxValue: Int) -> Color {
        guard index < points.count else { return Color.secondary.opacity(0.06) }
        let value = points[index].total
        if value == 0 { return Color.secondary.opacity(0.10) }
        let ratio = Double(value) / Double(maxValue)
        let opacity = 0.25 + 0.75 * min(1, max(0.15, ratio))
        return Color.accentColor.opacity(opacity)
    }
}

#endif

// MARK: - 面板内设置

struct SettingsView: View {
    @ObservedObject var settings = AppSettings.shared
    @ObservedObject var codexAccounts = CodexAccounts.shared
    @ObservedObject var updater = AppUpdater.shared
    @Bindable var prices = ChannelStore.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                group("GPT 账号") {
                    ForEach(codexAccounts.stores) { codex in
                        CodexAccountSettingsRow(store: codex, accounts: codexAccounts)
                    }
                    HStack {
                        Button(L("添加 GPT 账号")) { codexAccounts.addAccount() }
                            .disabled(codexAccounts.signingIn || codexAccounts.verifying || codexAccounts.switchingID != nil)
                        if codexAccounts.signingIn {
                            ProgressView().controlSize(.small)
                            Button(L("取消")) { codexAccounts.cancelLogin() }
                        }
                    }
                    if codexAccounts.stores.count > 1 {
                        LocalizedText("共用 Codex 文件登录的客户端跟随默认账号。独立登录和 API Key 不变。")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    if let note = codexAccounts.loginNote {
                        LocalizedText(note).font(.caption2).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Divider()
                Picker(L("语言"), selection: $settings.language) {
                    ForEach(AppLanguage.allCases) { language in
                        LocalizedText(language.title).tag(language)
                    }
                }
                Toggle(L("显示 PriceAI 订阅比价"), isOn: $prices.enabled)
                group("刷新") {
                    Toggle(L("暂停后台刷新"), isOn: $settings.paused)
                    Toggle(L("电池供电时降频"), isOn: $settings.adaptiveRefresh)
                        .disabled(settings.paused)
                }
                group("软件更新") {
                    Toggle(L("自动检查新版本"), isOn: Binding(get: { updater.automaticallyChecks }, set: updater.setAutomaticChecks))
                        .disabled(!updater.enabled)
                    Toggle(L("自动下载并安装更新"), isOn: Binding(get: { updater.automaticallyInstalls }, set: updater.setAutomaticInstallation))
                        .disabled(!updater.enabled)
                    HStack(spacing: 10) {
                        Button(L("检查更新")) { updater.check() }.disabled(!updater.canCheck).fixedSize()
                        LocalizedText(updater.note).font(.caption2).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                DisclosureGroup(L("诊断")) {
                    HStack {
                        Button(L(codexAccounts.verifying ? "正在诊断…" : "运行诊断")) {
                            Task { await codexAccounts.verifyAllNow() }
                        }.disabled(codexAccounts.busy)
                        if codexAccounts.verifying { ProgressView().controlSize(.small) }
                        Spacer()
                    }
                    ForEach(codexAccounts.verifyResults) { result in
                        VStack(alignment: .leading, spacing: 3) {
                            Label(result.name, systemImage: result.usageOK ? "checkmark.circle" : "exclamationmark.circle")
                                .foregroundStyle(result.usageOK ? Color.green : Color.orange)
                            LocalizedText(result.note).font(.caption2).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    HStack {
                        Button(L("导出诊断")) {
                            do {
                                let url = try codexAccounts.exportDiagnostics()
                                NSWorkspace.shared.activateFileViewerSelecting([url])
                            } catch { NSApp.presentError(error) }
                        }
                        .buttonStyle(.bordered).controlSize(.small)
                        Button(L("打开日志")) {
                            NSWorkspace.shared.open(logDirectory)
                        }
                        .buttonStyle(.bordered).controlSize(.small)
                    }
                }
                Button(L("退出 QuotaBar")) { NSApp.terminate(nil) }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func group<Content: View>(_ title: String,
                                      @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            LocalizedText(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            content()
        }
    }
}

struct CodexAccountSettingsRow: View {
    @ObservedObject private var settings = AppSettings.shared
    @ObservedObject var store: CodexQuotaStore
    @ObservedObject var accounts: CodexAccounts

    var body: some View {
        let _ = settings.language
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                LocalizedText(store.snapshot?.email ?? (store.id == "current" ? "GPT 当前登录" : "新 GPT 账号"))
                    .font(.caption).textSelection(.enabled)
                if store.id == "current" {
                    LocalizedText("跟随 Codex 登录").font(.caption2).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if store.id != "current" {
                Button(L("移除")) { accounts.remove(store) }.controlSize(.small).disabled(store.refreshing || accounts.verifying || accounts.switchingID != nil)
            }
        }
    }
}
#endif

