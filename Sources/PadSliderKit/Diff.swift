import AppKit

/// One screenful of a change: a few lines of one file.
public struct DiffStep: Equatable {
    public enum Kind { case same, added, removed }
    public struct Line: Equatable {
        public let kind: Kind
        public let text: String
    }
    public var file: String
    public var line: Int // where it starts in the new version
    public var isNew = false
    public var lines: [Line]

    /// The first line that changed, past the unchanged ones shown before it.
    public var changedLine: Int { max(1, line + lines.prefix { $0.kind == .same }.count) }
}

/// The uncommitted changes in the project Claude Code was last used in. Only ever reads.
/// Calls block, so keep them off the main thread.
public struct Diff: Equatable {
    public enum Failure: Error { case noProject, noAnswer }
    static let linesPerStep = 12
    private static let maxSteps = 400

    public var root: String
    public var project: String { (root as NSString).lastPathComponent }
    public var steps: [DiffStep]

    /// The step a slider value stands for.
    public static func index(_ value: Double, of count: Int) -> Int {
        max(0, min(count - 1, Int(value * Double(count))))
    }

    public static func load() -> Result<Diff, Failure> {
        for folder in claudeFolders() {
            guard let root = git(["rev-parse", "--show-toplevel"], in: folder)?.trimmingCharacters(in: .newlines),
                  !root.isEmpty else { continue }
            return load(root)
        }
        return .failure(.noProject)
    }

    public static func load(_ root: String) -> Result<Diff, Failure> {
        // Spelled out so that nobody's git settings change the format or run other programs.
        guard let changes = git(["-c", "core.quotePath=false", "diff", "HEAD", "--no-color", "--no-ext-diff", "--no-textconv",
                                 "--src-prefix=a/", "--dst-prefix=b/", "-M", "-U2"], in: root),
              let untracked = git(["ls-files", "--others", "--exclude-standard", "-z"], in: root)
        else { return .failure(.noAnswer) }
        let new = untracked.split(separator: "\0").prefix(50).flatMap { newFile(String($0), in: root) }
        return .success(Diff(root: root,
                             steps: Array((parse(changes) + new).prefix(maxSteps))))
    }

    public enum OpenProblem { case noEditor, fileGone, failed }

    /// Opens a step's file in VS Code at the line that changed. nil if that worked.
    public static func open(_ step: DiffStep, in root: String) -> OpenProblem? {
        let path = (root as NSString).appendingPathComponent(step.file)
        guard FileManager.default.fileExists(atPath: path) else { return .fileGone }
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.microsoft.VSCode") else { return .noEditor }
        // Its own command line tool, as VS Code asks for confirmation when sent a vscode:// link.
        let process = Process()
        process.executableURL = app.appendingPathComponent("Contents/Resources/app/bin/code")
        process.arguments = ["--goto", "\(path):\(step.changedLine)"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return .failed }
        process.waitUntilExit()
        return process.terminationStatus == 0 ? nil : .failed
    }

    // MARK: Finding the project

