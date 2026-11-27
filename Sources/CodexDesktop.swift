import CoreServices
import Foundation

@MainActor
final class CodexDesktopMonitor {
    private let root: URL
    private let reader: CodexDesktopSessions
    private var stream: FSEventStreamRef?
    private var fallback: Task<Void, Never>?
    private let deliveryQueue = DispatchQueue(label: "dev.widyasa.sela.codex-events", qos: .utility)

    init(codexHome: URL? = nil, onEvents: @escaping @Sendable ([HookEvent]) -> Void) {
        let configured = ProcessInfo.processInfo.environment["CODEX_HOME"].flatMap { $0.hasPrefix("/") ? $0 : nil }
        let home = configured.map { URL(filePath: $0, directoryHint: .isDirectory) }
            ?? URL.homeDirectory.appending(path: ".codex")
        root = (codexHome ?? home).resolvingSymlinksInPath()
        reader = CodexDesktopSessions(directory: root.appending(path: "sessions"), onEvents: onEvents)
    }

    @discardableResult
    func start() -> Bool {
        if stream != nil || fallback != nil { return true }
        guard FileManager.default.fileExists(atPath: root.path) else { return false }
        var context = FSEventStreamContext()
        context.info = Unmanaged.passUnretained(reader).toOpaque()
        context.retain = { pointer in
            guard let pointer else { return nil }
            _ = Unmanaged<CodexDesktopSessions>.fromOpaque(pointer).retain()
            return pointer
        }
        context.release = { pointer in
            guard let pointer else { return }
            Unmanaged<CodexDesktopSessions>.fromOpaque(pointer).release()
        }
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagFileEvents)
        guard let candidate = FSEventStreamCreate(nil, Self.receive, &context, [root.path] as CFArray,
                                                  FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.35, flags)
        else {
            startFallback()
            return true
        }
        FSEventStreamSetDispatchQueue(candidate, deliveryQueue)
        if FSEventStreamStart(candidate) {
            stream = candidate
            return true
        } else {
            FSEventStreamInvalidate(candidate)
            FSEventStreamRelease(candidate)
            startFallback()
            return true
        }
    }

    func stop() {
        fallback?.cancel()
        fallback = nil
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }

    private func startFallback() {
        fallback = Task { [reader] in
            while !Task.isCancelled {
                await reader.consumeRecent()
                do { try await Task.sleep(for: .seconds(2), tolerance: .milliseconds(500)) }
                catch { return }
            }
        }
    }

    nonisolated private static let receive: FSEventStreamCallback = { _, context, _, rawPaths, _, _ in
        guard let context else { return }
        let reader = Unmanaged<CodexDesktopSessions>.fromOpaque(context).takeUnretainedValue()
        let paths = unsafeBitCast(rawPaths, to: NSArray.self) as? [String] ?? []
        Task { await reader.consume(paths: paths) }
    }
}

