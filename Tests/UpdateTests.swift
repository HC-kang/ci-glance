import CryptoKit
import Security
import Foundation

@discardableResult
private func shell(_ path: String, _ arguments: [String]) -> (Int32, String) {
    let process = Process(), pipe = Pipe()
    process.executableURL = URL(fileURLWithPath: path)
    process.arguments = arguments
    process.standardOutput = pipe
    process.standardError = pipe
    try! process.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return (process.terminationStatus, String(decoding: data, as: UTF8.self))
}

private func sha256(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }

/// 서명한 가짜 앱을 만들어 zip으로 준다. `tamper`면 서명한 뒤에 실행 파일을 바꾼다.
private func fakeRelease(in folder: URL, version: String, id: String = Updater.bundleID, tamper: Bool = false) -> (zip: Data, cdhash: String) {
    let app = folder.appendingPathComponent("CIGlance.app")
    try? FileManager.default.removeItem(at: app)
    let macOS = app.appendingPathComponent("Contents/MacOS")
    try! FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)
    try! FileManager.default.copyItem(atPath: "/usr/bin/true", toPath: macOS.appendingPathComponent("CIGlance").path)
    let plist: NSDictionary = ["CFBundleIdentifier": id, "CFBundleExecutable": "CIGlance", "CFBundleShortVersionString": version,
                               "CFBundlePackageType": "APPL"]
    plist.write(to: app.appendingPathComponent("Contents/Info.plist"), atomically: true)
    shell("/usr/bin/codesign", ["--force", "--sign", "-", "--timestamp=none", app.path])
    let (_, info) = shell("/usr/bin/codesign", ["-dvvv", app.path])
    let cdhash = info.split(separator: "\n").first { $0.hasPrefix("CDHash=") }.map { String($0.dropFirst(7)) } ?? ""
    if tamper {
        let handle = try! FileHandle(forWritingTo: macOS.appendingPathComponent("CIGlance"))
        try! handle.seek(toOffset: 0x4000)
        handle.write(Data([0x90, 0x90, 0x90, 0x90]))
        try! handle.close()
    }
    let zip = folder.appendingPathComponent("app.zip")
    try? FileManager.default.removeItem(at: zip)
    shell("/usr/bin/ditto", ["-c", "-k", "--keepParent", app.path, zip.path])
    return (try! Data(contentsOf: zip), cdhash)
}

private func oldApp(in folder: URL) -> URL {
    let target = folder.appendingPathComponent("Installed/CIGlance.app")
    try? FileManager.default.removeItem(at: target)
    try! FileManager.default.createDirectory(at: target.appendingPathComponent("Contents"), withIntermediateDirectories: true)
    try! Data("old".utf8).write(to: target.appendingPathComponent("Contents/old"))
    return target
}

private func installedVersion(_ target: URL) -> String? {
    NSDictionary(contentsOf: target.appendingPathComponent("Contents/Info.plist"))?["CFBundleShortVersionString"] as? String
}

/// 설치해 보고, 거부하면 그 까닭을 준다. 따로 주지 않은 값은 릴리스와 맞는 값을 쓴다.
private func install(_ release: (zip: Data, cdhash: String), sha256 sum: String? = nil, cdhash: String? = nil, version: String = "9.0.0",
                     over target: URL, trust: (Updater.Signature) -> Bool = \.adhoc) -> UpdateError? {
    do {
        try Updater.install(zip: release.zip, sha256: sum ?? sha256(release.zip), cdhash: cdhash ?? release.cdhash, version: version,
                            over: target, trust: trust)
        return nil
    } catch { return error as? UpdateError }
}

