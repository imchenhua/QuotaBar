import AppKit
import Combine
import Foundation

enum CodexLoginSwap {
    enum Failure: Error {
        case unsupported, storage, changed, unavailable, restored, uncertain

        var message: String {
            switch self {
            case .unsupported: return "需要两个同盘的 Codex 私有文件登录，未切换"
            case .storage: return "此登录未使用 Codex 文件存储，无法切换"
            case .changed: return "登录已变化或账号相同，请刷新后再切换"
            case .unavailable: return "未能核实 Codex 登录，未切换"
            case .restored: return "切换后验证失败，已恢复原登录"
            case .uncertain: return "登录被其他程序改动，请刷新并核对两个账号"
            }
        }
    }

    private struct FileStamp: Equatable {
        let device: dev_t
        let inode: ino_t
        let size: off_t
        let seconds: Int
        let nanos: Int

        init(_ dir: Int32) throws {
            var info = stat()
            guard fstatat(dir, "auth.json", &info, AT_SYMLINK_NOFOLLOW) == 0,
                  info.st_mode & S_IFMT == S_IFREG, info.st_uid == geteuid(), info.st_nlink == 1,
                  info.st_mode & 0o077 == 0, info.st_size > 0 else { throw Failure.unsupported }
            device = info.st_dev
            inode = info.st_ino
            size = info.st_size
            seconds = info.st_mtimespec.tv_sec
            nanos = info.st_mtimespec.tv_nsec
        }
    }

    private static func directory(_ home: URL) throws -> Int32 {
        // Foundation 会把 /private/var 还原为 /var，后者是系统符号链接。
        let path = home.path.hasPrefix("/var/") ? "/private" + home.path : home.path
        let fd = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        guard fd >= 0 else { throw Failure.unsupported }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_uid == geteuid(), info.st_mode & 0o022 == 0 else {
            close(fd)
            throw Failure.unsupported
        }
        return fd
    }

