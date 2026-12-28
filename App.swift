// 入口。

import AppKit
import Combine
import Observation
import SwiftUI
import UserNotifications

@main
enum QuotaBarEntry {
    @MainActor static func main() {
        if CommandLine.arguments.contains("--update-check-once") {
            _ = NSApplication.shared
            NSApp.setActivationPolicy(.prohibited)
            let updater = AppUpdater.shared
            updater.start()
            updater.probe { report in
                if let data = try? JSONSerialization.data(withJSONObject: report, options: [.sortedKeys]) {
                    print(String(decoding: data, as: UTF8.self))
                }
                exit(report["feedVerified"] as? Bool == true ? 0 : 1)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 60) { exit(2) }
            NSApp.run()
            return
        }
        if CommandLine.arguments.contains("--diagnostics-once") || CommandLine.arguments.contains("--health-once") {
            Task { @MainActor in
                let store = CodexAccounts.shared
                await store.verifyAllNow()
                let report = store.verifyResults.map {
                    ["name": $0.name, "ok": $0.usageOK, "note": $0.note] as [String: Any]
                }
                if let data = try? JSONSerialization.data(withJSONObject: report, options: [.sortedKeys]) {
                    print(String(decoding: data, as: UTF8.self))
                }
                quotaFileQueue.sync {}
                exit(0)
            }
            dispatchMain()
        }
        if CommandLine.arguments.contains("--codex-quota-check") {
            Task { @MainActor in
                await CodexQuotaStore.shared.refresh(manual: true)
                let store = CodexQuotaStore.shared
                let report: [String: Any] = ["email": store.snapshot?.email ?? "", "plan": store.snapshot?.plan ?? "",
                    "error": store.error ?? "", "message": store.message ?? "",
                    "windows": store.snapshot?.windows.map { ["label": $0.label, "usedPercent": $0.usedPercent,
                        "resetCountdown": resetCountdown($0.resetsAt, now: Date())] as [String: Any] } ?? []]
                if let data = try? JSONSerialization.data(withJSONObject: report, options: [.sortedKeys]) {
                    print(String(decoding: data, as: UTF8.self))
                }
                quotaFileQueue.sync {}
                exit(store.error == nil && store.snapshot != nil ? 0 : 1)
            }
            dispatchMain()
        }
        QuotaBarApp.main()
    }
}

struct QuotaBarApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra {
            ContentView()
        } label: {
            Image(nsImage: QuotaBarLogo.menuBar)
                .accessibilityLabel("QuotaBar")
        }
        .menuBarExtraStyle(.window)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var panelWindow: NSWindow?
    private var priceTask: Task<Void, Never>?
    private var refreshPolicy: AnyCancellable?

    private func observePrices() {
        let prices = ChannelStore.shared
        withObservationTracking {
            _ = (prices.enabled, prices.alerts, prices.nextRefresh)
        } onChange: { [weak self] in
            Task { @MainActor in self?.observePrices() }
        }
        schedulePrices()
    }

    private func schedulePrices() {
        priceTask?.cancel()
        priceTask = nil
        let settings = AppSettings.shared
        let prices = ChannelStore.shared
        guard prices.enabled, prices.alerts, !settings.paused else { return }
        let conserve = settings.adaptiveRefresh && (Power.lowPowerMode() || Power.onBattery())
        guard let delay = prices.backgroundDelay(paused: settings.paused, conserve: conserve) else { return }
        priceTask = Task { @MainActor in
            if delay > 0 {
                do { try await Task.sleep(for: .seconds(delay), tolerance: .seconds(5)) }
                catch { return }
            }
            guard !Task.isCancelled, prices.alerts, !settings.paused else { return }
            await prices.refresh()
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = PriceNotifications.shared
        observePrices()
        refreshPolicy = AppSettings.shared.$paused.combineLatest(AppSettings.shared.$adaptiveRefresh)
            .dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in self?.schedulePrices() }
        quotaFileQueue.async { rotateLogIfNeeded() }
        log("launch pid=\(ProcessInfo.processInfo.processIdentifier) v\(appVersion)")
        Task { @MainActor in
            CodexAccounts.shared.start()
            AppUpdater.shared.start()
            if CommandLine.arguments.contains("--settings") {
                openPanelWindow(showSettings: true)
            } else if CommandLine.arguments.contains("--panel-window") {
                openPanelWindow()
            }
        }
    }

    @MainActor
    private func openPanelWindow(showSettings: Bool = false) {
        let hosting = NSHostingView(rootView: ContentView(initialSettings: showSettings))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 360, height: min(720, max(360, (NSScreen.main?.visibleFrame.height ?? 880) - 64))),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false  // owned by `panelWindow`; avoid a double release on close
        window.title = "QuotaBar 面板"
        window.contentView = hosting
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        panelWindow = window
    }

    func applicationWillTerminate(_ notification: Notification) {
        priceTask?.cancel()
        CodexAccounts.shared.cancelLogin()
        log("terminate")
        quotaFileQueue.sync {}
    }
}