@MainActor
func updateTests() async {
    print("업데이트")
    check("판 번호를 숫자로 비교한다", Updater.isNewer("v0.10.0", than: "0.9.9"))
    check("같은 판은 새 판이 아니다", !Updater.isNewer("v0.2.0", than: "0.2.0"))
    check("낮은 판은 새 판이 아니다", !Updater.isNewer("v0.1.9", than: "0.2.0"))
    check("모양이 다른 태그는 무시한다", !Updater.isNewer("v1.0", than: "0.2.0") && !Updater.isNewer("latest", than: "0.2.0"))

    let a = String(repeating: "a", count: 64), b = String(repeating: "B", count: 64)
    let sums = "\(a)  CIGlance-1.0.0.zip\n\(b)  CIGlance-1.0.0.dmg\n"
    equal("SHA256SUMS에서 파일의 값을 찾는다", Updater.checksum(sums, file: "CIGlance-1.0.0.dmg"), b.lowercased())
    equal("없는 파일은 nil이다", Updater.checksum(sums, file: "CIGlance-0.9.0.zip"), nil)
    equal("길이가 틀린 값은 쓰지 않는다", Updater.checksum("abc  CIGlance-1.0.0.zip", file: "CIGlance-1.0.0.zip"), nil)
    let hash = "560e5fcbde3ad679c18cf5c69d65b9492a37406d"
    equal("릴리스 글에서 CDHash를 찾는다", Updater.cdhash("명령 2>&1 | grep CDHash\n\n`CDHash=\(hash)`가 나와야 한다."), hash)
    equal("CDHash가 없는 글은 nil이다", Updater.cdhash("CDHash를 비교한다"), nil)

    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ciglance-update-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

    let good = fakeRelease(in: folder, version: "9.0.0")
    let signature = Updater.signature(folder.appendingPathComponent("CIGlance.app"))
    equal("Security로 읽은 CDHash가 codesign과 같다", signature?.cdhash, good.cdhash)
    check("ad-hoc 서명으로 읽는다", signature?.adhoc == true && signature?.developerID == false)
    var requirement: SecRequirement?
    check("Developer ID 요건 글이 맞다",
          SecRequirementCreateWithString(Updater.developerIDRequirement() as CFString, [], &requirement) == errSecSuccess)

    var target = oldApp(in: folder)
    equal("SHA-256이 다르면 바꾸지 않는다",
          install(good, sha256: a, over: target), .badChecksum)
    equal("CDHash가 다르면 바꾸지 않는다",
          install(good, cdhash: hash, over: target), .badSignature)
    equal("판 번호가 다르면 바꾸지 않는다",
          install(good, version: "9.0.1", over: target), .badVersion)
    check("실패한 뒤에도 원래 앱이 그대로다", FileManager.default.fileExists(atPath: target.appendingPathComponent("Contents/old").path))

    let other = fakeRelease(in: folder, version: "9.0.0", id: "dev.example.Other")
    equal("번들 ID가 다르면 바꾸지 않는다",
          install(other, over: target),
          .badSignature)
    let tampered = fakeRelease(in: folder, version: "9.0.0", tamper: true)
    equal("서명한 뒤 바뀐 앱은 바꾸지 않는다",
          install(tampered, over: target),
          .badSignature)
    equal("격리된 위치에서 돌면 바꾸지 않는다",
          install(good, over: URL(fileURLWithPath: "/private/var/folders/x/AppTranslocation/y/d/CIGlance.app"), trust: \.developerID),
          .translocated)

    equal("0.5.0부터는 ad-hoc 서명을 받지 않는다",
          install(good, over: target, trust: \.developerID),
          .badSignature)
    equal("모두 맞으면 바꾼다",
          install(good, over: target), nil)
    equal("바꾼 앱의 판", installedVersion(target), "9.0.0")
    equal("바꾼 앱의 서명", Updater.signature(target)?.cdhash, good.cdhash)

    // Monitor를 거쳐 확인하고 받는다.
    let monitor = Monitor(defaults: UserDefaults(suiteName: "ciglance-update-\(UUID().uuidString)")!, demo: true)
    func release(_ tag: String, notes: String? = nil, assets: [String] = ["CIGlance-9.1.0.zip", "SHA256SUMS"]) -> ReleaseFeed.Release {
        .init(tag: tag, notes: notes ?? "`CDHash=\(good.cdhash)`",
              assets: assets.map { .init(name: $0, url: URL(string: "https://github.com/x/y/releases/download/\(tag)/\($0)")!) })
    }
    await monitor.checkForUpdate(current: "9.1.0") { release("v9.1.0") }
    equal("같은 판이면 최신이다", monitor.update, .upToDate)
    await monitor.checkForUpdate(current: "9.0.0") { release("v9.1.0") }
    equal("새 판을 찾는다", monitor.update, .available(release("v9.1.0")))
    await monitor.checkForUpdate(current: "9.0.0") { throw APIError.offline }
    equal("스스로 확인하다 실패하면 앞 상태를 둔다", monitor.update, .available(release("v9.1.0")))

    let next = fakeRelease(in: folder, version: "9.1.0")
    target = oldApp(in: folder)
    var asked: [String] = []
    let installed = await monitor.installUpdate(over: target, trust: { $0.adhoc }) { url in
        asked.append(url.lastPathComponent)
        return url.lastPathComponent == "SHA256SUMS" ? Data("\(sha256(next.zip))  CIGlance-9.1.0.zip\n".utf8) : next.zip
    }
    // 위 release()의 CDHash는 9.0.0 앱의 값이다. 9.1.0 앱은 CDHash가 달라서 설치하지 않아야 한다.
    check("릴리스 글의 CDHash와 다른 앱은 설치하지 않는다", !installed && monitor.update.release != nil, "\(monitor.update)")
    equal("받은 순서", asked, ["SHA256SUMS", "CIGlance-9.1.0.zip"])

    await monitor.checkForUpdate(current: "9.0.0") { release("v9.1.0", notes: "`CDHash=\(next.cdhash)`") }
    let ok = await monitor.installUpdate(over: target, trust: { $0.adhoc }) { url in
        url.lastPathComponent == "SHA256SUMS" ? Data("\(sha256(next.zip))  CIGlance-9.1.0.zip\n".utf8) : next.zip
    }
    check("검증이 맞으면 설치한다", ok)
    equal("설치한 뒤에는 받는 중으로 남지 않는다", monitor.update, .none)
    equal("설치한 판", installedVersion(target), "9.1.0")

    await monitor.checkForUpdate(current: "9.0.0") { release("v9.1.0", assets: ["CIGlance-9.1.0.dmg"]) }
    let missing = await monitor.installUpdate(over: target, trust: { $0.adhoc }) { _ in Data() }
    check("zip이나 SHA256SUMS가 없으면 받지 않는다", !missing)
    equal("없을 때 알리는 글", monitor.update, .failed(Monitor.message(UpdateError.missingAsset), release("v9.1.0", assets: ["CIGlance-9.1.0.dmg"])))
}

