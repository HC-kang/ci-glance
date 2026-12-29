import Foundation

extension ReleaseFeed.Release {
    /// 누르면 업데이트하는 화면을 여는 알림. 새 판의 알림이 앞 판의 것을 바꾼다.
    static let bannerID = "update"
    var banner: Banner {
        Banner(id: Self.bannerID, title: L("CI Glance 새 판: \(version)", "CI Glance \(version) is available"),
               body: L("누르면 업데이트할 수 있는 화면을 엽니다.", "Click to open the update screen."))
    }
}

extension Monitor {
    enum Update: Equatable {
        case none, checking, upToDate
        case available(ReleaseFeed.Release)
        case installing(ReleaseFeed.Release)
        case failed(String, ReleaseFeed.Release?)

        var isInstalling: Bool { if case .installing = self { return true } else { return false } }

        /// 목록에 띠로 보일 상태인가.
        var isNotice: Bool {
            switch self {
            case .available, .installing, .failed: return true
            default: return false
            }
        }

        var release: ReleaseFeed.Release? {
            switch self {
            case .available(let release), .installing(let release): return release
            case .failed(_, let release): return release
            default: return nil
            }
        }
    }

    nonisolated static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
    }

    /// 새 판이 있는지만 본다. 스스로 찾을 때 실패하면 알리지 않고 앞 상태를 둔다.
    func checkForUpdate(manual: Bool = false, current: String = Monitor.currentVersion,
                        latest: () async throws -> ReleaseFeed.Release = { try await ReleaseFeed.latest() }) async {
        if update.isInstalling { return }
        let before = update
        if manual { update = .checking }
        do {
            let release = try await latest()
            // 기다리는 사이에 설치가 시작됐으면 그 상태를 덮지 않는다.
            if update.isInstalling { return }
            update = Updater.isNewer(release.tag, than: current) ? .available(release) : .upToDate
            // 직접 눌러 찾은 판은 이미 화면에서 보았다.
            if manual, update.release != nil { prefs.announcedUpdate = release.tag }
            announceUpdate()
        } catch {
            if update.isInstalling { return }
            update = manual ? .failed(Self.message(error, checking: true), nil) : before
        }
    }

    /// 새 판을 받아 검증하고 `target`을 바꾼다. 바꿨으면 true다. 다시 켜는 일은 부르는 쪽이 한다.
    func installUpdate(over target: URL = Bundle.main.bundleURL,
                       trust: @escaping @Sendable (Updater.Signature) -> Bool = { $0.developerID },
                       fetch: @escaping (URL) async throws -> Data = { try await ReleaseFeed.fetch($0) }) async -> Bool {
        guard let release = update.release, !update.isInstalling else { return false }
        // 받기 전에 멈춘다.
        if Updater.isTranslocated(target) {
            update = .failed(Self.message(UpdateError.translocated), release)
            return false
        }
        update = .installing(release)
        let name = String(format: Updater.archive, release.version)
        do {
            guard let zipURL = release.asset(name), let sumsURL = release.asset("SHA256SUMS"),
                  let cdhash = Updater.cdhash(release.notes) else { throw UpdateError.missingAsset }
            let sums = String(decoding: try await fetch(sumsURL), as: UTF8.self)
            guard let sha256 = Updater.checksum(sums, file: name) else { throw UpdateError.missingAsset }
            let zip = try await fetch(zipURL)
            let version = release.version
            try await Task.detached {
                try Updater.install(zip: zip, sha256: sha256, cdhash: cdhash, version: version, over: target, trust: trust)
            }.value
            update = .none
            return true
        } catch {
            update = .failed(Self.message(error), release)
            return false
        }
    }

    static func message(_ error: Error, checking: Bool = false) -> String {
        if case .limited = error as? APIError {
            return L("GitHub 요청 한도에 걸렸습니다. 한 시간쯤 뒤에 다시 해 주세요.", "GitHub rate limit reached. Try again in about an hour.")
        }
        if checking { return L("새 판을 확인하지 못했습니다. 네트워크를 확인해 주세요.", "Can't check for a new version. Check your network connection.") }
        switch error as? UpdateError {
        case .missingAsset: return L("릴리스에 설치 파일이나 검증 값이 없습니다. 릴리스 페이지에서 받아 주세요.", "The release has no installer or checksum. Download it from the release page.")
        case .badChecksum: return L("받은 파일의 SHA-256이 릴리스의 값과 다릅니다. 설치하지 않았습니다.", "The SHA-256 of the download does not match the release. Nothing was installed.")
        case .badSignature: return L("받은 앱의 서명이 릴리스의 값과 다릅니다. 설치하지 않았습니다.", "The signature of the download does not match the release. Nothing was installed.")
        case .badVersion: return L("받은 앱의 판 번호가 릴리스와 다릅니다. 설치하지 않았습니다.", "The version of the download does not match the release. Nothing was installed.")
        case .unzipFailed: return L("받은 파일을 풀지 못했습니다. 릴리스 페이지에서 받아 주세요.", "Can't unzip the download. Get it from the release page.")
        case .notWritable: return L("앱이 있는 폴더에 쓸 권한이 없습니다. 릴리스 페이지에서 받아 주세요.", "Can't write to the folder the app is in. Get it from the release page.")
        case .translocated: return L("앱을 Applications 폴더로 옮겨 다시 켠 뒤 업데이트해 주세요.", "Move the app to the Applications folder, open it again, then update.")
        case nil: return L("새 판을 받지 못했습니다. 네트워크를 확인해 주세요.", "Can't download the new version. Check your network connection.")
        }
    }
}
