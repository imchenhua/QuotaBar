import SwiftUI

// 命令行 SDK 没有同名的 State 宏插件，显式使用属性包装器。
private typealias ViewState<Value> = SwiftUI.State<Value>

private struct PriceButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var hovered = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .background {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.primary.opacity(configuration.isPressed ? 0.10 : hovered ? 0.052 : 0))
                    .padding(.horizontal, -3)
            }
            .onHover { hovered = $0 }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.11), value: hovered)
    }
}

extension View {
    func priceRefresh(_ store: ChannelStore, active: Bool) -> some View {
        modifier(PriceSchedule(store: store, active: active))
    }
}

private struct PriceSchedule: ViewModifier {
    let store: ChannelStore
    let active: Bool

    func body(content: Content) -> some View {
        let deadline = active && store.enabled ? (store.nextRefresh ?? .distantPast) : nil
        content.task(id: deadline) {
            guard deadline != nil else { return }
            await store.waitForRefresh()
        }
    }
}

struct ChannelRefresh: View {
    let store: ChannelStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var feedback: String?
    @ViewState private var reset: Task<Void, Never>?

    var body: some View {
        HStack(spacing: 6) {
            Text(verbatim: feedback ?? (store.loading ? L("正在读取…") : "PriceAI"))
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.85)
                .contentTransition(.opacity)
            Button {
                reset?.cancel()
                feedback = nil
                reset = Task {
                    let message = await store.refreshManually()
                    guard !Task.isCancelled else { return }
                    feedback = message
                    try? await Task.sleep(for: .seconds(1.6))
                    if !Task.isCancelled { feedback = nil }
                }
            } label: {
                Image(systemName: store.loading && reduceMotion ? "ellipsis" : "arrow.clockwise")
                    .symbolEffect(.rotate, options: .repeating, isActive: store.loading && !reduceMotion)
                    .frame(width: 26, height: 26)
            }
            .buttonStyle(PriceButtonStyle()).disabled(store.loading)
            .keyboardShortcut("r", modifiers: .command)
            .help(L("刷新 PriceAI 渠道报价") + "  ⌘R").accessibilityLabel(L("刷新报价"))
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: feedback)
        .onDisappear { reset?.cancel(); feedback = nil }
    }
}

private struct PriceChange: View {
    let store: ChannelStore
    let plan: Subscription
    let now: Date
    var body: some View {
        if !store.failed, let quote = store.snapshot?.quotes[plan] {
            if !store.fresh(plan, now: now) {
                Text(L("旧报价")).font(.caption).foregroundStyle(.secondary)
            } else if quote.price != nil, let trace = store.traces[plan], let change = trace.change {
                Text(verbatim: change)
                    .font(.caption.weight(.medium).monospacedDigit())
                    .foregroundStyle(trace.delta < 0 ? Color(nsColor: .systemTeal) : .secondary)
                    .help(L("与上次有效报价相比"))
            }
        }
    }
}

struct ChannelSummary: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let store: ChannelStore
    let open: () -> Void
    var body: some View {
        TimelineView(.explicit(store.displayDates(for: [store.selected], now: Date()))) { time in summary(now: time.date) }
    }

    private func summary(now: Date) -> some View {
        let quote = store.snapshot?.quotes[store.selected]
        return Button(action: open) {
            HStack(spacing: 9) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 5) {
                        Image(systemName: "tag.fill").font(.caption).foregroundStyle(Color(nsColor: .systemTeal))
                        Text(verbatim: store.selected.comparisonTitle).font(.subheadline.weight(.medium))
                    }
                    Text(verbatim: "PriceAI · " + store.status(at: now)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 3) {
                    Text(verbatim: quote?.startingPrice ?? "—")
                        .font(.system(size: 13, weight: .medium).monospacedDigit())
                        .contentTransition(.numericText())
                        .animation(reduceMotion ? nil : .smooth(duration: 0.18), value: quote?.price)
                    HStack(spacing: 4) {
                        if store.failed {
                            Text(L("刷新失败"))
                        } else if store.fresh(store.selected, now: now), quote?.price != nil, let trace = store.traces[store.selected], trace.change != nil {
                            if trace.record { Text(L("本机新低")) }
                            PriceChange(store: store, plan: store.selected, now: now)
                        } else if let quote, quote.price != nil, store.fresh(store.selected, now: now) {
                            Text(L("\(quote.count) 条有货报价"))
                        } else {
                            Text(L("查看渠道"))
                        }
                    }.font(.caption).foregroundStyle(.secondary)
                }
                Image(systemName: "chevron.right").foregroundStyle(.secondary).font(.caption2.weight(.semibold))
            }
            .lineLimit(1).minimumScaleFactor(0.85).frame(minHeight: 44)
        }
        .buttonStyle(PriceButtonStyle()).help(L("比较 Plus 和 Pro 的第三方代充报价"))
        .contextMenu {
            Link(L("在 PriceAI 查看报价"), destination: store.selected.url)
            Divider()
            ForEach(Subscription.allCases, id: \.self) { plan in
                Button { store.selected = plan } label: {
                    if plan == store.selected { Label(plan.name, systemImage: "checkmark") }
                    else { Text(verbatim: plan.name) }
                }
            }
        }
    }
}