actor CodexDesktopSessions {
    private struct Metadata: Decodable {
        struct Session: Decodable {
            let id: UUID
            let originator: String
            // Spawned agents identify their source with an object instead of a string.
            let source: String
        }
        let type: String
        let payload: Session
    }

    private struct Record: Decodable {
        struct Payload: Decodable { let type: String }
        let type: String
        let timestamp: String
        let payload: Payload
    }

    private struct Position {
        let session: String?
        var offset: UInt64 = 0
    }

    private let directory: URL
    private let onEvents: @Sendable ([HookEvent]) -> Void
    private var positions: [String: Position] = [:]
    private let decoder = JSONDecoder()
    private let eventTag = Data("\"event_msg\"".utf8)
    private let lifecycleTags = ["\"task_started\"", "\"task_complete\"", "\"turn_aborted\""].map { Data($0.utf8) }

    init(directory: URL, onEvents: @escaping @Sendable ([HookEvent]) -> Void) {
        self.directory = directory
        self.onEvents = onEvents
    }

    func consume(paths: [String]) {
        let candidates = Set(paths).filter {
            $0.hasPrefix(directory.path + "/") && $0.hasSuffix(".jsonl")
        }
        let events = candidates.flatMap { read(path: $0) }.sorted { $0.sentAt < $1.sentAt }
        if !events.isEmpty { onEvents(events) }
    }

    func consumeRecent() {
        let now = Date.now
        let calendar = Calendar(identifier: .gregorian)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy/MM/dd"
        let paths = [now, calendar.date(byAdding: .day, value: -1, to: now) ?? now].flatMap { day in
            let folder = directory.appending(path: formatter.string(from: day))
            let files = try? FileManager.default.contentsOfDirectory(at: folder,
                                                                     includingPropertiesForKeys: [.contentModificationDateKey],
                                                                     options: .skipsHiddenFiles)
            return (files ?? []).compactMap { file -> String? in
                guard let modified = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate,
                      now.timeIntervalSince(modified) < 15 else { return nil }
                return file.path
            }
        }
        consume(paths: paths)
    }

    private func read(path: String) -> [HookEvent] {
        let url = URL(filePath: path)
        guard url.lastPathComponent.hasPrefix("rollout-"),
              let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true, let size = values.fileSize, size > 0 else { return [] }
        let fileSize = UInt64(size)
        var position = positions[path]
        if let known = position, fileSize >= known.offset, known.session == nil || fileSize == known.offset { return [] }
        guard let stream = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? stream.close() }
        if let known = position, fileSize < known.offset { position = nil }
        if position == nil {
            guard let header = try? stream.read(upToCount: 128 * 1024),
                  let metadataEnd = header.firstIndex(of: 10) else { return [] }
            let metadata = try? decoder.decode(Metadata.self, from: Data(header[..<metadataEnd]))
            let session = metadata.flatMap { meta in
                Self.isDesktop(meta) ? meta.payload.id.uuidString.lowercased() : nil
            }
            position = Position(session: session)
        }
        guard var position else { return [] }
        defer { positions[path] = position }
        guard let session = position.session, fileSize > position.offset else { return [] }
        let start = max(position.offset, fileSize - min(fileSize, 512 * 1024))
        let startsMidRecord = start > position.offset
        guard (try? stream.seek(toOffset: start)) != nil,
              let data = try? stream.read(upToCount: Int(fileSize - start)),
              let lastNewline = data.lastIndex(of: 10) else { return [] }
        let initial = position.offset == 0
        position.offset = start + UInt64(lastNewline + 1)
        var lines = data[..<lastNewline].split(separator: 10, omittingEmptySubsequences: false)[...]
        if startsMidRecord { lines = lines.dropFirst() }
        let events = lines.compactMap { event(from: Data($0), session: session) }
        if initial {
            return events.filter { Date.now.timeIntervalSince($0.sentAt) < 8 }
        }
        return events
    }

    private static func isDesktop(_ metadata: Metadata) -> Bool {
        guard metadata.type == "session_meta" else { return false }
        return ["codex desktop", "codex_desktop", "codex_work_desktop"].contains(metadata.payload.originator.lowercased())
    }

    private func event(from line: Data, session: String) -> HookEvent? {
        guard line.range(of: eventTag) != nil,
              lifecycleTags.contains(where: { line.range(of: $0) != nil }),
              let record = try? decoder.decode(Record.self, from: line), record.type == "event_msg",
              let sentAt = (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(record.timestamp))
                ?? (try? Date.ISO8601FormatStyle().parse(record.timestamp)) else { return nil }
        let phase: AIPhase
        switch record.payload.type {
        case "task_started": phase = .running
        case "task_complete": phase = .completed
        case "turn_aborted": phase = .cancelled
        default: return nil
        }
        return HookEvent(provider: .codex, phase: phase, session: session, sentAt: sentAt)
    }
}