@MainActor
func updateEdgeTests() async {
    print("업데이트 경계")
    let hash1 = String(repeating: "1", count: 40), hash2 = String(repeating: "2", count: 40)
    equal("릴리스 글에 CDHash가 둘이면 마지막 값을 쓴다", Updater.cdhash("바뀐 것: CDHash=\(hash1)\n\n## 서명 확인\nCDHash=\(hash2)"), hash2)

    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ciglance-edge-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let good = fakeRelease(in: folder, version: "9.0.0")
    // CIGlance.app 자리에 진짜 앱을 가리키는 링크를 둔 zip
    let links = folder.appendingPathComponent("links")
    try! FileManager.default.createDirectory(at: links, withIntermediateDirectories: true)
    try! FileManager.default.createSymbolicLink(at: links.appendingPathComponent("CIGlance.app"), withDestinationURL: folder.appendingPathComponent("CIGlance.app"))
    let zipURL = folder.appendingPathComponent("link.zip")
    shell("/usr/bin/ditto", ["-c", "-k", links.path, zipURL.path])
    let (_, listing) = shell("/usr/bin/zipinfo", [zipURL.path])
    check("시험용 zip이 링크를 담는다", listing.contains("lrwx"), listing)
    let linkZip = try! Data(contentsOf: zipURL)
    let target = oldApp(in: folder)
    equal("CIGlance.app이 링크면 바꾸지 않는다",
          install((linkZip, good.cdhash), over: target),
          .badSignature)
    check("링크를 거부한 뒤에도 원래 앱이 그대로다", FileManager.default.fileExists(atPath: target.appendingPathComponent("Contents/old").path))

    // 확인을 기다리는 사이에 설치가 시작되면 설치 상태를 덮지 않는다.
    let monitor = Monitor(defaults: UserDefaults(suiteName: "ciglance-edge-\(UUID().uuidString)")!, demo: true)
    let release = ReleaseFeed.Release(tag: "v9.1.0", notes: "", assets: [])
    monitor.update = .installing(release)
    await monitor.checkForUpdate(current: "9.0.0") { release }
    equal("설치 중에는 확인 결과로 덮지 않는다", monitor.update, .installing(release))
    let second = await monitor.installUpdate(over: target, trust: { $0.adhoc }) { _ in Data() }
    check("설치 중에는 두 번째 설치를 시작하지 않는다", !second)

    monitor.update = .available(release)
    let moved = await monitor.installUpdate(over: URL(fileURLWithPath: "/private/var/folders/x/AppTranslocation/y/d/CIGlance.app"), fetch: { url in
        check("격리된 위치면 받지 않는다", false, url.absoluteString)
        return Data()
    })
    check("격리된 위치면 설치하지 않는다", !moved)
    equal("격리된 위치 안내", monitor.update, .failed(Monitor.message(UpdateError.translocated), release))

    monitor.update = .none
    await monitor.checkForUpdate(manual: true, current: "9.0.0") { throw APIError.limited(until: Date()) }
    equal("한도에 걸리면 한도라고 알린다", monitor.update, .failed("GitHub 요청 한도에 걸렸습니다. 한 시간쯤 뒤에 다시 해 주세요.", nil))
}