struct ChannelList: View {
    let store: ChannelStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        TimelineView(.explicit(store.displayDates(for: Subscription.allCases, now: Date()))) { time in list(now: time.date) }
    }

    private func list(now: Date) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(Subscription.allCases.enumerated()), id: \.element) { index, plan in
                let quote = store.snapshot?.quotes[plan]
                let pinned = store.selected == plan
                HStack(spacing: 6) {
                    Button { if !pinned { store.selected = plan } } label: {
                        HStack(spacing: 7) {
                            Image(systemName: pinned ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(pinned ? Color(nsColor: .systemTeal) : .secondary)
                                .contentTransition(.opacity).frame(width: 22).accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    Text(verbatim: plan.name).font(.subheadline.weight(.semibold))
                                    Spacer(minLength: 0)
                                    PriceChange(store: store, plan: plan, now: now)
                                    Text(verbatim: quote?.label ?? "—").font(.body.weight(.semibold).monospacedDigit())
                                        .layoutPriority(1)
                                        .contentTransition(.numericText())
                                        .animation(reduceMotion ? nil : .smooth(duration: 0.18), value: quote?.price)
                                }.lineLimit(1).minimumScaleFactor(0.85)
                                HStack(spacing: 5) {
                                    Text(verbatim: quote?.caption ?? L(store.loading ? "正在读取…" : "暂无报价"))
                                    Spacer(minLength: 0)
                                    if let stamp = store.quoteTime(plan, now: now) {
                                        Text(verbatim: stamp).monospacedDigit().fixedSize()
                                            .accessibilityLabel(L("更新于") + " " + stamp)
                                    }
                                }.font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.85)
                            }
                        }.frame(minHeight: 38).padding(.trailing, 5)
                    }
                    .buttonStyle(PriceButtonStyle())
                    .background(Color(nsColor: .systemTeal).opacity(pinned ? 0.09 : 0), in: RoundedRectangle(cornerRadius: 7))
                    .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: .command)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: pinned)
                    .help(L("在额度页显示这一档") + "  ⌘\(index + 1)")
                    .accessibilityAddTraits(pinned ? .isSelected : [])
                    .accessibilityHint(L("在额度页显示这一档"))
                    Link(destination: plan.url) {
                        Image(systemName: "arrow.up.right.square").font(.body)
                            .foregroundStyle(.secondary).frame(width: 30, height: 38)
                    }.buttonStyle(PriceButtonStyle()).help(L("在 PriceAI 查看各渠道和售后条款"))
                        .accessibilityLabel(L("在 PriceAI 查看报价") + " " + plan.name)
                }
                Divider()
            }
            Toggle(isOn: Binding(get: { store.alerts }, set: { enabled in
                Task { await store.setAlerts(enabled) }
            })) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(L("置顶套餐新低提醒")).font(.subheadline)
                    if store.notificationError {
                        Text(L("请在系统设置中允许通知")).foregroundStyle(.orange).font(.caption)
                    } else if let trace = store.traces[store.selected] {
                        Text(verbatim: store.selected.name + " · " + L("本机最低") + String(format: " ¥%.2f", Double(trace.minimum) / 100))
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    } else {
                        Text(L("从本机首次有效报价开始记录")).font(.caption).foregroundStyle(.secondary)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).lineLimit(1).minimumScaleFactor(0.85)
            }.toggleStyle(.switch).controlSize(.small).disabled(store.requesting).tint(Color(nsColor: .systemTeal))
            HStack {
                Text(L(store.failed ? (store.snapshot == nil ? "暂时无法读取报价" : "当前为上次报价") : "第三方有货最低价 · 非官方售价"))
                    .foregroundStyle(store.failed ? Color.orange : .secondary).lineLimit(1).minimumScaleFactor(0.85)
                Spacer()
                Link(L("PriceAI 全部渠道 ↗"), destination: ChannelSnapshot.url)
            }.font(.caption)
        }
    }
}
