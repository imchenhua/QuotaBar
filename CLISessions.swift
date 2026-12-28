import AppKit
import SwiftUI

enum CLISession: Equatable {
    case codex(id: String, home: URL, inRebon: Bool = false)
    case rebon(provider: String)

    var key: String {
        switch self {
        case .codex(let id, _, let inRebon): return (inRebon ? "rebon-codex:" : "codex:") + id
        case .rebon(let provider): return "rebon:" + provider
        }
    }

    static var rebonExecutable: URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return ["/Applications/Rebon.app/Contents/MacOS/rebon-cli", home.path + "/Applications/Rebon.app/Contents/MacOS/rebon-cli",
                home.path + "/.local/bin/rebon", "/opt/homebrew/bin/rebon", "/usr/local/bin/rebon"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }.map { URL(fileURLWithPath: $0) }
    }

    static var providerDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".rebon/providers", isDirectory: true)
    }

    static func validProvider(_ name: String) -> Bool {
        name.range(of: #"\A[A-Za-z0-9_][A-Za-z0-9_.-]{0,127}\z"#, options: .regularExpression) != nil
    }

    static func providers(in directory: URL) -> [String] {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey]
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles)) ?? []
        return files.compactMap { url -> String? in
            let name = url.deletingPathExtension().lastPathComponent
            guard url.pathExtension == "json", validProvider(name),
                  let values = try? url.resourceValues(forKeys: keys), values.isRegularFile == true,
                  values.isSymbolicLink == false else { return nil }
            return name
        }.sorted()
    }

    static func supportsTerminals(_ binary: URL) -> Bool {
        let probe = Process()
        probe.executableURL = binary
        probe.arguments = ["terminals", "--help"]
        probe.standardInput = FileHandle.nullDevice
        probe.standardOutput = FileHandle.nullDevice
        probe.standardError = FileHandle.nullDevice
        do { try probe.run() } catch { return false }
        let timeout = DispatchWorkItem { if probe.isRunning { probe.terminate() } }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 3, execute: timeout)
        probe.waitUntilExit()
        timeout.cancel()
        return probe.terminationStatus == 0
    }

    func command(executable: URL, rebon: URL? = nil) throws -> String {
        let args: [String]
        switch self {
        case .codex(let id, let home, let inRebon):
            guard id == "current" || (UUID(uuidString: id) != nil && home.lastPathComponent == id) else { throw CocoaError(.fileReadInvalidFileName) }
            let codex = ["-u", "OPENAI_API_KEY", "-u", "CODEX_API_KEY", "-u", "CODEX_ACCESS_TOKEN", "CODEX_HOME=" + home.path, executable.path]
            if inRebon {
                guard let rebon else { throw CocoaError(.fileReadNoSuchFile) }
                args = [rebon.path, "terminals", "/usr/bin/env", "--"] + codex
            } else {
                args = codex
            }
        case .rebon(let provider):
            guard Self.validProvider(provider) else { throw CocoaError(.fileReadInvalidFileName) }
            args = [executable.path, "--provider", provider]
        }
        return "exec /usr/bin/env " + args.map { "'" + $0.replacingOccurrences(of: "'", with: "'\\''") + "'" }.joined(separator: " ")
    }

    func prepare() throws -> URL {
        let binary: URL?
        switch self {
        case .codex(let id, let home, _):
            if id != "current" {
                let expected = Paths.configDir.appendingPathComponent("codex-accounts").appendingPathComponent(id)
                let auth = home.appendingPathComponent("auth.json")
                guard home.standardizedFileURL.path == expected.standardizedFileURL.path,
                      (try home.resourceValues(forKeys: [.isSymbolicLinkKey])).isSymbolicLink == false,
                      (try auth.resourceValues(forKeys: [.isSymbolicLinkKey])).isSymbolicLink == false,
                      (try auth.resourceValues(forKeys: [.isRegularFileKey])).isRegularFile == true,
                      FileManager.default.isReadableFile(atPath: auth.path) else { throw CocoaError(.fileReadNoSuchFile) }
            }
            binary = CodexQuotaProbe.executable
        case .rebon(let provider):
            guard Self.providers(in: Self.providerDirectory).contains(provider) else { throw CocoaError(.fileReadNoSuchFile) }
            binary = Self.rebonExecutable
        }
        guard let binary else { throw CocoaError(.fileReadNoSuchFile) }
        let text = try "#!/bin/zsh -f\ncd -- \"$HOME\" || exit 1\n" + command(executable: binary, rebon: Self.rebonExecutable) + "\n"
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("QuotaBar-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let file = folder.appendingPathComponent("QuotaBar.command")
        do {
            try Data(text.utf8).write(to: file, options: .withoutOverwriting)
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
            return file
        } catch {
            try? fm.removeItem(at: folder)
            throw error
        }
    }
}

