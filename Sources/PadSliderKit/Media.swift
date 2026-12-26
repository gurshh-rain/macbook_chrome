import AppKit

/// A song or video, with its position at the time it was read.
public struct MediaItem {
    public var id: String
    public var name: String
    public var position: Double // seconds
    public var duration: Double // seconds
    public var subtitle = "" // artist or website
    public var artworkURL: URL?
    var player: MediaPlayer
}

public enum MediaFailure: Error, Equatable {
    case notRunning(String), notAllowed(String), nothingPlaying(String)
    case javaScriptOff(String), unsupportedSite, noAnswer(String)

    var message: String {
        switch self {
        case .notRunning(let app): return "\(app) isn’t open"
        case .notAllowed(let app): return "Allow control of \(app) in Privacy & Security → Automation"
        case .nothingPlaying(let app): return "Nothing to scrub in \(app)"
        case .javaScriptOff(let app): return "\(app) needs a setting turned on. See this app’s Settings."
        case .unsupportedSite: return "This site doesn’t allow scrubbing"
        case .noAnswer(let app): return "\(app) didn’t answer"
        }
    }
}

/// Apps whose playback position can be read and set through their own AppleScript
/// support. macOS asks the user once per app to allow it. Calls block, so keep them
/// off the main thread.
public struct MediaPlayer: Equatable {
    enum Kind { case spotify, chromium, safari, quickTime }
    let bundleID: String
    let name: String
    let kind: Kind

    public static let spotify = MediaPlayer(bundleID: "com.spotify.client", name: "Spotify", kind: .spotify)
    static let video = [
        MediaPlayer(bundleID: "com.google.Chrome", name: "Google Chrome", kind: .chromium),
        MediaPlayer(bundleID: "com.apple.Safari", name: "Safari", kind: .safari),
        MediaPlayer(bundleID: "com.apple.QuickTimePlayerX", name: "QuickTime Player", kind: .quickTime),
        MediaPlayer(bundleID: "com.microsoft.edgemac", name: "Microsoft Edge", kind: .chromium),
        MediaPlayer(bundleID: "com.brave.Browser", name: "Brave", kind: .chromium),
        MediaPlayer(bundleID: "com.vivaldi.Vivaldi", name: "Vivaldi", kind: .chromium),
    ]

    var isRunning: Bool {
        // Not NSRunningApplication.runningApplications(withBundleIdentifier:), which now and
        // then comes back empty for an open app when called twice in quick succession.
        NSWorkspace.shared.runningApplications.contains { $0.bundleIdentifier == bundleID }
    }

    /// The app in front if it can play video, otherwise every open one that can.
    static func videoCandidates() -> [MediaPlayer] {
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        if let player = video.first(where: { $0.bundleID == front }) { return [player] }
        return video.filter(\.isRunning)
    }

    static func firstItem(in players: [MediaPlayer]) -> Result<MediaItem, MediaFailure> {
        var failure = MediaFailure.nothingPlaying("any open browser")
        for player in players {
            switch player.current() {
            case .success(let item): return .success(item)
            case .failure(.nothingPlaying): continue
            case .failure(let f): failure = f
            }
        }
        return .failure(failure)
    }

    // MARK: Reading and seeking

    public func current() -> Result<MediaItem, MediaFailure> {
        guard isRunning else { return .failure(.notRunning(name)) }
        let output: String
        switch kind {
        case .spotify:
            output = """
                if player state is stopped then return ""
                set t to current track
                set art to ""
                try
                    set art to artwork url of t
                end try
                return (id of t) & linefeed & (round (player position * 1000)) & linefeed & (duration of t) & linefeed & (name of t) & linefeed & art & linefeed & (artist of t)
                """
        case .quickTime:
            output = """
                if (count of documents) is 0 then return ""
                set d to document 1
                return (name of d) & linefeed & (round ((current time of d) * 1000)) & linefeed & (round ((duration of d) * 1000)) & linefeed & (name of d)
                """
        case .chromium, .safari: output = runJavaScript
        }
        return run(output, [Self.readScript]).flatMap { text in
            if text == "unsupported" { return .failure(.unsupportedSite) }
            let parts = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            guard parts.count >= 4, let position = Double(parts[1]), let duration = Double(parts[2]), duration > 0
            else { return .failure(.nothingPlaying(name)) }
            var item = MediaItem(id: parts[0], name: parts[3], position: position / 1000,
                                 duration: duration / 1000, player: self)
            if parts.count > 5 {
                item.artworkURL = URL(string: parts[4])
                item.subtitle = parts[5]
            } else if let host = URL(string: item.id)?.host {
                item.subtitle = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
            }
            return .success(item)
        }
    }

    /// Does nothing if a different song or page is showing by now.
    static func seek(_ item: MediaItem, to seconds: Double) {
        // Stop just short of the end, so a full swipe doesn't skip to the next one.
        let ms = Int(min(max(0, seconds), max(0, item.duration - 1)) * 1000)
        let player = item.player
        switch player.kind {
        case .spotify:
            _ = player.run("if (id of current track) is (item 1 of argv) then set player position to ((item 2 of argv) as integer) / 1000",
                           [item.id, String(ms)])
        case .quickTime:
            _ = player.run("if (name of document 1) is (item 1 of argv) then set current time of document 1 to ((item 2 of argv) as integer) / 1000",
                           [item.id, String(ms)])
        case .chromium, .safari:
            _ = player.run(player.runJavaScript, [seekScript(id: item.id, milliseconds: ms)])
        }
    }

