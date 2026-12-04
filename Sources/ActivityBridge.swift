import Darwin
import Foundation

enum AIProvider: String, CaseIterable, Codable {
    case cursor, codex, claude, chatgpt, claudeDesktop

    var title: String {
        switch self {
        case .cursor: "Cursor"
        case .codex: "Codex"
        case .claude: "Claude Code"
        case .chatgpt: "ChatGPT"
        case .claudeDesktop: "Claude"
        }
    }
}

enum AIPhase: String, Codable {
    case running, completed, cancelled, failed, unknown

    var label: String {
        switch self {
        case .running: "Running"
        case .completed: "Completed"
        case .cancelled: "Cancelled"
        case .failed: "Error"
        case .unknown: "Status unavailable"
        }
    }

    var symbol: String {
        switch self {
        case .running: "circle.dotted"
        case .completed: "checkmark"
        case .cancelled: "minus.circle"
        case .failed: "exclamationmark.circle"
        case .unknown: "questionmark.circle"
        }
    }
}

struct HookEvent: Codable {
    let provider: AIProvider
    let phase: AIPhase
    let session: String
    let sentAt: Date
    var turnID: String? = nil
}

enum ActivityBridge {
    static let directory = URL(fileURLWithPath: "/tmp/dev.widyasa.macnotch.\(getuid())", isDirectory: true)

    static func forward(_ arguments: [String]) -> Int32 {
        guard arguments.count == 2, let provider = AIProvider(rawValue: arguments[0]) else {
            FileHandle.standardError.write(Data("Usage: Sela hook <cursor|codex|claude> <event>\n".utf8))
            return 64
        }
        let input = FileHandle.standardInput.readDataToEndOfFile()
        let payload = (try? JSONSerialization.jsonObject(with: input)) as? [String: Any] ?? [:]
        guard let phase = phase(for: arguments[1], provider: provider, payload: payload) else { return 0 }
        let id = ["conversation_id", "session_id", "thread_id"]
            .compactMap { payload[$0] as? String }
            .first(where: { !$0.isEmpty }) ?? "default"
        guard FileManager.default.fileExists(atPath: directory.path) else { return 0 }
        let event = HookEvent(provider: provider, phase: phase, session: String(id.prefix(120)), sentAt: .now)
        let sequence = String(format: "%020llu", DispatchTime.now().uptimeNanoseconds)
        let path = directory.appendingPathComponent("\(sequence)-\(UUID().uuidString).json")
        do {
            try JSONEncoder().encode(event).write(to: path, options: .atomic)
            return 0
        } catch {
            FileHandle.standardError.write(Data("Sela could not send an activity event.\n".utf8))
            return 74
        }
    }

    private static func phase(for event: String, provider: AIProvider, payload: [String: Any]) -> AIPhase? {
        switch (provider, event) {
        case (.cursor, "beforeSubmitPrompt"), (.codex, "UserPromptSubmit"), (.claude, "UserPromptSubmit"):
            .running
        case (.cursor, "stop"):
            switch payload["status"] as? String {
            case "completed": .completed
            case "aborted": .cancelled
            case "error": .failed
            default: nil
            }
        case (.codex, "Stop"), (.claude, "Stop"):
            .completed
        case (.claude, "StopFailure"):
            .failed
        case (.codex, "Interrupt"), (.claude, "SessionEnd"), (.cursor, "sessionEnd"):
            .cancelled
        default:
            nil
        }
    }
}


@MainActor
final class ActivityInbox {
    private var source: DispatchSourceFileSystemObject?
    private let onEvent: (HookEvent) -> Void

    init(onEvent: @escaping (HookEvent) -> Void) {
        self.onEvent = onEvent
    }

    func start() {
        guard source == nil else { return }
        let directory = ActivityBridge.directory
        let result = mkdir(directory.path, 0o700)
        guard result == 0 || errno == EEXIST else { return }
        var details = stat()
        guard lstat(directory.path, &details) == 0,
              details.st_mode & S_IFMT == S_IFDIR,
              details.st_mode & 0o077 == 0,
              details.st_uid == getuid() else { return }
        let descriptor = open(directory.path, O_EVTONLY | O_NOFOLLOW)
        guard descriptor >= 0 else { return }
        let watcher = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor, eventMask: .write, queue: .main
        )
        watcher.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.drain() }
        }
        watcher.setCancelHandler { close(descriptor) }
        source = watcher
        watcher.resume()
        drain()
    }

    private func drain() {
        let files = try? FileManager.default.contentsOfDirectory(
            at: ActivityBridge.directory, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        )
        for file in (files ?? []).sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            guard file.pathExtension == "json",
                  let attributes = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  attributes.isRegularFile == true else { continue }
            defer { try? FileManager.default.removeItem(at: file) }
            guard (attributes.fileSize ?? Int.max) <= 4096,
                  let bytes = try? Data(contentsOf: file),
                  let event = try? JSONDecoder().decode(HookEvent.self, from: bytes),
                  event.session.count <= 120,
                  Date.now.timeIntervalSince(event.sentAt) < 30 else { continue }
            onEvent(event)
        }
    }
}

