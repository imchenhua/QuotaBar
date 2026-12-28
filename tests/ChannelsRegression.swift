import SwiftUI
import AppKit

@main struct ChannelsRegression {
    static func page() throws -> Data {
        func row(_ id: String, count: Int = 4, currency: String = "CNY", amount: Double = 123.25) -> [String: Any] {
            ["id": id, "slug": id, "platform": "ChatGPT", "inStockCount": count,
             "lowestPriceLabel": "有货", "lowestOffer": ["currency": currency], "lowestPrice": amount,
             "warrantyOfferCount": 2, "warrantyLowestOffer": ["currency": "CNY"], "warrantyLowestPrice": 128.5]
        }
        let products = [row("chatgpt-plus", amount: 1), row("chatgpt-pro-5x-account", amount: 2),
                        row(Subscription.plus.rawValue), row(Subscription.pro100.rawValue, count: 0),
                        row(Subscription.pro200.rawValue, currency: "USD"), row(Subscription.pro500.rawValue, amount: -1)]
        let rows = String(decoding: try JSONSerialization.data(withJSONObject: products), as: UTF8.self)
        let payload = #"{"data":{"scope":"third_party","configured":true,"degraded":false,"generatedAt":"2026-12-27T18:35:27.933+00:00","products":\#(rows)},"restoreStateFromUrl":true}"#
        let parts = [payload.prefix(141), payload.dropFirst(141)]
        let html = try parts.map { part in
            let json = try JSONSerialization.data(withJSONObject: [1, String(part)])
            return "<script>self.__next_f.push(\(String(decoding: json, as: UTF8.self)))</script>"
        }.joined()
        return Data(html.utf8)
    }