    private static func checkFileStore(_ directory: Int32) throws {
        let fd = openat(directory, "config.toml", O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        if fd < 0 && errno == ENOENT { return }
        guard fd >= 0 else { throw Failure.unsupported }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size <= 1_048_576,
              let config = String(data: try file.readToEnd() ?? Data(), encoding: .utf8) else { throw Failure.unsupported }
        for line in config.split(whereSeparator: \.isNewline) {
            let setting = line.trimmingCharacters(in: .whitespaces)
            guard !setting.hasPrefix("#"), setting.contains("cli_auth_credentials_store") else { continue }
            guard setting.range(of: #"^["']?cli_auth_credentials_store["']?\s*=\s*(?:"file"|'file')\s*(?:#.*)?$"#, options: .regularExpression) != nil else { throw Failure.storage }
        }
    }

    static func exchange(current: URL, target: URL, expectedCurrent: String, expectedTarget: String,
                         identity: (URL) throws -> CodexAccount) throws {
        guard !expectedCurrent.isEmpty, !expectedTarget.isEmpty,
              expectedCurrent.caseInsensitiveCompare(expectedTarget) != .orderedSame else { throw Failure.changed }
        let a = try directory(current)
        defer { close(a) }
        let b = try directory(target)
        defer { close(b) }
        guard flock(a, LOCK_EX | LOCK_NB) == 0, flock(b, LOCK_EX | LOCK_NB) == 0 else { throw Failure.unavailable }
        try checkFileStore(a)
        try checkFileStore(b)
        let original = try FileStamp(a), selected = try FileStamp(b)
        guard original.device == selected.device, original.inode != selected.inode else { throw Failure.unsupported }
        func unchanged(_ first: FileStamp, _ second: FileStamp) -> Bool {
            (try? FileStamp(a)) == first && (try? FileStamp(b)) == second
        }
        let before = try identity(current), after = try identity(target)
        guard before.type == "chatgpt", after.type == "chatgpt",
              before.email == expectedCurrent, after.email == expectedTarget,
              unchanged(original, selected) else { throw Failure.changed }
        // 只交换两个目录项，不读取令牌、不复制文件，也不移动项目配置和会话。
        func exchangeFiles() -> Bool { renameatx_np(a, "auth.json", b, "auth.json", UInt32(RENAME_SWAP)) == 0 }
        guard exchangeFiles() else { throw Failure.unsupported }
        if (try? identity(current)) == after, (try? identity(target)) == before, unchanged(selected, original) { return }
        // 外部程序可能并发刷新登录；发现不再是刚交换的文件时不覆盖新状态。
        guard unchanged(selected, original), exchangeFiles(), unchanged(original, selected) else { throw Failure.uncertain }
        throw Failure.restored
    }
}

@MainActor
final class CodexAccounts: ObservableObject {
    static let shared = CodexAccounts()
    @Published private(set) var stores: [CodexQuotaStore]
    @Published private(set) var switchingID: String?
    @Published private(set) var switchFailure: String?
    @Published private(set) var signingIn = false
    @Published private(set) var loginNote: String?
    private var loginProcess: Process?
    private var pendingID: String?
    private var timeout: Task<Void, Never>?
    private var observations: [AnyCancellable] = []
    private let root: URL
    private let loginExecutable: URL?
    private let autoStartAdded: Bool
    private var indexURL: URL { root.appendingPathComponent("accounts.json") }
    private var ids: [String] = []
    var refreshing: Bool { stores.contains { $0.refreshing } }
    var busy: Bool { refreshing || verifying || signingIn || switchingID != nil }
    func canSwitch(to target: CodexQuotaStore) -> Bool {
        guard let current = stores.first, current.id == "current", current !== target,
              !signingIn, !verifying, switchingID == nil, !current.refreshing, !target.refreshing,
              let a = current.snapshot?.email, let b = target.snapshot?.email else { return false }
        return a.caseInsensitiveCompare(b) != .orderedSame
    }
    struct Verification: Identifiable {
        let id: String
        let name: String
        let usageOK: Bool
        let note: String
    }
    @Published private(set) var verifying = false
    @Published private(set) var verifyResults: [Verification] = []

    func verifyAllNow() async {
        guard !busy else { return }
        verifying = true
        defer { verifying = false }
        verifyResults = []
        for store in stores {
            let start = Date()
            await store.refresh(manual: true)
            let fresh = (store.snapshot?.fetchedAt ?? .distantPast) >= start && store.error == nil
            let note = fresh ? "登录与额度读取正常" : (store.message ?? store.error ?? "本次未读取到新额度，请稍后重试")
            verifyResults.append(Verification(id: store.id, name: store.snapshot?.email ?? L("未识别账号"),
                                              usageOK: fresh, note: note))
        }
    }

    func exportDiagnostics() throws -> URL {
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let target = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Desktop/quotabar-diagnostics-\(stamp).log")
        var report = "QuotaBar \(appVersion) · \(stamp)\n"
        for (index, store) in stores.enumerated() {
            let windows = store.snapshot?.windows.map { "\($0.label) \(Int($0.usedPercent))%" }.joined(separator: " · ")
            let check = verifyResults.first { $0.id == store.id }?.note
            report += "GPT #\(index + 1) · \(windows ?? "—") · \(store.error ?? check ?? "—")\n"
        }
        try Data(report.utf8).write(to: target, options: .withoutOverwriting)
        return target
    }

    init(storedRoot: URL? = nil, loginExecutable: URL? = CodexQuotaProbe.executable, autoStartAdded: Bool = true,
         currentStore: CodexQuotaStore? = nil) {
        stores = [currentStore ?? .shared]
        root = storedRoot ?? Paths.configDir.appendingPathComponent("codex-accounts", isDirectory: true)
        self.loginExecutable = loginExecutable
        self.autoStartAdded = autoStartAdded
        if let data = try? Data(contentsOf: indexURL), let saved = try? JSONDecoder().decode([String].self, from: data) {
            ids = Array(Set(saved.filter { UUID(uuidString: $0) != nil })).sorted()
            stores += ids.map { CodexQuotaStore(id: $0, home: root.appendingPathComponent($0, isDirectory: true)) }
        }
        observe()
    }

    private func observe() {
        observations = stores.map { store in
            store.$refreshing.removeDuplicates().dropFirst().sink { [weak self, weak store] _ in
                guard let self, !self.stores.contains(where: { $0 !== store && $0.refreshing }) else { return }
                self.objectWillChange.send()
            }
        }
    }

    func start() { stores.forEach { $0.start() } }
    func refreshNow() {
        guard switchingID == nil else { return }
        switchFailure = nil
        stores.forEach { $0.refreshNow() }
    }

    func switchDefault(to target: CodexQuotaStore) async -> Bool {
        guard canSwitch(to: target), let current = stores.first,
              stores.contains(where: { $0 === target }), ids.contains(target.id),
              let home = target.home, let original = current.snapshot?.email, let selected = target.snapshot?.email else { return false }
        switchingID = target.id
        switchFailure = nil
        current.setSwitching(true)
        target.setSwitching(true)
        defer {
            current.setSwitching(false)
            target.setSwitching(false)
            switchingID = nil
        }
        let primary = current.home ?? CodexQuotaProbe.defaultHome
        let executable = loginExecutable
        do {
            try await Task.detached(priority: .userInitiated) {
                try CodexLoginSwap.exchange(current: primary, target: home, expectedCurrent: original, expectedTarget: selected) { url in
                    try CodexQuotaProbe.identity(executable: executable, home: url)
                }
            }.value
            current.exchangeUsage(with: target)
            verifyResults = []
            return true
        } catch {
            let failure = error as? CodexLoginSwap.Failure ?? .unavailable
            if failure == .uncertain {
                current.invalidateIdentity()
                target.invalidateIdentity()
                verifyResults = []
            }
            switchFailure = failure.message
            return false
        }
    }

    func addAccount() {
        guard switchingID == nil else { return }
        guard !signingIn, let executable = loginExecutable else {
            if !signingIn { loginNote = "未找到 Codex CLI" }
            return
        }
        let id = UUID().uuidString
        let home = root.appendingPathComponent(id, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            try FileManager.default.createDirectory(at: home, withIntermediateDirectories: false,
                                                    attributes: [.posixPermissions: 0o700])
            try privateWrite(Data("cli_auth_credentials_store = \"file\"\n".utf8), to: home.appendingPathComponent("config.toml"))
            let process = Process()
            process.executableURL = executable
            process.arguments = ["login"]
            var environment = ProcessInfo.processInfo.environment
            environment["CODEX_HOME"] = home.path
            environment.removeValue(forKey: "OPENAI_API_KEY")
            environment.removeValue(forKey: "CODEX_API_KEY")
            process.environment = environment
            process.currentDirectoryURL = home
            // CLI opens the normal browser OAuth flow. Never retain its URLs, codes, or output in logs.
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            process.terminationHandler = { [weak self] child in
                Task { @MainActor in self?.completed(id: id, status: child.terminationStatus) }
            }
            pendingID = id
            loginProcess = process
            signingIn = true
            loginNote = "请在浏览器完成 GPT 登录；当前 Codex 登录保持不变。"
            try process.run()
            timeout = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 600_000_000_000)
                guard !Task.isCancelled else { return }
                self?.cancelLogin()
                self?.loginNote = "登录已超时，请重新添加"
            }
        } catch {
            pendingID = nil
            signingIn = false
            loginProcess = nil
            loginNote = "无法启动 GPT 登录，请稍后重试"
            discardUnregistered(id)
        }
    }