enum HookSetup {
    static let providers: [AIProvider] = [.cursor, .codex, .claude]
    private static let marker = " # macnotch.activity"

    static func install(for provider: AIProvider, executable: URL) throws {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let configuration: URL
        let events: [String]
        switch provider {
        case .cursor:
            configuration = home.appending(path: ".cursor/hooks.json")
            events = ["beforeSubmitPrompt", "stop", "sessionEnd"]
        case .codex:
            let environment = ProcessInfo.processInfo.environment["CODEX_HOME"].flatMap { $0.hasPrefix("/") ? $0 : nil }
            let codex = environment.map { URL(filePath: $0, directoryHint: .isDirectory) } ?? home.appending(path: ".codex")
            configuration = codex.appending(path: "hooks.json")
            events = ["UserPromptSubmit", "Stop", "Interrupt"]
        case .claude:
            configuration = home.appending(path: ".claude/settings.json")
            events = ["UserPromptSubmit", "Stop", "StopFailure", "SessionEnd"]
        default:
            throw CocoaError(.featureUnsupported)
        }
        let manager = FileManager.default
        let directory = configuration.deletingLastPathComponent()
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        let original: Data?
        do {
            original = try Data(contentsOf: configuration)
        } catch let failure as CocoaError where failure.code == .fileReadNoSuchFile {
            original = nil
        }
        let merged = try merging(original, executable: executable, provider: provider, events: events)
        if let original, original != merged {
            let backup = configuration.appendingPathExtension("macnotch-backup")
            if !manager.fileExists(atPath: backup.path) { try write(original, to: backup) }
        }
        if original != merged { try write(merged, to: configuration) }
    }

    static func merging(_ original: Data?, executable: URL, provider: AIProvider, events: [String]) throws -> Data {
        var root: [String: Any] = [:]
        if let original {
            guard let parsed = try JSONSerialization.jsonObject(with: original) as? [String: Any] else {
                throw CocoaError(.fileReadCorruptFile)
            }
            root = parsed
        }
        if let existing = root["hooks"], !(existing is [String: Any]) { throw CocoaError(.fileReadCorruptFile) }
        var hooks = root["hooks"] as? [String: Any] ?? [:]
        let path = "'" + executable.path.replacingOccurrences(of: "'", with: "'\\''") + "'"
        for event in events {
            let command = "\(path) hook \(provider.rawValue) \(event) || true" + marker
            if let handlers = hooks[event], !(handlers is [[String: Any]]) { throw CocoaError(.fileReadCorruptFile) }
            var entries = hooks[event] as? [[String: Any]] ?? []
            if provider == .cursor {
                entries.removeAll(where: isOwnHandler)
                entries.append(["command": command])
            } else {
                entries = entries.compactMap { entry in
                    guard let handlers = entry["hooks"] as? [[String: Any]] else { return entry }
                    let kept = handlers.filter { !isOwnHandler($0) }
                    if handlers.isEmpty == false && kept.isEmpty { return nil }
                    var remaining = entry
                    remaining["hooks"] = kept
                    return remaining
                }
                entries.append(["hooks": [["type": "command", "command": command]]])
            }
            hooks[event] = entries
        }
        if provider == .cursor, root["version"] == nil { root["version"] = 1 }
        root["hooks"] = hooks
        return try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }

    private static func isOwnHandler(_ handler: [String: Any]) -> Bool {
        (handler["command"] as? String)?.hasSuffix(marker) == true
    }

    private static func write(_ bytes: Data, to url: URL) throws {
        let manager = FileManager.default
        let temporary = url.deletingLastPathComponent().appending(path: ".macnotch-\(UUID())")
        guard manager.createFile(atPath: temporary.path, contents: bytes, attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteNoPermission)
        }
        defer { try? manager.removeItem(at: temporary) }
        guard rename(temporary.path, url.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
    }
}