    @MainActor static func radarRegression() async throws {
        let base = Date().addingTimeInterval(-300)
        let suite = "quota-radar-tests-" + UUID().uuidString
        let prefs = UserDefaults(suiteName: suite)!
        defer { prefs.removePersistentDomain(forName: suite) }
        var requests = [URL]()
        let id = "20261227190004-d44f33f184f8"
        let address = "https://data.priceai.cc/v1/snapshots/\(id).json"
        let time = base.addingTimeInterval(-600).ISO8601Format(.init(includingFractionalSeconds: true))
        let productTime = base.ISO8601Format(.init(includingFractionalSeconds: true))
        func response(_ url: URL, address: String) throws -> Data {
            var feed: [String: Any] = ["schema_version": "price-radar.v1", "generated_at": time, "snapshot_id": id, "stale": false]
            func row(_ key: String, count: Int = 10, currency: String = "CNY", price: Double = 110.00, status: String = "in_stock") -> [String: Any] {
                ["id": key, "slug": key, "platform": "ChatGPT", "in_stock_count": count,
                 "lowest_price": price, "snapshot_generated_at": productTime, "presets": [],
                 "lowest_offer": ["currency": currency, "status": status, "price": price]]
            }
            if url == PriceRadar.index { feed["snapshot_url"] = address }
            else {
                feed["products"] = [row(Subscription.plus.rawValue, status: "low_stock"), row(Subscription.pro100.rawValue, count: 0),
                                    row(Subscription.pro200.rawValue, currency: "USD"), row(Subscription.pro500.rawValue, price: -3),
                                    row("chatgpt-plus", price: 1)]
            }
            return try JSONSerialization.data(withJSONObject: feed)
        }
        let radar = PriceRadar(preferences: prefs) { url in
            requests.append(url)
            return try response(url, address: address)
        }
        let first = try await radar.fetch(now: base)
        precondition(first.quotes[.plus]!.timestamp!.timeIntervalSince(first.generatedAt) > 599)
        precondition(first.quotes.count == 4 && first.quotes[.plus]?.price == 110 && first.quotes[.plus]?.warranty == nil)
        precondition(first.quotes[.pro100]?.price == nil && first.quotes[.pro200]?.price == nil && first.quotes[.pro500]?.price == nil)
        _ = try await radar.fetch(now: base.addingTimeInterval(59))
        _ = try await radar.fetch(now: base.addingTimeInterval(60))
        precondition(requests.map(\.absoluteString) == [PriceRadar.index.absoluteString, address, PriceRadar.index.absoluteString])
        let restored = ChannelStore(preferences: prefs)
        precondition(restored.snapshot?.id == id && !restored.alerts)
        let warm = ChannelStore(preferences: prefs, clock: { base.addingTimeInterval(61) })
        precondition(!warm.failed && warm.nextRefresh == base.addingTimeInterval(960))
        var unnecessary = 0
        let warmLater = ChannelStore(preferences: prefs, clock: { base.addingTimeInterval(959) }, load: {
            unnecessary += 1
            return first
        })
        await warmLater.refresh()
        precondition(unnecessary == 0 && warmLater.nextRefresh == base.addingTimeInterval(960))
        precondition(warmLater.backgroundDelay(paused: false, conserve: false) == nil)
        prefs.set(true, forKey: "radarAlerts")
        let watching = ChannelStore(preferences: prefs, clock: { base.addingTimeInterval(959) })
        precondition(watching.backgroundDelay(paused: false, conserve: false) == 1)
        precondition(watching.backgroundDelay(paused: false, conserve: true) == 901)
        precondition(watching.backgroundDelay(paused: true, conserve: false) == nil)
        watching.enabled = false
        precondition(watching.backgroundDelay(paused: false, conserve: true) == nil)
        watching.enabled = true
        await watching.setAlerts(false)
        print("通过：缓存第 899 秒重开无请求，关闭提醒、关闭比价及暂停时不排后台任务")
        let offline = PriceRadar(preferences: prefs) { _ in throw URLError(.notConnectedToInternet) }
        _ = try? await offline.fetch(now: base.addingTimeInterval(120))
        let reopened = ChannelStore(preferences: prefs, clock: { base.addingTimeInterval(121) })
        precondition(reopened.failed && reopened.snapshot?.id == id && reopened.nextRefresh == base.addingTimeInterval(180))
        var agedRequests = 0
        let aged = PriceRadar(preferences: prefs) { url in
            agedRequests += 1
            precondition(url == PriceRadar.index)
            var body = try JSONSerialization.jsonObject(with: response(url, address: address)) as! [String: Any]
            body["stale"] = true
            return try JSONSerialization.data(withJSONObject: body)
        }
        let agedStore = ChannelStore(preferences: prefs, clock: { base.addingTimeInterval(200) }, load: {
            try await aged.fetch(now: base.addingTimeInterval(200))
        })
        await agedStore.refresh()
        precondition(agedRequests == 1 && !agedStore.failed && agedStore.snapshot?.stale == true)
        precondition(!agedStore.fresh(.plus, now: base.addingTimeInterval(200)) && PriceRadar.restore(prefs)?.stale == true)
        let unsafe = PriceRadar { url in
            precondition(url == PriceRadar.index)
            return try response(url, address: Subscription.plus.url.absoluteString)
        }
        let rejected = try? await unsafe.fetch()
        precondition(rejected == nil)
        let stockChecks = PriceRadar { url in
            let original = try response(url, address: address)
            let modified = String(decoding: original, as: UTF8.self).replacingOccurrences(of: "low_stock", with: "out_of_stock")
            return Data(modified.utf8)
        }
        let unavailable = try await stockChecks.fetch()
        precondition(unavailable.quotes[.plus]?.price == nil)
        print("通过：Price Radar 数据隔离、低库存与缺货、下载白名单、60 秒节流、相同快照复用、跨启动缓存")

        prefs.set(true, forKey: "radarAlerts")
        var events: [Subscription] = []
        func sample(_ offset: Double, _ price: Double, stale: Bool = false) -> ChannelSnapshot {
            let stamp = base.addingTimeInterval(offset)
            let quote = ChannelQuote(count: 1, price: price, warranty: nil, timestamp: stamp)
            return ChannelSnapshot(generatedAt: stamp, quotes: [.plus: quote, .pro100: quote], stale: stale)
        }
        var next = sample(1, 110)
        let store = ChannelStore(preferences: prefs, notify: { plan, _ in events.append(plan) }, load: { next })
        await store.refresh(force: true)
        precondition(events.isEmpty && store.traces[.plus]?.change == nil)
        next = sample(2, 109.50)
        await store.refresh(force: true)
        precondition(events == [.plus] && store.traces[.plus]?.change == "↓¥0.50")
        await store.refresh(force: true)
        next = sample(3, 109)
        await store.refresh(force: true)
        precondition(events == [.plus] && store.traces[.plus]?.minimum == 10900)
        next = sample(4, 1, stale: true)
        await store.refresh(force: true)
        precondition(store.traces[.plus]?.minimum == 10900 && !store.fresh(.plus))
        next = sample(5, 112)
        await store.refresh(force: true)
        precondition(store.traces[.plus]?.change == "↑¥3.00" && !store.fresh(.plus, now: base.addingTimeInterval(7206)))
        store.selected = .pro100
        let again = ChannelStore(preferences: prefs, notify: { plan, _ in events.append(plan) }, load: { next })
        precondition(again.selected == .pro100 && again.traces[.plus]?.minimum == 10900)
        next = sample(6, 111)
        await again.refresh(force: true)
        precondition(events == [.plus])
        next = sample(7, 108)
        await again.refresh(force: true)
        precondition(events == [.plus, .pro100])
        await again.setAlerts(false)
        precondition(!again.alerts && !prefs.bool(forKey: "radarAlerts"))
        next = sample(1, 0.5)
        await again.refresh(force: true)
        precondition(again.failed && again.traces[.pro100]?.minimum == 10800)
        print("通过：首次静默、同档涨跌、新低触发与冷却、重复和过期静默、置顶记忆与回滚保护")
    }

