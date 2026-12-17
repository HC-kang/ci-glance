import CryptoKit
import Foundation
import Security

enum UpdateError: Error, Equatable {
    case missingAsset, badChecksum, badSignature, badVersion, unzipFailed, notWritable, translocated
}

/// 받은 새 판을 검증하고 지금 앱 자리에 바꿔 넣는다.
/// 프로그램은 zip을 푸는 `/usr/bin/ditto`만 실행한다(`scripts/check-read-only.sh`가 막는다).
enum Updater {
    static let bundleID = "dev.ciglance.CIGlance"
    static let archive = "CIGlance-%@.zip"

    static func isNewer(_ tag: String, than current: String) -> Bool {
        func parts(_ text: String) -> [Int]? {
            let numbers = text.drop { $0 == "v" }.split(separator: ".").map { Int($0) }
            return numbers.count == 3 && !numbers.contains(nil) ? numbers.map { $0! } : nil
        }
        guard let new = parts(tag), let old = parts(current) else { return false }
        return old.lexicographicallyPrecedes(new)
    }

    /// `SHA256SUMS`에서 파일 하나의 값을 찾는다.
    static func checksum(_ sums: String, file: String) -> String? {
        for line in sums.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: " ", omittingEmptySubsequences: true)
            guard parts.count == 2, parts[1] == file || parts[1] == "*\(file)" else { continue }
            let value = parts[0].lowercased()
            return value.count == 64 && value.allSatisfy(\.isHexDigit) ? value : nil
        }
        return nil
    }

    /// 릴리스 글의 「서명 확인」에 적힌 `CDHash=…` 값.
    static func cdhash(_ notes: String) -> String? {
        // 설치 안내는 바뀐 것 뒤에 붙는다. 그래서 마지막 값을 쓴다.
        let pattern = try! NSRegularExpression(pattern: "CDHash=([0-9a-f]{40})")
        guard let match = pattern.matches(in: notes, range: NSRange(notes.startIndex..., in: notes)).last,
              let range = Range(match.range(at: 1), in: notes) else { return nil }
        return String(notes[range])
    }

    struct Signature: Equatable {
        var identifier: String
        var cdhash: String
        var adhoc: Bool
    }

    /// 서명이 온전할 때만 값을 준다. `codesign --verify --deep --strict`와 같은 검사다.
    static func signature(_ app: URL) -> Signature? {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code else { return nil }
        let strict = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode | kSecCSRestrictSymlinks)
        guard SecStaticCodeCheckValidity(code, strict, nil) == errSecSuccess else { return nil }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let info = info as? [String: Any],
              let identifier = info[kSecCodeInfoIdentifier as String] as? String,
              let unique = info[kSecCodeInfoUnique as String] as? Data else { return nil }
        let flags = (info[kSecCodeInfoFlags as String] as? NSNumber)?.uint32Value ?? 0
        let adhoc = flags & 0x2 != 0 && info[kSecCodeInfoCertificates as String] == nil  // kSecCodeSignatureAdhoc
        return Signature(identifier: identifier, cdhash: unique.map { String(format: "%02x", $0) }.joined(), adhoc: adhoc)
    }

    /// zip의 SHA-256, 앱의 서명과 CDHash, 판 번호가 모두 맞을 때만 `target`을 바꾼다. 하나라도 다르면 손대지 않는다.
    static func install(zip: Data, sha256: String, cdhash: String, version: String, over target: URL) throws {
        let digest = SHA256.hash(data: zip).map { String(format: "%02x", $0) }.joined()
        guard digest == sha256.lowercased() else { throw UpdateError.badChecksum }
        // 격리된 채로 연 앱은 읽기 전용 임시 위치에서 돈다.
        guard !target.path.contains("/AppTranslocation/") else { throw UpdateError.translocated }

        let files = FileManager.default
        let work: URL
        do {
            work = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: target, create: true)
        } catch { throw UpdateError.notWritable }
        defer { try? files.removeItem(at: work) }
        let zipFile = work.appendingPathComponent("update.zip"), folder = work.appendingPathComponent("out")
        do { try zip.write(to: zipFile) } catch { throw UpdateError.notWritable }
        guard unzip(zipFile, to: folder) else { throw UpdateError.unzipFailed }

        let app = folder.appendingPathComponent("CIGlance.app")
        // 링크를 옮기면 링크가 가리키는 임시 폴더가 지워져 앱이 사라진다.
        guard (try? app.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false else { throw UpdateError.badSignature }
        guard let signature = signature(app), signature.identifier == bundleID, signature.adhoc,
              signature.cdhash == cdhash.lowercased() else { throw UpdateError.badSignature }
        guard let plist = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")),
              plist["CFBundleShortVersionString"] as? String == version else { throw UpdateError.badVersion }
        do { _ = try files.replaceItemAt(target, withItemAt: app) } catch { throw UpdateError.notWritable }
    }

    private static func unzip(_ zip: URL, to folder: URL) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-x", "-k", zip.path, folder.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }
}
