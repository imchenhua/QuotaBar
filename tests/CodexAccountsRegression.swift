import Foundation

@main struct CodexAccountsRegression {
    @MainActor static func switching(_ directory: URL) async throws {
        let fm = FileManager.default
        let base = directory.resolvingSymlinksInPath()
        let executable = base.appendingPathComponent("probe")
        try fm.copyItem(at: URL(fileURLWithPath: "tests/fixtures/codex-protocol.py"), to: executable)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        try Data("switch".utf8).write(to: base.appendingPathComponent("scenario.txt"))
        let root = base.appendingPathComponent("test-accounts"), id = UUID().uuidString
        let primary = base.appendingPathComponent("default"), saved = root.appendingPathComponent(id)
        let a = primary.appendingPathComponent("auth.json"), b = saved.appendingPathComponent("auth.json")
        try privateWrite(try JSONEncoder().encode([id]), to: root.appendingPathComponent("accounts.json"))
        func fixture(_ home: URL, _ name: String, _ percent: Double) throws {
            try privateWrite(Data(name.utf8), to: home.appendingPathComponent("auth.json"))
            let window = CodexQuotaWindow(id: "test", bucket: "Codex", label: "7天", usedPercent: percent, resetsAt: nil)
            let snapshot = CodexQuotaSnapshot(email: name + "@example.invalid", plan: "plus", windows: [window], fetchedAt: Date())
            try privateWrite(try JSONEncoder().encode(["snapshot": snapshot]), to: home.appendingPathComponent("quotabar-quota.json"))
        }
        try fixture(primary, "primary", 92)
        try fixture(saved, "saved", 17)
        let config = saved.appendingPathComponent("config.toml")
        try privateWrite(Data("cli_auth_credentials_store = \"file\"\n".utf8), to: config)
        let current = CodexQuotaStore(home: primary)
        let accounts = CodexAccounts(storedRoot: root, loginExecutable: executable, autoStartAdded: false, currentStore: current)
        let other = accounts.stores[1]
        let first = Task { await accounts.switchDefault(to: other) }
        for _ in 0..<100 where accounts.switchingID == nil { await Task.yield() }
        precondition(accounts.switchingID == id)
        let duplicate = await accounts.switchDefault(to: other)
        accounts.remove(other)
        precondition(!duplicate && accounts.busy && accounts.stores.count == 2)
        let success = await first.value
        precondition(success && accounts.switchFailure == nil && !accounts.busy, accounts.switchFailure ?? "切换失败")
        precondition(current.snapshot?.email == "saved@example.invalid" && other.snapshot?.email == "primary@example.invalid")
        precondition(current.snapshot?.windows.first?.usedPercent == 17 && other.snapshot?.windows.first?.usedPercent == 92)
        quotaFileQueue.sync {}
        precondition(CodexQuotaStore(home: primary).snapshot?.email == current.snapshot?.email)
        precondition(CodexQuotaStore(home: saved).snapshot?.email == other.snapshot?.email)
        let reversed = await accounts.switchDefault(to: other)
        precondition(reversed && current.snapshot?.email == "primary@example.invalid")
        quotaFileQueue.sync {}
        let methods = try String(contentsOf: base.appendingPathComponent("methods.jsonl"), encoding: .utf8)
        precondition(!methods.contains("rateLimits") && methods.components(separatedBy: "account/read").count == 9)
        func identity(_ name: String) -> CodexAccount {
            CodexAccount(type: "chatgpt", email: name + "@example.invalid", planType: "plus", id: nil, accountId: nil)
        }
        func expect(_ expected: CodexLoginSwap.Failure, _ read: (URL) throws -> CodexAccount) throws {
            do {
                try CodexLoginSwap.exchange(current: primary, target: saved, expectedCurrent: "primary@example.invalid", expectedTarget: "saved@example.invalid", identity: read)
                preconditionFailure("预期拒绝切换")
            } catch let error as CodexLoginSwap.Failure { precondition(error == expected) }
        }
        try expect(.changed) { _ in identity("unexpected") }
        var checks = 0
        try expect(.restored) { url in
            checks += 1
            if checks == 3 { throw CodexQuotaError.timeout }
            return identity(url == primary ? "primary" : "saved")
        }
        let firstBytes = try Data(contentsOf: a), secondBytes = try Data(contentsOf: b)
        precondition(firstBytes == Data("primary".utf8) && secondBytes == Data("saved".utf8))
        try privateWrite(Data("cli_auth_credentials_store = \"keyring\"\n".utf8), to: config)
        try expect(.storage) { _ in preconditionFailure() }
        try privateWrite(Data("cli_auth_credentials_store = 'file' # fixture\n".utf8), to: config)
        var external = 0
        try expect(.uncertain) { url in
            external += 1
            if external == 3 {
                try privateWrite(Data("changed-externally".utf8), to: a)
                throw CodexQuotaError.identityChanged
            }
            return identity(url == primary ? "primary" : "saved")
        }
        let changed = try Data(contentsOf: a), previous = try Data(contentsOf: b)
        precondition(changed == Data("changed-externally".utf8) && previous == Data("primary".utf8))
        try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: b.path)
        try expect(.unsupported) { _ in preconditionFailure() }
        try fm.removeItem(at: b)
        try fm.createSymbolicLink(at: b, withDestinationURL: a)
        try expect(.unsupported) { _ in preconditionFailure() }
        try fm.removeItem(at: b)
        try expect(.unsupported) { _ in preconditionFailure() }
        print("通过：双向默认切换、并发互斥、额度归属、只读身份校验、验证失败回滚、权限及链接保护")
    }

    @MainActor static func main() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("quotabar-logins-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try await switching(directory)
        let executable = directory.appendingPathComponent("codex-login")
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "tests/fixtures/codex-login.py"), to: executable)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        let root = directory.appendingPathComponent("accounts")
        let accounts = CodexAccounts(storedRoot: root, loginExecutable: executable, autoStartAdded: false)
        let realAuth = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex/auth.json")
        let original = try? Data(contentsOf: realAuth)
        func scenario(_ value: String) throws {
            try value.write(to: directory.appendingPathComponent("login-scenario.txt"), atomically: true, encoding: .utf8)
        }
        func settle() async throws {
            for _ in 0..<100 {
                if !accounts.signingIn { return }
                try await Task.sleep(nanoseconds: 50_000_000)
            }
            preconditionFailure("Login completion must be bounded")
        }
        try scenario("success")
        accounts.addAccount()
        accounts.addAccount() // A second click must not start a second flow.
        try await settle()
        precondition(accounts.stores.count == 2)
        let added = accounts.stores[1]
        precondition(added.home?.deletingLastPathComponent().standardizedFileURL.path == root.standardizedFileURL.path)
        let auth = added.home!.appendingPathComponent("auth.json")
        let permissions = try FileManager.default.attributesOfItem(atPath: auth.path)
        precondition((permissions[.posixPermissions] as? NSNumber)?.intValue == 0o600)
        let reloaded = CodexAccounts(storedRoot: root, loginExecutable: executable, autoStartAdded: false)
        precondition(reloaded.stores.map(\.id).contains(added.id), "Account registration survives relaunch")
        accounts.remove(added)
        precondition(accounts.stores.count == 1 && FileManager.default.fileExists(atPath: auth.path), "Removing a card preserves credentials for undo")
        try scenario("failure")
        accounts.addAccount()
        try await settle()
        precondition(accounts.stores.count == 1, "Failed login must not register an account")
        try scenario("cancel")
        accounts.addAccount()
        try await Task.sleep(nanoseconds: 150_000_000)
        accounts.cancelLogin()
        try await Task.sleep(nanoseconds: 150_000_000)
        precondition(!accounts.signingIn && accounts.stores.count == 1)
        precondition((try? Data(contentsOf: realAuth)) == original, "Adding or cancelling a GPT account never changes current Codex auth")
        print("PASS: GPT isolated login, repeated-click guard, success, failure, cancellation, private auth permissions, persistence, removal, current auth unchanged")
    }
}