    private func completed(id: String, status: Int32) {
        guard pendingID == id else { return }
        timeout?.cancel(); timeout = nil
        pendingID = nil
        signingIn = false
        loginProcess = nil
        guard status == 0 else {
            loginNote = "GPT 登录未完成，可以重新添加"
            discardUnregistered(id)
            return
        }
        let home = root.appendingPathComponent(id)
        guard FileManager.default.fileExists(atPath: home.appendingPathComponent("auth.json").path) else {
            loginNote = "GPT 登录未保存，请重新添加"
            discardUnregistered(id)
            return
        }
        do {
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: home.appendingPathComponent("auth.json").path)
            let updated = ids + [id]
            try privateWrite(try JSONEncoder().encode(updated), to: indexURL)
            ids = updated
            let store = CodexQuotaStore(id: id, home: home)
            stores.append(store)
            observe()
            if autoStartAdded { store.start() }
            loginNote = "GPT 账号已添加"
        } catch { loginNote = "登录已完成，但账号登记失败，请重试" }
    }

    func cancelLogin() {
        let id = pendingID
        pendingID = nil
        timeout?.cancel(); timeout = nil
        if let process = loginProcess, process.isRunning { kill(process.processIdentifier, SIGKILL) }
        loginProcess = nil
        signingIn = false
        loginNote = nil
        if let id { discardUnregistered(id) }
    }

    func remove(_ store: CodexQuotaStore) {
        guard switchingID == nil, store.id != "current", !store.refreshing, UUID(uuidString: store.id) != nil else { return }
        do {
            let remaining = ids.filter { $0 != store.id }
            try privateWrite(try JSONEncoder().encode(remaining), to: indexURL)
            store.stop()
            ids = remaining
            stores.removeAll { $0.id == store.id }
            verifyResults.removeAll { $0.id == store.id }
            observe()
            // Preserve credentials for undo; this action removes only QuotaBar's registration.
            loginNote = "已移除该账号的额度卡片"
        } catch { loginNote = "账号移除失败，请重试" }
    }

    private func discardUnregistered(_ id: String) {
        guard UUID(uuidString: id) != nil, !ids.contains(id) else { return }
        try? FileManager.default.removeItem(at: root.appendingPathComponent(id))
    }
}