    @MainActor static func refreshRegression() async {
        let start = Calendar.current.startOfDay(for: Date()).addingTimeInterval(300)
        precondition(QuotaUsageBar.remaining(63) == 37 && QuotaUsageBar.remaining(0) == 100)
        precondition(QuotaUsageBar.remaining(106) == 0 && QuotaUsageBar.remaining(nil) == nil)
        precondition(QuotaUsageBar.remainingText(QuotaUsageBar.remaining(99.9)) == "剩余 <1%")
        precondition(QuotaUsageBar.remainingText(nil) == "—")
        precondition(resetCountdown(start.addingTimeInterval(194400), now: start, chinese: true) == "2天6时")
        precondition(resetCountdown(start.addingTimeInterval(30), now: start, chinese: true) == "<1分")
        print("通过：剩余额度、未知值、临界值和中文倒计时")
        let ticks = Array(QuotaCountdownSchedule(reset: start.addingTimeInterval(137)).entries(from: start, mode: .normal).prefix(10))
        precondition(ticks.map { resetCountdown(start.addingTimeInterval(137), now: $0) } == ["3m", "2m", "<1m", "待刷新"])
        precondition(ticks.last == start.addingTimeInterval(137))
        for reset in [nil, start.addingTimeInterval(-10), start] {
            precondition(Array(QuotaCountdownSchedule(reset: reset).entries(from: start, mode: .normal).prefix(2)) == [start])
        }
        print("通过：倒计时仅在显示变化时重绘，到点待确认，缺失及过期不再计时")
        var now = start
        var calls = 0
        let plus = ChannelQuote(count: 10, price: 108, warranty: nil, timestamp: start.addingTimeInterval(-120))
        let pro = ChannelQuote(count: 20, price: 599, warranty: nil, timestamp: start.addingTimeInterval(-600))
        let store = ChannelStore(clock: { now }, load: {
            calls += 1
            if calls == 2 { throw URLError(.notConnectedToInternet) }
            return ChannelSnapshot(generatedAt: now, quotes: [.plus: plus, .pro100: pro], id: "test-\(calls)")
        })
        await store.refresh()
        precondition(calls == 1 && store.nextRefresh == start.addingTimeInterval(900))
        precondition(store.quoteTime(.plus, now: now) == "00:03")
        precondition(store.quoteTime(.pro100, now: now)?.hasSuffix(" 23:55") == true)
        let dates = store.displayDates(for: [.plus, .pro100, .pro500], now: now)
        precondition(dates.count == 4 && dates.first == now && dates[1] == start.addingTimeInterval(6600.01))
        precondition(dates[2] == start.addingTimeInterval(7080.01))
        precondition(store.displayDates(for: [.pro500], now: now) == [now])
        precondition(store.fresh(.plus, now: start.addingTimeInterval(7080)))
        precondition(store.status(at: start.addingTimeInterval(7081)).contains(L("旧报价")))
        store.selected = .pro200
        precondition(store.quoteTime(.pro200, now: now) == nil && store.status == L("暂无报价"))
        store.selected = .plus
        now = start.addingTimeInterval(59.9)
        let recent = await store.refreshManually()
        precondition(recent == L("刚刚检查过") && calls == 1 && !store.loading)
        now = start.addingTimeInterval(60)
        let failure = await store.refreshManually()
        let retry = start.addingTimeInterval(120)
        precondition(failure == L("刷新失败") && store.failed && store.nextRefresh == retry)
        now = retry.addingTimeInterval(-0.5)
        let blocked = await store.refreshManually()
        precondition(blocked == L("约1秒后可重试") && calls == 2 && store.nextRefresh == retry)
        now = retry
        await store.waitForRefresh()
        precondition(!store.failed && calls == 3 && store.nextRefresh == retry.addingTimeInterval(900))
        let timeout = ChannelStore(clock: { now }, load: {
            now = now.addingTimeInterval(18)
            throw URLError(.timedOut)
        })
        await timeout.refresh()
        precondition(timeout.failed && timeout.nextRefresh == retry.addingTimeInterval(78))
        let waiting = Task { await timeout.waitForRefresh() }
        waiting.cancel()
        await waiting.value
        precondition(now == retry.addingTimeInterval(18))
        now = now.addingTimeInterval(60)
        let unchanged = await store.refreshManually()
        precondition(unchanged == L("报价未变") && calls == 4 && store.snapshot?.id == "test-4")
        print("通过：新快照仅时间变化时不误报价格变化")
        print("通过：各档独立更新时间、跨日、缺失和过期状态，超时后重新计时，取消等待不触发请求，连续点击不延后重试")
    }

