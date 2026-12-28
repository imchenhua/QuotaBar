import SwiftUI
import AppKit
import UserNotifications

@MainActor
final class PreviewState: ObservableObject {
#if CHANNELS_PREVIEW
    let prices: ChannelStore
    @Published var demoPrimary = "work@example.com"
    init(prices: ChannelStore) { self.prices = prices }
    convenience init() { self.init(prices: ChannelStore(preferences: .standard)) }
#else
    @Published var book = PriceBook()
#endif
    @Published var comparing = false
    let start = Date()
}

struct PricePanel: View {
    @ObservedObject var state: PreviewState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
#if !CHANNELS_PREVIEW
    private var book: PriceBook { state.book }
    private var accent: Color { Color(nsColor: .systemTeal) }
#endif
    private var motion: Animation? { reduceMotion ? nil : .smooth(duration: 0.18) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                if state.comparing {
                    Button { state.comparing = false } label: {
                        Image(systemName: "chevron.left").frame(width: 26, height: 26).contentShape(Rectangle())
                    }
                    .keyboardShortcut(.cancelAction).buttonStyle(.plain).accessibilityLabel(L("返回仪表"))
                }
#if CHANNELS_PREVIEW
                Text(L(state.comparing ? "ChatGPT 代充比价" : "GPT 额度")).font(.headline).lineLimit(1).layoutPriority(1)
                Spacer(minLength: 0)
                if state.comparing {
                    ChannelRefresh(store: state.prices)
                } else {
                    Text(L("示例额度")).font(.caption).foregroundStyle(.secondary)
#if !PRICE_RENDER
                    CLIMenu(accounts: CodexAccounts.shared)
#endif
                }
#else
                Text(state.comparing ? "API 比价" : "GPT 额度").font(.headline)
                Spacer()
                Text("模拟数据").font(.caption).foregroundStyle(.secondary)
#endif
            }
            .frame(height: 42).padding(.horizontal, 16)
            Divider()
            ZStack(alignment: .topLeading) {
                if state.comparing {
                    comparison.transition(.opacity)
                } else {
                    dashboard.transition(.opacity)
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 15)
        }
        .frame(width: 360, alignment: .topLeading)
        .fixedSize(horizontal: false, vertical: true)
        .animation(motion, value: state.comparing)
        .environment(\.locale, AppLanguage.current.locale)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func account(_ title: String, used: Double, hours: Double) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(verbatim: title).font(.subheadline.weight(.semibold))
                Spacer()
                Text("Pro Lite").font(.caption).foregroundStyle(.secondary)
#if CHANNELS_PREVIEW
                DefaultAccountAction(current: state.demoPrimary == title, switching: false) {
                    state.demoPrimary = title
                }.help(L("仅切换示例，不修改真实登录"))
#endif
            }
            QuotaUsageBar(label: "7天", usedPercent: used, resetsAt: state.start.addingTimeInterval(hours * 3600))
        }
    }

    private var dashboard: some View {
        VStack(alignment: .leading, spacing: 13) {
#if CHANNELS_PREVIEW
            let workFirst = state.demoPrimary == "work@example.com"
            account(state.demoPrimary, used: workFirst ? 63 : 28, hours: workFirst ? 54 : 107)
            Divider()
            account(workFirst ? "lab@example.com" : "work@example.com", used: workFirst ? 28 : 63, hours: workFirst ? 107 : 54)
#else
            account("work@example.com", used: 63, hours: 54)
            Divider()
            account("lab@example.com", used: 28, hours: 107)
#endif
            Divider()
#if CHANNELS_PREVIEW
            ChannelSummary(store: state.prices) { state.comparing = true }
#else
            Button { state.comparing = true } label: {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 5) {
                        Image(systemName: "tag").foregroundStyle(accent)
                        Text("API 比价").fontWeight(.medium)
                        Spacer()
                        Text("\(book.ranked.count) 家报价")
                        Image(systemName: "chevron.right").font(.caption2.weight(.medium))
                    }
                    .font(.caption).foregroundStyle(.secondary)
                    HStack(spacing: 6) {
                        Text(verbatim: book.model.rawValue).font(.subheadline.weight(.semibold))
                        Spacer()
                        if book.saving > 0 {
                            Text("降 \(yuan(book.saving))").foregroundStyle(accent).font(.caption)
                        }
                        Text("\(yuan(book.lowest)) 起").font(.system(size: 15, weight: .semibold).monospacedDigit())
                    }
                    Text("\(book.workload.mix) tokens").font(.caption).foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).help("按相同模型和用量比较各渠道")
#endif
        }
    }

    private var comparison: some View {
#if CHANNELS_PREVIEW
        ChannelList(store: state.prices)
#else
        VStack(alignment: .leading, spacing: 14) {
            Picker("模型", selection: $state.book.model) {
                ForEach(SampleModel.allCases, id: \.self) { Text(verbatim: $0.rawValue).tag($0) }
            }
            Picker("用量场景", selection: $state.book.workload) {
                ForEach(Workload.allCases, id: \.self) { Text(verbatim: $0.rawValue).tag($0) }
            }
            .labelsHidden().pickerStyle(.segmented)
            VStack(alignment: .leading, spacing: 6) {
                Text("\(book.workload.mix) tokens").font(.caption).foregroundStyle(.secondary)
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Text(verbatim: yuan(book.lowest)).font(.system(size: 26, weight: .semibold, design: .rounded))
                        .contentTransition(.numericText(value: Double(book.lowest)))
                    Text("最低总价").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    if book.discount {
                        Text(book.saving == 0 ? "最低价未变" : "比原先低 \(yuan(book.saving))")
                            .font(.caption).foregroundStyle(accent)
                    }
                }
            }
            Divider()
            VStack(spacing: 11) {
                HStack(spacing: 0) {
                    Text("渠道").frame(maxWidth: .infinity, alignment: .leading)
                    Text("输入 / 百万").frame(width: 82, alignment: .trailing)
                    Text("输出 / 百万").frame(width: 82, alignment: .trailing)
                    Text("总价").frame(width: 72, alignment: .trailing)
                }.font(.caption).foregroundStyle(.secondary)
                ForEach(book.ranked) { rate in
                    let best = rate.cost(book.workload) == book.lowest
                    HStack(spacing: 0) {
                        HStack(spacing: 5) {
                            Text(verbatim: rate.id)
                            if best { Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(accent) }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        Text(verbatim: yuan(rate.input)).frame(width: 82, alignment: .trailing)
                        Text(verbatim: yuan(rate.output)).frame(width: 82, alignment: .trailing)
                        Text(verbatim: yuan(rate.cost(book.workload))).fontWeight(.semibold)
                            .frame(width: 72, alignment: .trailing)
                    }
                    .font(.callout.monospacedDigit()).foregroundStyle(best ? Color.primary : Color.secondary)
                    .accessibilityElement(children: .combine)
                }
            }
            Divider()
            HStack {
                Text("人民币 · 不含缓存折扣").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button(book.discount ? "恢复原价" : "模拟渠道 C 降价") { state.book.discount.toggle() }
                    .controlSize(.small)
            }
        }
        .animation(motion, value: book.workload)
        .animation(motion, value: book.model)
        .animation(motion, value: book.discount)
#endif
    }
}

#if !PRICE_RENDER
@main struct PricePreviewApp: App {
    @StateObject private var state = PreviewState()
#if CHANNELS_PREVIEW
    @Environment(\.scenePhase) private var phase
    private let title = "QuotaBar · Price Radar 预览"
#else
    private let title = "QuotaBar · 本机预览"
#endif
    var body: some Scene {
        Window(title, id: "price-preview") {
            PricePanel(state: state)
#if CHANNELS_PREVIEW
                .onAppear { UNUserNotificationCenter.current().delegate = PriceNotifications.shared }
                .priceRefresh(state.prices, active: phase == .active || state.prices.alerts)
#endif
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)
    }
}
#endif