    /// Spotify only. Returns true if it is playing afterwards, nil if that failed.
    static func togglePlayback() -> Bool? {
        guard spotify.isRunning else { return nil }
        let result = spotify.run("""
            if player state is playing then
                pause
                return "paused"
            end if
            play
            return "playing"
            """, [])
        guard case .success(let state) = result else { return nil }
        return state == "playing"
    }

    /// Plays or pauses a video. Returns true if it is playing afterwards, nil if that failed
    /// or a different video is showing by now.
    static func togglePlayback(_ item: MediaItem) -> Bool? {
        let player = item.player
        let result: Result<String, MediaFailure>
        switch player.kind {
        case .spotify: return togglePlayback()
        case .quickTime:
            result = player.run("""
                if (name of document 1) is not (item 1 of argv) then return ""
                if playing of document 1 then
                    pause document 1
                    return "paused"
                end if
                play document 1
                return "playing"
                """, [item.id])
        case .chromium, .safari:
            result = player.run(player.runJavaScript, [toggleScript(id: item.id)])
        }
        guard case .success(let state) = result, state == "playing" || state == "paused" else { return nil }
        return state == "playing"
    }

    /// Spotify only. Returns the song it went back to, or nil if there was none.
    static func previousTrack(before item: MediaItem) -> MediaItem? {
        // Spotify restarts the song instead when it is more than 3 seconds in, so rewind first.
        let result = spotify.run("""
            if (id of current track) is not (item 1 of argv) then return "changed"
            set player position to 0
            previous track
            repeat 30 times
                if (id of current track) is not (item 1 of argv) then return "changed"
                delay 0.05
            end repeat
            return "same"
            """, [item.id])
        guard case .success("changed") = result, case .success(let new) = spotify.current() else { return nil }
        return new
    }

    // MARK: Browser scripts

    /// Picks the page's main video: a playing one if there is any, then the one
    /// last paused with a tap, then the largest.
    private static let findVideo = """
        const area = v => { const r = v.getBoundingClientRect(); return r.width * r.height; };
        const v = [...document.querySelectorAll('video')]
            .filter(v => isFinite(v.duration) && v.duration > 0)
            .sort((a, b) => (a.paused - b.paused) || ((b.padSliderPaused || 0) - (a.padSliderPaused || 0)) || (area(b) - area(a)))[0];
        """

    // Netflix's player crashes when its video is moved from outside.
    public static let readScript = """
        (() => { if (/(^|\\.)netflix\\.com$/.test(location.hostname)) return 'unsupported';
        \(findVideo)
        if (!v) return '';
        return [location.href, Math.round(v.currentTime * 1000), Math.round(v.duration * 1000),
                document.title.replace(/\\s+/g, ' ')].join('\\n'); })()
        """

    private static func quoted(_ text: String) -> String {
        (try? JSONEncoder().encode(text)).map { String(decoding: $0, as: UTF8.self) } ?? "''"
    }

    public static func toggleScript(id: String) -> String {
        """
        (() => { if (location.href !== \(quoted(id))) return '';
        \(findVideo)
        if (!v) return '';
        if (!v.paused) { v.pause(); v.padSliderPaused = Date.now(); return 'paused'; }
        const started = v.play();
        if (started) started.catch(() => {});
        return 'playing'; })()
        """
    }

    public static func seekScript(id: String, milliseconds: Int) -> String {
        return """
            (() => { if (location.href !== \(quoted(id))) return '';
            \(findVideo)
            if (v) v.currentTime = \(milliseconds) / 1000;
            return ''; })()
            """
    }

    private var runJavaScript: String {
        kind == .safari
            ? "if (count of windows) is 0 then return \"\"\nreturn do JavaScript (item 1 of argv) in current tab of front window"
            : "if (count of windows) is 0 then return \"\"\nreturn execute (active tab of front window) javascript (item 1 of argv)"
    }

    // MARK: osascript

    /// Runs in a helper process so a stuck player or permission prompt can be given up
    /// on; the in-process Apple event calls can block forever.
    private func run(_ body: String, _ arguments: [String]) -> Result<String, MediaFailure> {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", "on run argv\ntell application id \"\(bundleID)\"\n\(body)\nend tell\nend run"] + arguments
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        let done = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in done.signal() }
        guard (try? process.run()) != nil else { return .failure(.noAnswer(name)) }
        // Long enough to answer the permission prompt the first time.
        if done.wait(timeout: .now() + 20) == .timedOut {
            process.terminate()
            return .failure(.noAnswer(name))
        }
        let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        if process.terminationStatus == 0 { return .success(text.trimmingCharacters(in: .newlines)) }
        let error = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        if error.contains("-1743") { return .failure(.notAllowed(name)) }
        if error.contains("JavaScript") { return .failure(.javaScriptOff(name)) }
        return .failure(.nothingPlaying(name))
    }
}