    static func sessionRegression() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("QuotaBar test ' \(UUID().uuidString)")
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        try Data().write(to: root.appendingPathComponent("openai.json"))
        try Data().write(to: root.appendingPathComponent("-invalid.json"))
        try fm.createSymbolicLink(at: root.appendingPathComponent("skip.json"), withDestinationURL: root.appendingPathComponent("openai.json"))
        precondition(CLISession.providers(in: root) == ["openai"])
        let tool = root.appendingPathComponent("test cli")
        let fixture = "#!/bin/zsh -f\nif (( $# )); then print -r -- \"$1:$2\"; else print -r -- \"$CODEX_HOME:$OPENAI_API_KEY:$CODEX_API_KEY:$CODEX_ACCESS_TOKEN\"; fi\n"
        try Data(fixture.utf8).write(to: tool)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: tool.path)
        let host = root.appendingPathComponent("test rebon")
        let hostFixture = "#!/bin/zsh -f\n[[ $1 = terminals && $2 = /usr/bin/env && $3 = -- ]] || exit 2\nshift 3\nexec /usr/bin/env \"$@\"\n"
        try Data(hostFixture.utf8).write(to: host)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: host.path)
        func exercise(_ target: CLISession) throws -> String {
            let process = Process(), output = Pipe()
            process.executableURL = URL(fileURLWithPath: "/bin/zsh")
            process.arguments = ["-f", "-c", try target.command(executable: tool, rebon: host)]
            process.environment = ["OPENAI_API_KEY": "a", "CODEX_API_KEY": "b", "CODEX_ACCESS_TOKEN": "c"]
            process.standardOutput = output
            try process.run()
            process.waitUntilExit()
            precondition(process.terminationStatus == 0)
            return String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .newlines)
        }
        let id = UUID().uuidString
        let account = root.appendingPathComponent(id)
        let codex = try exercise(.codex(id: id, home: account))
        let rebon = try exercise(.rebon(provider: "openai"))
        let hosted = CLISession.codex(id: id, home: account, inRebon: true)
        let hostedOutput = try exercise(hosted)
        precondition(hostedOutput == codex && hosted.key != CLISession.codex(id: id, home: account).key)
        precondition((try? hosted.command(executable: tool)) == nil && !CLISession.supportsTerminals(host))
        precondition(codex == account.path + ":::" && rebon == "--provider:openai")
        for invalid in ["--help", "a/b", "a;b", "a\nb", "", "$(test)"] {
            precondition((try? CLISession.rebon(provider: invalid).command(executable: tool)) == nil)
        }
        precondition((try? CLISession.codex(id: id, home: root).command(executable: tool)) == nil)
        print("通过：隔离子进程验证 Codex 账号目录、环境清理、Rebon provider、特殊路径和无效输入")
    }

    @MainActor static func main() async throws {
        if CommandLine.arguments.contains("--live") {
            do {
                let result = try await ChannelSnapshot.fetch()
                print("PriceAI 快照：", result.generatedAt)
                for plan in Subscription.allCases {
                    guard let quote = result.quotes[plan] else { throw URLError(.cannotParseResponse) }
                    print(plan.name, quote.label, quote.caption, plan.url)
                }
            } catch {
                print("实网验证失败：", error)
                exit(1)
            }
            return
        }
        try sessionRegression()
        await refreshRegression()
        try await radarRegression()
        let result = try ChannelSnapshot.parse(page())
        precondition(result.quotes.count == 4 && result.quotes[.plus]?.label == "¥123.25")
        precondition(result.quotes[.plus]?.warranty == 128.5 && result.quotes[.pro100]?.label == "缺货")
        precondition(result.quotes[.pro200]?.price == nil && result.quotes[.pro500]?.price == nil)
        precondition(result.quotes[.pro100]?.warranty == nil && result.quotes[.pro200]?.warranty == nil)
        precondition((try? ChannelSnapshot.parse(Data("<html></html>".utf8))) == nil)
        precondition(Subscription.plus.url.absoluteString == "https://priceai.cc/products/chatgpt-plus-recharge")
        print("通过：跨片段解析、商品隔离、缺货、币种、无效价格与异常响应")
        var calls = 0
        let store = ChannelStore(load: {
            calls += 1
            if calls == 2 || calls == 4 { throw URLError(.notConnectedToInternet) }
            return result
        })
        await store.refresh()
        await store.refresh()
        precondition(calls == 1 && !store.failed && !store.loading)
        await store.refresh(force: true)
        precondition(store.failed && store.snapshot?.quotes[.plus]?.count == 4 && store.status.contains("上次报价"))
        await store.refresh(force: true)
        precondition(!store.failed && !store.loading && calls == 3)
        print("通过：刷新节流、断网保留上次报价、恢复更新")
        var loads = 0
        let slow = ChannelStore(load: {
            loads += 1
            try await Task.sleep(for: .milliseconds(50))
            return result
        })
        let opening = Task { await slow.refresh() }
        while !slow.loading { await Task.yield() }
        opening.cancel()
        let repeats = (0..<20).map { _ in Task { await slow.refresh(force: true) } }
        for repeatRequest in repeats { await repeatRequest.value }
        precondition(loads == 1 && slow.snapshot != nil && !slow.failed && !slow.loading)
        slow.enabled = false
        await slow.refresh(force: true)
        precondition(loads == 1)
        print("通过：收起后仍可复用在途请求，20 次并发刷新仅加载一次，关闭比价不联网")
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let state = PreviewState(prices: store)
        let host = NSHostingView(rootView: PricePanel(state: state))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        func render(_ name: String) async throws -> NSSize {
            try await Task.sleep(for: .milliseconds(350))
            let size = host.fittingSize
            precondition(size.width == 360 && size.height >= 200 && size.height < 480)
            window.setContentSize(size)
            host.layoutSubtreeIfNeeded()
            let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "build/channels-\(name).png"))
            print(name, size)
            return size
        }
        window.appearance = NSAppearance(named: .aqua)
        let home = try await render("home")
        state.demoPrimary = "lab@example.com"
        let switched = try await render("switched")
        precondition(switched == home && state.demoPrimary == "lab@example.com")
        state.comparing = true
        let detail = try await render("detail")
        await store.refresh(force: true)
        let offline = try await render("offline")
        precondition(store.failed && detail == offline)
        await store.refresh(force: true)
        for index in 0..<24 {
            store.selected = Subscription.allCases[index % Subscription.allCases.count]
            await Task.yield()
            precondition(host.fittingSize == detail)
        }
        print("通过：断网与连续 24 次置顶切换不改变面板尺寸")
        window.appearance = NSAppearance(named: .darkAqua)
        store.selected = .pro100
        let dark = try await render("dark")
        state.comparing = false
        let back = try await render("back")
        precondition(detail == dark && home == back && home.height < detail.height && store.selected == .pro100)
        print("通过：明暗模式、置顶、进入与返回")
    }
}