    /// Folders of the latest Claude Code sessions, newest first. A session's file has the
    /// folder on nearly every line; nothing else in it is used.
    private static func claudeFolders() -> [String] {
        let files = FileManager.default
        let base = files.homeDirectoryForCurrentUser.appendingPathComponent(".claude/projects")
        let projects = (try? files.contentsOfDirectory(at: base, includingPropertiesForKeys: nil)) ?? []
        let sessions = projects.flatMap {
            (try? files.contentsOfDirectory(at: $0, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        }.filter { $0.pathExtension == "jsonl" }.map {
            ($0, (try? $0.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast)
        }
        return sessions.sorted { $0.1 > $1.1 }.prefix(5).compactMap { folder(ofSession: $0.0) }
    }

    private static func folder(ofSession file: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        // The end of the file is enough, and sessions can be very long.
        let size = (try? handle.seekToEnd()) ?? 0
        try? handle.seek(toOffset: size > 1 << 20 ? size - 1 << 20 : 0)
        guard let data = try? handle.readToEnd() else { return nil }
        struct Entry: Decodable { let cwd: String }
        for line in data.split(separator: UInt8(ascii: "\n")).reversed() {
            if let entry = try? JSONDecoder().decode(Entry.self, from: line) { return entry.cwd }
        }
        return nil
    }

    // MARK: Reading changes

    public static func parse(_ text: String) -> [DiffStep] {
        var steps: [DiffStep] = []
        var file = "", isNew = false
        var lines: [DiffStep.Line] = [], start = 0
        var oldLeft = 0, newLeft = 0 // lines still to come in this hunk
        func flush() {
            steps += split(DiffStep(file: file, line: start, isNew: isNew, lines: lines))
            lines = []
        }
        for raw in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if oldLeft > 0 || newLeft > 0 {
                switch raw.first {
                case "+": newLeft -= 1; lines.append(.init(kind: .added, text: String(raw.dropFirst())))
                case "-": oldLeft -= 1; lines.append(.init(kind: .removed, text: String(raw.dropFirst())))
                case "\\": break // "\ No newline at end of file"
                default: oldLeft -= 1; newLeft -= 1; lines.append(.init(kind: .same, text: String(raw.dropFirst())))
                }
                if oldLeft <= 0, newLeft <= 0 { flush() }
            } else if raw.hasPrefix("diff --git ") {
                (file, isNew) = ("", false)
            } else if raw.hasPrefix("new file") {
                isNew = true
            } else if raw.hasPrefix("--- a/") || raw.hasPrefix("+++ b/") {
                file = String(raw.dropFirst(6)) // git ends names that have spaces with a tab
                if file.hasSuffix("\t") { file.removeLast() }
            } else if raw.hasPrefix("@@ ") {
                let parts = raw.split(separator: " ")
                guard parts.count > 2 else { continue }
                func range(_ s: Substring) -> (Int, Int) {
                    let n = s.dropFirst().split(separator: ",").map { Int($0) ?? 0 }
                    return (n.first ?? 0, n.count > 1 ? n[1] : 1)
                }
                oldLeft = range(parts[1]).1
                (start, newLeft) = range(parts[2])
            }
        }
        return steps
    }

    /// Long changes take several steps, so that every line can be seen.
    private static func split(_ step: DiffStep) -> [DiffStep] {
        var line = step.line
        return stride(from: 0, to: step.lines.count, by: linesPerStep).map { i in
            var part = step
            part.line = line
            part.lines = Array(step.lines[i..<min(i + linesPerStep, step.lines.count)])
            line += part.lines.filter { $0.kind != .removed }.count
            return part
        }
    }

    /// The beginning of a file git doesn't know yet. Empty for anything but small text files.
    private static func newFile(_ path: String, in root: String) -> [DiffStep] {
        let url = URL(fileURLWithPath: root).appendingPathComponent(path)
        guard let info = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
              info.isRegularFile == true, let size = info.fileSize, size > 0, size < 500_000,
              let text = try? String(contentsOf: url, encoding: .utf8), !text.contains("\0") else { return [] }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).prefix(2 * linesPerStep)
        return split(DiffStep(file: path, line: 1, isNew: true, lines: lines.map { .init(kind: .added, text: String($0)) }))
    }

    private static func git(_ arguments: [String], in folder: String) -> String? {
        let process = Process(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["-C", folder, "-c", "core.fsmonitor=false"] + arguments
        // Never take a lock that Claude's own git commands could trip over.
        process.environment = ProcessInfo.processInfo.environment.merging(["GIT_OPTIONAL_LOCKS": "0"]) { $1 }
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let timeout = DispatchWorkItem { process.terminate() }
        DispatchQueue.global().asyncAfter(deadline: .now() + 5, execute: timeout)
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        timeout.cancel()
        return process.terminationStatus == 0 ? String(decoding: data, as: UTF8.self) : nil
    }
}