@MainActor final class CLISwitcher: ObservableObject {
    static let shared = CLISwitcher()
    @Published private(set) var providers: [String] = []
    @Published private(set) var canHostCodex = false
    private var checkedBinary: URL?
    @Published private(set) var opening = false
    @Published private(set) var last = UserDefaults.standard.string(forKey: "lastCLISession")
    @Published var failed = false
    private var lastDiscovery: ContinuousClock.Instant?

    func discover() async {
        if let lastDiscovery, lastDiscovery.duration(to: .now) < .seconds(30) { return }
        lastDiscovery = .now
        let previous = checkedBinary
        let result = await Task.detached(priority: .utility) { () -> (URL?, [String], Bool?) in
            guard let binary = CLISession.rebonExecutable else { return (nil, [], false) }
            return (binary, CLISession.providers(in: CLISession.providerDirectory),
                    previous == binary ? nil : CLISession.supportsTerminals(binary))
        }.value
        checkedBinary = result.0
        if providers != result.1 { providers = result.1 }
        if let supported = result.2, supported != canHostCodex { canHostCodex = supported }
    }

    func followDefaultAccount() {
        guard let key = last, key.hasPrefix("codex:") || key.hasPrefix("rebon-codex:") else { return }
        last = key.hasPrefix("rebon-codex:") ? "rebon-codex:current" : "codex:current"
        UserDefaults.standard.set(last, forKey: "lastCLISession")
    }

    func open(_ session: CLISession) {
        guard !opening else { return }
        opening = true
        Task {
            defer { opening = false }
            do {
                let file = try await Task.detached(priority: .userInitiated) { try session.prepare() }.value
                defer {
                    DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 60) {
                        try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
                    }
                }
                let terminal = URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")
                _ = try await NSWorkspace.shared.open([file], withApplicationAt: terminal, configuration: .init())
                last = session.key
                UserDefaults.standard.set(session.key, forKey: "lastCLISession")
            } catch { failed = true }
        }
    }
}

struct CLIMenu: View {
    @ObservedObject private var launcher = CLISwitcher.shared
    @ObservedObject var accounts: CodexAccounts

    private func destination(_ store: CodexQuotaStore, inRebon: Bool = false) -> CLISession {
        .codex(id: store.id, home: store.home ?? CodexQuotaProbe.defaultHome, inRebon: inRebon)
    }

    private func item(_ title: String, session: CLISession) -> some View {
        Button { launcher.open(session) } label: {
            if session.key == launcher.last { Label(title, systemImage: "checkmark") }
            else { Text(verbatim: title) }
        }
    }

    private var lastSession: CLISession? {
        guard let last = launcher.last else { return nil }
        let inRebon = last.hasPrefix("rebon-codex:")
        if inRebon && !launcher.canHostCodex { return nil }
        let prefix = inRebon ? "rebon-codex:" : "codex:"
        if let account = accounts.stores.first(where: { prefix + $0.id == last && $0.snapshot != nil }) {
            return destination(account, inRebon: inRebon)
        }
        return launcher.providers.first { "rebon:" + $0 == last }.map { .rebon(provider: $0) }
    }

    private func accountChoices(inRebon: Bool) -> some View {
        ForEach(accounts.stores) { store in
            item(store.snapshot?.email ?? L(store.id == "current" ? "GPT 当前登录" : "新 GPT 账号"), session: destination(store, inRebon: inRebon))
                .disabled(store.snapshot == nil)
        }
    }

    @ViewBuilder private var choices: some View {
        Section(L("Codex · 新会话")) { accountChoices(inRebon: false) }
        if launcher.canHostCodex {
            Menu(L("在 Rebon 中使用 Codex")) { accountChoices(inRebon: true) }
        }
        if !launcher.providers.isEmpty {
            Section(L("Rebon · 新会话")) {
                ForEach(launcher.providers, id: \.self) { name in item(name, session: .rebon(provider: name)) }
            }
        }
    }

    var body: some View {
        Group {
            if let lastSession {
                Menu { choices } label: {
                    Image(systemName: "terminal").frame(width: 22, height: 24)
                } primaryAction: { launcher.open(lastSession) }
                .help(L("用上次选择新建会话，点箭头切换"))
            } else {
                Menu { choices } label: {
                    Image(systemName: "terminal").frame(width: 22, height: 24)
                }.help(L("选择账号或服务商，在终端打开新会话"))
            }
        }
        .menuStyle(.borderlessButton).menuIndicator(.visible).fixedSize()
        .disabled(launcher.opening || accounts.signingIn || accounts.switchingID != nil)
        .task { await launcher.discover() }
        .accessibilityLabel(L("切换 CLI"))
        .alert(L("无法打开 CLI，请检查安装和登录状态"), isPresented: $launcher.failed) { Button(L("确定")) {} }
    }
}
