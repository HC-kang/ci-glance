import Foundation
import Security

enum TokenError: Error, Equatable {
    case ghMissing, ghLoggedOut, keychainEmpty, keychainFailed(OSStatus)
}

/// `gh` CLI에서 로그인 계정과 토큰을 읽는다. 활성 계정을 바꾸는 명령은 쓰지 않는다.
enum GH {
    static let searchPaths = ["/opt/homebrew/bin/gh", "/usr/local/bin/gh"]

    /// 메뉴 막대 앱은 셸의 PATH를 물려받지 않는다. 사용자가 위치를 정했으면 다른 곳을 찾지 않는다.
    static func find(custom: String) -> String? {
        let paths = custom.isEmpty ? searchPaths : [(custom as NSString).expandingTildeInPath]
        return paths.first { $0.hasPrefix("/") && FileManager.default.isExecutableFile(atPath: $0) && !isFolder($0) }
    }

    private static func isFolder(_ path: String) -> Bool {
        var folder: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &folder) && folder.boolValue
    }

    static let statusArguments = ["auth", "status", "--hostname", "github.com"]
    static func tokenArguments(_ account: String) -> [String] {
        ["auth", "token", "--hostname", "github.com", "--user", account]
    }

    /// GH_TOKEN이 있으면 `gh`가 고른 계정 대신 그 토큰을 준다. 그래서 뺀다.
    static func environment(_ base: [String: String]) -> [String: String] {
        var env = base.filter { ["HOME", "USER", "TMPDIR", "GH_CONFIG_DIR", "XDG_CONFIG_HOME"].contains($0.key) }
        env["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin"
        env["GH_NO_UPDATE_NOTIFIER"] = "1"
        env["GH_PROMPT_DISABLED"] = "1"
        env["NO_COLOR"] = "1"
        return env
    }

    static func parseAccounts(_ output: String) -> [String] {
        let pattern = try! NSRegularExpression(pattern: "github\\.com account ([A-Za-z0-9][A-Za-z0-9_-]*)")
        let range = NSRange(output.startIndex..., in: output)
        var seen = Set<String>()
        return pattern.matches(in: output, range: range)
            .compactMap { Range($0.range(at: 1), in: output).map { String(output[$0]) } }
            .filter { seen.insert($0).inserted }
    }

    static func accounts(path: String) async throws -> [String] {
        guard let gh = find(custom: path) else { throw TokenError.ghMissing }
        let (_, output) = await run(gh, statusArguments)
        let accounts = parseAccounts(output)
        if accounts.isEmpty { throw TokenError.ghLoggedOut }
        return accounts
    }

    static func token(account: String, path: String) async throws -> String {
        guard let gh = find(custom: path) else { throw TokenError.ghMissing }
        guard !account.isEmpty, !account.hasPrefix("-") else { throw TokenError.ghLoggedOut }
        let (status, output) = await run(gh, tokenArguments(account), errors: false)
        let token = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard status == 0, isToken(token) else { throw TokenError.ghLoggedOut }
        return token
    }

    static func isToken(_ text: String) -> Bool {
        text.count >= 20 && text.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "_-.".contains($0)) }
    }

    /// 출력에는 토큰이 들어 있을 수 있다. 기록하거나 오류 글에 넣으면 안 된다.
    private static func run(_ path: String, _ arguments: [String], errors: Bool = true) async -> (Int32, String) {
        await withCheckedContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process(), pipe = Pipe()
                process.executableURL = URL(fileURLWithPath: path)
                process.arguments = arguments
                process.environment = environment(ProcessInfo.processInfo.environment)
                process.standardInput = FileHandle.nullDevice
                process.standardOutput = pipe
                process.standardError = errors ? pipe : FileHandle.nullDevice
                guard (try? process.run()) != nil else { return done.resume(returning: (-1, "")) }
                DispatchQueue.global().asyncAfter(deadline: .now() + 20) { if process.isRunning { process.terminate() } }
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                done.resume(returning: (process.terminationStatus, String(decoding: data, as: UTF8.self)))
            }
        }
    }
}

/// 붙여 넣은 토큰만 키체인에 둔다. `gh`에서 읽은 토큰은 메모리에만 있다.
enum Keychain {
    static let service = "dev.ciglance.CIGlance.token"

    private static func query(_ service: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: "github.com"]
    }

    static func save(_ token: String, service: String = service) throws {
        SecItemDelete(query(service) as CFDictionary)
        var item = query(service)
        item[kSecValueData] = Data(token.utf8)
        item[kSecAttrLabel] = "CI Glance"
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw TokenError.keychainFailed(status) }
    }

    static func load(service: String = service) throws -> String {
        var item = query(service)
        item[kSecReturnData] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(item as CFDictionary, &result)
        if status == errSecItemNotFound { throw TokenError.keychainEmpty }
        guard status == errSecSuccess, let data = result as? Data else { throw TokenError.keychainFailed(status) }
        return String(decoding: data, as: UTF8.self)
    }

    static func delete(service: String = service) { SecItemDelete(query(service) as CFDictionary) }
}
