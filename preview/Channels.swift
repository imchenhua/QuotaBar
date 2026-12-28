import Foundation
import Observation
import UserNotifications
import AppKit

final class PriceNotifications: NSObject, UNUserNotificationCenterDelegate {
    static let shared = PriceNotifications()

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list]
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier,
              let raw = response.notification.request.content.userInfo["subscription"] as? String,
              let plan = Subscription(rawValue: raw) else { return }
        await MainActor.run { _ = NSWorkspace.shared.open(plan.url) }
    }
}

enum Subscription: String, CaseIterable, Codable {
    case plus = "chatgpt-plus-recharge"
    case pro100 = "chatgpt-pro-5x"
    case pro200 = "chatgpt-pro-20x"
    case pro500 = "chatgpt-pro-500"

    var name: String {
        switch self {
        case .plus: return L("Plus 正价代充")
        case .pro100: return L("Pro $100 档")
        case .pro200: return L("Pro $200 档")
        case .pro500: return L("Pro $500 档")
        }
    }
    var comparisonTitle: String { self == .plus ? L("Plus 代充比价") : L("\(name) 比价") }
    var url: URL { URL(string: "https://priceai.cc/products/\(rawValue)")! }
}

struct ChannelQuote: Codable {
    let count: Int
    let price: Double?
    let warranty: Double?
    var timestamp: Date?

    var label: String {
        if count == 0 { return L("缺货") }
        return price.map { String(format: "¥%.2f", $0) } ?? L("暂无报价")
    }
    var startingPrice: String { count > 0 && price != nil ? L("\(label) 起") : label }
    var caption: String {
        guard count > 0 else { return L("暂无有货渠道") }
        guard price != nil else { return L("暂无可核实的人民币报价") }
        let detail = warranty.map { " · " + L("质保") + String(format: " ¥%.2f", $0) } ?? ""
        return L("\(count) 条有货报价") + detail
    }
}

struct ChannelSnapshot: Codable {
    let generatedAt: Date
    let quotes: [Subscription: ChannelQuote]
    var id: String?
    var stale = false
    static let url = URL(string: "https://priceai.cc/channels")!

