import AppKit
import CryptoKit

/// A published version, as GitHub describes it.
public struct Release: Equatable {
    public var version: String
    public var download: URL
    public var sha256: String?

    /// Reads GitHub's "latest release" answer. nil if it has no app to download from `source`.
    public init?(json: Data, source: String) {
        struct Answer: Decodable {
            struct Asset: Decodable { let name: String, browser_download_url: URL, digest: String? }
            let tag_name: String, assets: [Asset]
        }
        guard let answer = try? JSONDecoder().decode(Answer.self, from: json),
              let asset = answer.assets.first(where: { $0.name.hasPrefix("Chrome") && $0.name.hasSuffix(".zip") }),
              asset.browser_download_url.absoluteString.hasPrefix(source) else { return nil }
        version = answer.tag_name.hasPrefix("v") ? String(answer.tag_name.dropFirst()) : answer.tag_name
        download = asset.browser_download_url
        if let digest = asset.digest, digest.hasPrefix("sha256:") { sha256 = String(digest.dropFirst(7)) }
    }

    /// 1.10 is newer than 1.9, and 1.0.0 is the same as 1.0.
    public static func isNewer(_ a: String, than b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }, y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
            if l != r { return l > r }
        }
        return false
    }
}

/// Looks for new versions on GitHub and swaps this app for the new one.
public final class Updater: ObservableObject {
    public enum State: Equatable {
        case idle, checking, upToDate, available(Release), installing(Release), failed(String)
    }

    public static let repository = "gurshh-rain/macbook_chrome"
    static let releasesPage = URL(string: "https://github.com/\(repository)/releases/latest")!

    @Published public private(set) var state = State.idle
    /// Called when a check finds a new version.
    public var found: ((Release) -> Void)?
    private let feed: URL
    private let source: String
    private var timer: Timer?

    public init(feed: URL = URL(string: "https://api.github.com/repos/\(Updater.repository)/releases/latest")!,
                source: String = "https://github.com/\(Updater.repository)/releases/download/") {
        self.feed = feed
        self.source = source
    }

    public static var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
    }

    public var release: Release? {
        switch state {
        case .available(let r), .installing(let r): return r
        default: return nil
        }
    }

    /// Checks now and every few hours, for as long as `allowed` says so.
    func start(allowed: @escaping () -> Bool) {
        let look = { [weak self] in if allowed() { self?.check(quietly: true) } }
        look()
        timer = Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { _ in look() }
    }

    /// Quiet checks don't report that there is no connection.
    public func check(quietly: Bool = false) {
        switch state {
        case .checking, .installing: return
        case .available where quietly: break // keep offering it while looking again
        default: state = .checking
        }
        var request = URLRequest(url: feed, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        URLSession.shared.dataTask(with: request) { data, response, _ in
            let status = (response as? HTTPURLResponse)?.statusCode ?? 200
            DispatchQueue.main.async {
                if case .installing = self.state { return }
                if status == 404 { return self.state = .upToDate } // nothing published yet
                guard let data, status == 200 else {
                    if self.release == nil { self.state = quietly ? .idle : .failed("Couldn’t reach GitHub") }
                    return
                }
                guard let release = Release(json: data, source: self.source),
                      Release.isNewer(release.version, than: Self.version) else { return self.state = .upToDate }
                self.state = .available(release)
                self.found?(release)
            }
        }.resume()
    }

    /// Downloads the new version, puts it in this app's place and reopens it.
    public func install() {
        guard case .available(let release) = state else { return }
        state = .installing(release)
        URLSession.shared.downloadTask(with: release.download) { file, response, _ in
            // The file is deleted when this closure returns, so everything happens in here.
            let status = (response as? HTTPURLResponse)?.statusCode ?? 200
            let problem: String?
            if let file, status == 200 {
                do { try Self.replaceApp(with: file, release); problem = nil }
                catch { problem = (error as? Problem)?.text ?? error.localizedDescription }
            } else {
                problem = "The download didn’t finish"
            }
            DispatchQueue.main.async {
                if let problem { self.state = .failed(problem) } else { Self.reopen() }
            }
        }.resume()
    }

    private struct Problem: Error { let text: String }

    private static func replaceApp(with zip: URL, _ release: Release) throws {
        let files = FileManager.default
        let app = Bundle.main.bundleURL
        // macOS runs a freshly downloaded app from a read-only copy until it has been moved.
        guard app.pathExtension == "app", !app.path.contains("/AppTranslocation/"),
              files.isWritableFile(atPath: app.deletingLastPathComponent().path)
        else { throw Problem(text: "Move Chrome to Applications, open it from there and try again") }
        if let expected = release.sha256 {
            let actual = SHA256.hash(data: try Data(contentsOf: zip)).map { String(format: "%02x", $0) }.joined()
            guard actual == expected.lowercased() else { throw Problem(text: "The download was damaged") }
        }
        // On the same disk as the app, so the swap is a single step.
        let folder = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true)
        defer { try? files.removeItem(at: folder) }
        guard run("/usr/bin/ditto", ["-x", "-k", zip.path, folder.path]) else { throw Problem(text: "The download was damaged") }
        let new = folder.appendingPathComponent("Chrome.app")
        let info = NSDictionary(contentsOf: new.appendingPathComponent("Contents/Info.plist"))
        guard info?["CFBundleIdentifier"] as? String == Bundle.main.bundleIdentifier,
              info?["CFBundleShortVersionString"] as? String == release.version,
              run("/usr/bin/codesign", ["--verify", "--deep", "--strict", new.path])
        else { throw Problem(text: "The download isn’t a valid copy of this app") }
        // The old version is gone after this. If it fails, the old version is still in place.
        _ = try files.replaceItemAt(app, withItemAt: new, options: .usingNewMetadataOnly)
    }

    private static func reopen() {
        // Without a developer certificate, macOS sees each version as a different app: the old
        // Accessibility approval would look switched on in System Settings but not work.
        if let id = Bundle.main.bundleIdentifier { _ = run("/usr/bin/tccutil", ["reset", "Accessibility", id]) }
        UserDefaults.standard.set(true, forKey: "justUpdated")
        let helper = Process()
        helper.executableURL = URL(fileURLWithPath: "/bin/sh")
        helper.arguments = ["-c", "while kill -0 \"$1\" 2>/dev/null; do sleep 0.1; done; open \"$2\"", "sh",
                            String(ProcessInfo.processInfo.processIdentifier), Bundle.main.bundleURL.path]
        try? helper.run()
        NSApp.terminate(nil)
    }

    private static func run(_ tool: String, _ arguments: [String]) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }
}