@MainActor
func updateNoticeTests() async {
    print("새 판 알림")
    let (defaults, clean) = scratchDefaults("update-notice")
    defer { clean() }
    var clock = Calendar.current.startOfDay(for: t0) + 12 * 3600, sent: [String] = []
    let monitor = fakeMonitor(defaults, now: { clock })
    monitor.onUpdate = { sent.append($0.tag) }
    func check(_ tag: String, manual: Bool = false) async {
        await monitor.checkForUpdate(manual: manual, current: "9.0.0") { ReleaseFeed.Release(tag: tag, notes: "", assets: []) }
    }
    await check("v9.1.0")
    equal("연결하기 전에는 알리지 않는다", sent, [])
    monitor.prefs = Prefs(account: "dana", owner: "maple-works", watchReleases: false)
    monitor.stop()
    await check("v9.0.0")
    equal("같은 판이면 알리지 않는다", sent, [])
    await check("v9.1.0")
    await check("v9.1.0")
    monitor.announceUpdate()
    equal("새 판은 한 번만 알린다", sent, ["v9.1.0"])
    equal("앱을 다시 켜도 기억한다", Prefs.load(defaults).announcedUpdate, "v9.1.0")

    monitor.prefs.quiet = QuietHours(enabled: true, start: 11 * 60, end: 13 * 60)
    await check("v9.2.0")
    equal("알림을 끄는 시간대에는 보내지 않는다", sent, ["v9.1.0"])
    clock += 3600
    monitor.announceUpdate()
    equal("그 시간이 끝나면 보낸다", sent, ["v9.1.0", "v9.2.0"])

    monitor.prefs.notify = false
    await check("v9.3.0")
    equal("알림을 껐으면 보내지 않는다", sent.count, 2)
    await check("v9.3.0", manual: true)
    monitor.prefs.notify = true
    monitor.announceUpdate()
    equal("직접 눌러 찾은 판은 알리지 않는다", sent.count, 2)
    let banner = ReleaseFeed.Release(tag: "v9.3.0", notes: "", assets: []).banner
    equal("알림의 글", [banner.id, banner.title], ["update", "CI Glance 새 판: 9.3.0"])
}