    static func fetch() async throws -> Self {
        try await PriceRadar.shared.fetch()
    }

#if PRICE_RENDER
    static func parse(_ data: Data) throws -> Self {
        let invalid = URLError(.cannotParseResponse)
        guard data.count <= 3_000_000, let html = String(data: data, encoding: .utf8) else { throw invalid }
        // 网页把同一份 JSON 拆进多个 Next.js 文本片段。只解码数据，不执行脚本。
        var payload = ""
        for chunk in html.components(separatedBy: "self.__next_f.push(").dropFirst() where chunk.hasPrefix("[1,") {
            guard let end = chunk.range(of: ")</script>"),
                  let pair = try JSONSerialization.jsonObject(with: Data(chunk[..<end.lowerBound].utf8)) as? [Any],
                  pair.count == 2, let part = pair[1] as? String else { throw invalid }
            payload += part
        }
        let clock = ISO8601DateFormatter()
        clock.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        guard let start = payload.range(of: #"{"scope":"third_party""#),
              let end = payload[start.upperBound...].range(of: #","restoreStateFromUrl":"#),
              let body = payload[start.lowerBound..<end.lowerBound].data(using: .utf8),
              let feed = try JSONSerialization.jsonObject(with: body) as? [String: Any],
              feed["configured"] as? Bool == true, feed["degraded"] as? Bool == false,
              let date = feed["generatedAt"] as? String,
              let stamp = clock.date(from: date) ?? ISO8601DateFormatter().date(from: date),
              let rows = feed["products"] as? [[String: Any]] else { throw invalid }
        var quotes: [Subscription: ChannelQuote] = [:]
        for row in rows {
            guard let id = row["id"] as? String, let plan = Subscription(rawValue: id),
                  row["slug"] as? String == id, row["platform"] as? String == "ChatGPT",
                  let count = row["inStockCount"] as? Int, count >= 0 else { continue }
            func price(_ offer: String, _ amount: String) -> Double? {
                guard count > 0, row["lowestPriceLabel"] as? String == "有货",
                      let info = row[offer] as? [String: Any], info["currency"] as? String == "CNY",
                      let value = row[amount] as? Double, value.isFinite, value > 0 else { return nil }
                return value
            }
            let lowest = price("lowestOffer", "lowestPrice")
            let warranty = (row["warrantyOfferCount"] as? Int ?? 0) > 0 && lowest != nil
                ? price("warrantyLowestOffer", "warrantyLowestPrice") : nil
            quotes[plan] = ChannelQuote(count: count, price: lowest, warranty: warranty)
        }
        guard !quotes.isEmpty else { throw invalid }
        return Self(generatedAt: stamp, quotes: quotes)
    }
#endif
}

struct PriceTrace: Codable {
    var timestamp: Date
    var last: Int
    var minimum: Int
    var delta = 0
    var record = false
    var notified: Date?

    var change: String? {
        guard delta != 0 else { return nil }
        return (delta < 0 ? "↓" : "↑") + String(format: "¥%.2f", Double(abs(delta)) / 100)
    }
}

@MainActor @Observable
final class ChannelStore {
    private(set) var snapshot: ChannelSnapshot?
    private(set) var loading = false
    private(set) var failed = false
    var selected: Subscription {
        didSet {
            if selected != oldValue { preferences?.set(selected.rawValue, forKey: "pinnedSubscription") }
        }
    }
    static let shared = ChannelStore(preferences: .standard)
    private(set) var traces: [Subscription: PriceTrace] = [:]
    var enabled: Bool {
        didSet { preferences?.set(enabled, forKey: "showPriceAI") }
    }
    private(set) var alerts = false
    private(set) var notificationError = false
    private(set) var requesting = false
    private let preferences: UserDefaults?
    private(set) var nextRefresh: Date?
    @ObservationIgnored private var lastRead: Date?
    private let clock: () -> Date
    @ObservationIgnored private var inFlight: Task<Void, Never>?
    private let load: () async throws -> ChannelSnapshot
    private let notify: (Subscription, String) async throws -> Void

    init(preferences: UserDefaults? = nil, clock: @escaping () -> Date = Date.init,
         notify: @escaping (Subscription, String) async throws -> Void = ChannelStore.send,
         load: @escaping () async throws -> ChannelSnapshot = ChannelSnapshot.fetch) {
        self.preferences = preferences
        self.clock = clock
        enabled = preferences?.object(forKey: "showPriceAI") as? Bool ?? true
        self.selected = preferences?.string(forKey: "pinnedSubscription").flatMap(Subscription.init(rawValue:)) ?? .plus
        self.load = load
        self.notify = notify
        snapshot = PriceRadar.restore(preferences)
        if let attempt = preferences?.object(forKey: "radarLastAttempt") as? Date, attempt <= clock() {
            lastRead = attempt
            failed = snapshot == nil || preferences?.object(forKey: "radarLastSuccess") as? Date != attempt
            let deadline = attempt.addingTimeInterval(failed ? 60 : 900)
            if deadline > clock() { nextRefresh = deadline }
        }
        alerts = preferences?.bool(forKey: "radarAlerts") ?? false
        if let data = preferences?.data(forKey: "radarHistory"),
           let history = try? JSONDecoder().decode([Subscription: PriceTrace].self, from: data) { traces = history }
    }

    func setAlerts(_ value: Bool) async {
        guard !requesting else { return }
        requesting = true
        defer { requesting = false }
        var allowed = false
        if value {
            allowed = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert])) == true
        }
        notificationError = value && !allowed
        alerts = allowed
        preferences?.set(allowed, forKey: "radarAlerts")
    }

    private nonisolated static func send(_ plan: Subscription, _ price: String) async throws {
        let content = UNMutableNotificationContent()
        content.title = "PriceAI · \(plan.name)"
        content.body = L("本机记录新低") + "  " + price
        content.userInfo = ["subscription": plan.rawValue]
        let request = UNNotificationRequest(identifier: "price-low-" + plan.rawValue, content: content, trigger: nil)
        try await UNUserNotificationCenter.current().add(request)
    }

    static let validFor: TimeInterval = 7200

    func displayDates(for plans: [Subscription], now: Date) -> [Date] {
        guard let snapshot else { return [now] }
        var dates: Set<Date> = [now]
        let calendar = Calendar.current
        for plan in plans {
            guard let quote = snapshot.quotes[plan] else { continue }
            let stamp = quote.timestamp ?? snapshot.generatedAt
            let expiry = stamp.addingTimeInterval(Self.validFor + 0.01)
            if !snapshot.stale, expiry > now { dates.insert(expiry) }
            if let day = calendar.dateInterval(of: .day, for: stamp), day.end > now {
                if day.start > now { dates.insert(day.start) }
                dates.insert(day.end)
            }
        }
        return dates.sorted()
    }

    func fresh(_ plan: Subscription, now: Date = Date()) -> Bool {
        guard let snapshot, !snapshot.stale, let quote = snapshot.quotes[plan] else { return false }
        return (-300...Self.validFor).contains(now.timeIntervalSince(quote.timestamp ?? snapshot.generatedAt))
    }

    private func record(_ next: ChannelSnapshot, now: Date) async {
        var pending: (Subscription, String)?
        var updates: [Subscription: PriceTrace] = [:]
        for (plan, quote) in next.quotes {
            guard fresh(plan, now: now), let amount = quote.price, (0.01...1_000_000).contains(amount) else { continue }
            let stamp = quote.timestamp ?? next.generatedAt
            let cents = Int((amount * 100).rounded())
            let previous = traces[plan]
            if let previous, stamp <= previous.timestamp { continue }
            var trace = previous ?? PriceTrace(timestamp: stamp, last: cents, minimum: cents)
            trace.timestamp = stamp
            trace.delta = cents - trace.last
            trace.record = cents < trace.minimum
            trace.minimum = min(trace.minimum, cents)
            trace.last = cents
            if alerts, plan == selected, trace.record,
               now.timeIntervalSince(trace.notified ?? .distantPast) >= 6 * 3600 {
                pending = (plan, quote.label)
                trace.notified = now
            }
            updates[plan] = trace
        }
        guard !updates.isEmpty else { return }
        traces.merge(updates) { _, newer in newer }
        preferences?.set(try? JSONEncoder().encode(traces), forKey: "radarHistory")
        if let (plan, label) = pending {
            do { try await notify(plan, label) }
            catch { notificationError = true }
        }
    }

    func backgroundDelay(paused: Bool, conserve: Bool) -> TimeInterval? {
        guard enabled, alerts, !paused else { return nil }
        let interval: TimeInterval = conserve ? 1800 : 900
        guard let lastRead, lastRead <= clock() else { return 0 }
        return max(0, lastRead.addingTimeInterval(interval).timeIntervalSince(clock()))
    }

    func refreshManually() async -> String {
        let now = clock()
        if inFlight == nil, let lastRead, (0..<60).contains(now.timeIntervalSince(lastRead)) {
            if !failed { return L("刚刚检查过") }
            let seconds = Int(ceil(60 - now.timeIntervalSince(lastRead)))
            return L("约\(seconds)秒后可重试")
        }
        let previous = snapshot
        await refresh(force: true)
        if failed { return L("刷新失败") }
        let changed = Subscription.allCases.contains { plan in
            let old = previous?.quotes[plan], new = snapshot?.quotes[plan]
            return old?.price != new?.price || old?.warranty != new?.warranty || old?.count != new?.count
        }
        return L(changed ? "已刷新" : "报价未变")
    }

    func refresh(force: Bool = false) async {
        guard enabled else { return }
        if let inFlight { return await inFlight.value }
        let delay = nextRefresh?.timeIntervalSince(clock()) ?? 0
        if !force, delay > 0, delay <= 900 { return }
        // 面板收起只结束定时器，不取消其他窗口也在等待的请求。
        let request = Task { await self.readSnapshot() }
        inFlight = request
        await request.value
    }

    private func readSnapshot() async {
        loading = true
        defer {
            loading = false
            inFlight = nil
            lastRead = enabled ? clock() : nil
            nextRefresh = lastRead?.addingTimeInterval(failed ? 60 : 900)
        }
        do {
            let next = try await load()
            guard enabled else { return }
            if let snapshot, next.generatedAt.timeIntervalSince(snapshot.generatedAt) < -0.000001 { throw URLError(.badServerResponse) }
            if next.id == nil || snapshot?.id != next.id || snapshot?.stale != next.stale { snapshot = next }
            failed = false
            await record(next, now: clock())
        } catch {
            if enabled { failed = true }
        }
    }

    func waitForRefresh() async {
        while let nextRefresh, !Task.isCancelled {
            let delay = nextRefresh.timeIntervalSince(clock())
            guard delay > 0, delay <= 900 else { break }
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
        }
        guard !Task.isCancelled else { return }
        await refresh()
    }

    func quoteTime(_ plan: Subscription, now: Date) -> String? {
        guard let quote = snapshot?.quotes[plan], let stamp = quote.timestamp ?? snapshot?.generatedAt else { return nil }
        let calendar = Calendar.current
        let date = calendar.isDate(stamp, inSameDayAs: now) ? "" : String(format: "%02d/%02d ", calendar.component(.month, from: stamp), calendar.component(.day, from: stamp))
        let time = String(format: "%02d:%02d", calendar.component(.hour, from: stamp), calendar.component(.minute, from: stamp))
        return date + time
    }

    var status: String { status(at: clock()) }

    func status(at now: Date) -> String {
        guard let time = quoteTime(selected, now: now) else {
            if failed { return L("读取失败") }
            if snapshot != nil { return L("暂无报价") }
            return L(loading ? "正在读取…" : "待刷新")
        }
        let prefix = failed ? L("上次报价") : (fresh(selected, now: now) ? L("更新于") : L("旧报价"))
        return prefix + " " + time
    }
}
