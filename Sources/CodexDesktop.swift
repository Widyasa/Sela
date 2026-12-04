import CoreServices
import Darwin
import Foundation

@MainActor
final class CodexDesktopMonitor {
    private let root: URL
    private let onEvents: @MainActor ([HookEvent]) -> Void
    private var generation: UUID?
    private var stream: FSEventStreamRef?
    private var polling: Task<Void, Never>?
    private let deliveryQueue = DispatchQueue(label: "dev.widyasa.sela.codex-events", qos: .utility)

    init(codexHome: URL? = nil, onEvents: @escaping @MainActor ([HookEvent]) -> Void) {
        let configured = ProcessInfo.processInfo.environment["CODEX_HOME"].flatMap { $0.hasPrefix("/") ? $0 : nil }
        let home = configured.map { URL(filePath: $0, directoryHint: .isDirectory) }
            ?? URL.homeDirectory.appending(path: ".codex")
        root = (codexHome ?? home).resolvingSymlinksInPath()
        self.onEvents = onEvents
    }

    @discardableResult
    func start() -> Bool {
        if polling != nil { return true }
        let generation = UUID()
        self.generation = generation
        let reader = CodexDesktopSessions(directory: root.appending(path: "sessions")) { [weak self] events in
            Task { @MainActor in
                guard let self, self.generation == generation else { return }
                self.onEvents(events)
            }
        }
        // FSEvents delivers individual writes. A directory scan also catches dropped or coalesced notifications.
        polling = Task { [reader] in
            while !Task.isCancelled {
                await reader.scan()
                do { try await Task.sleep(for: .seconds(3), tolerance: .milliseconds(500)) }
                catch { return }
            }
        }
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
        let sessions = root.appending(path: "sessions")
        let watchPath = FileManager.default.fileExists(atPath: sessions.path) ? sessions.path : root.path
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagFileEvents)
        guard let candidate = FSEventStreamCreate(nil, Self.receive, &context, [watchPath] as CFArray,
                                                  FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.35, flags)
        else { return true }
        FSEventStreamSetDispatchQueue(candidate, deliveryQueue)
        if FSEventStreamStart(candidate) {
            stream = candidate
        } else {
            FSEventStreamInvalidate(candidate)
            FSEventStreamRelease(candidate)
        }
        return true
    }

    func stop() {
        generation = nil
        polling?.cancel()
        polling = nil
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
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
        struct Payload: Decodable {
            let type: String
            let turnID: String?

            enum CodingKeys: String, CodingKey {
                case type
                case turnID = "turn_id"
            }
        }
        let type: String
        let timestamp: String
        let payload: Payload
    }

    private struct Position {
        let session: String?
        let fileID: NSObject?
        var offset: UInt64 = 0
        var size: UInt64 = 0
        var modified: Date?
        var running: HookEvent?
    }

    private static let fileKeys: Set<URLResourceKey> = [
        .isRegularFileKey, .fileResourceIdentifierKey, .fileSizeKey, .contentModificationDateKey
    ]
    private let readSize: UInt64 = 512 * 1024
    private let directory: URL
    private let onEvents: @Sendable ([HookEvent]) -> Void
    private var positions: [String: Position] = [:]
    private let decoder = JSONDecoder()
    private let eventTag = Data("\"event_msg\"".utf8)
    private let lifecycleTags = ["\"task_started\"", "\"task_complete\"", "\"turn_aborted\""].map { Data($0.utf8) }

    init(directory: URL, onEvents: @escaping @Sendable ([HookEvent]) -> Void) {
        self.directory = URL(filePath: Self.canonicalPath(directory.path), directoryHint: .isDirectory)
        self.onEvents = onEvents
    }

    private static func canonicalPath(_ path: String) -> String {
        // Foundation can spell the same macOS temp volume as /var and /private/var.
        guard let resolved = realpath(path, nil) else { return path }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    func consume(paths: [String]) {
        let prefix = directory.path + "/"
        let candidates = Set(paths.compactMap { path -> String? in
            guard path.hasSuffix(".jsonl") else { return nil }
            if path.hasPrefix(prefix) { return path }
            let resolved = Self.canonicalPath(path)
            return resolved.hasPrefix(prefix) ? resolved : nil
        })
        publish(candidates.flatMap { read(URL(filePath: $0)) })
    }

    func scan() {
        guard let files = FileManager.default.enumerator(
            at: directory, includingPropertiesForKeys: Array(Self.fileKeys), options: .skipsHiddenFiles
        ) else { return }
        var events: [HookEvent] = []
        for case let file as URL in files where file.pathExtension == "jsonl" {
            events += read(file)
        }
        publish(events)
        for path in Array(positions.keys) where !FileManager.default.fileExists(atPath: path) {
            if let running = positions.removeValue(forKey: path)?.running {
                publish([HookEvent(provider: .codex, phase: .unknown, session: running.session, sentAt: .now, turnID: running.turnID)])
            }
        }
    }

    private func publish(_ events: [HookEvent]) {
        if !events.isEmpty { onEvents(events.sorted { $0.sentAt < $1.sentAt }) }
    }

    private func read(_ url: URL) -> [HookEvent] {
        guard url.lastPathComponent.hasPrefix("rollout-"),
              let values = try? url.resourceValues(forKeys: Self.fileKeys),
              values.isRegularFile == true, let size = values.fileSize, size > 0,
              let modified = values.contentModificationDate else { return [] }
        let path = url.path
        let fileSize = UInt64(size)
        let fileID = values.fileResourceIdentifier as? NSObject
        var position = positions[path]
        if let known = position {
            if known.fileID != fileID || fileSize < known.size || (fileSize == known.size && modified != known.modified) {
                position = nil
            } else if known.session == nil || fileSize == known.size {
                return []
            }
        }
        guard position != nil || Date.now.timeIntervalSince(modified) < 120,
              let stream = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? stream.close() }

        let initial = position == nil
        if initial {
            guard let header = try? stream.read(upToCount: 128 * 1024),
                  let metadataEnd = header.firstIndex(of: 10) else { return [] }
            let metadata = try? decoder.decode(Metadata.self, from: Data(header[..<metadataEnd]))
            let session = metadata.flatMap { meta in
                Self.isDesktop(meta) ? meta.payload.id.uuidString.lowercased() : nil
            }
            position = Position(session: session, fileID: fileID)
        }
        guard var position else { return [] }
        position.size = fileSize
        position.modified = modified
        guard let session = position.session else {
            positions[path] = position
            return []
        }

        do {
            let events: [HookEvent]
            if initial {
                (position.offset, events) = try recover(from: stream, size: fileSize, session: session)
            } else {
                (position.offset, events) = try readAppended(from: stream, offset: position.offset, size: fileSize, session: session)
            }
            for event in events {
                if event.phase == .running {
                    position.running = event
                } else if let running = position.running,
                          running.turnID == nil || event.turnID == nil || running.turnID == event.turnID {
                    position.running = nil
                }
            }
            positions[path] = position
            return events
        } catch {
            // Keep the committed offset so the next scan can retry after a transient read failure.
            return []
        }
    }

    private func recover(from stream: FileHandle, size: UInt64, session: String) throws -> (UInt64, [HookEvent]) {
        var end = size
        var committed: UInt64?
        var leading = Data()
        var recent: [HookEvent] = []
        let recentCutoff = Date.now.addingTimeInterval(-30)
        // Read back to the latest lifecycle event even when a single turn has generated megabytes of output.
        while end > 0 {
            let start = end - min(end, readSize)
            try stream.seek(toOffset: start)
            guard var chunk = try stream.read(upToCount: Int(end - start)), !chunk.isEmpty else { break }
            end = start
            if committed == nil {
                guard let newline = chunk.lastIndex(of: 10) else { continue }
                committed = start + UInt64(newline) + 1
                chunk = Data(chunk[..<newline])
            } else {
                chunk.append(leading)
            }
            let lines = chunk.split(separator: 10, omittingEmptySubsequences: false)
            leading = start > 0 ? Data(lines.first ?? Data()) : Data()
            let completeLines = lines.dropFirst(start > 0 ? 1 : 0)
            for line in completeLines.reversed() {
                guard let event = event(from: Data(line), session: session) else { continue }
                if event.sentAt < recentCutoff {
                    if event.phase == .running { recent.append(event) }
                    return (committed ?? 0, recent.reversed())
                }
                recent.append(event)
                if event.phase == .running { return (committed ?? 0, recent.reversed()) }
            }
        }
        return (committed ?? 0, recent.reversed())
    }

    private func readAppended(from stream: FileHandle, offset: UInt64, size: UInt64,
                              session: String) throws -> (UInt64, [HookEvent]) {
        try stream.seek(toOffset: offset)
        var cursor = offset
        var buffer = Data()
        var events: [HookEvent] = []
        while cursor < size,
              let chunk = try stream.read(upToCount: Int(min(readSize, size - cursor))), !chunk.isEmpty {
            cursor += UInt64(chunk.count)
            let lastNewline = chunk.lastIndex(of: 10).map { buffer.count + $0 }
            buffer.append(chunk)
            guard let lastNewline else { continue }
            for line in buffer[..<lastNewline].split(separator: 10) {
                if let event = event(from: Data(line), session: session) { events.append(event) }
            }
            buffer = Data(buffer[(lastNewline + 1)...])
        }
        return (cursor - UInt64(buffer.count), events)
    }

    private static func isDesktop(_ metadata: Metadata) -> Bool {
        guard metadata.type == "session_meta" else { return false }
        let originator = metadata.payload.originator.lowercased()
            .replacingOccurrences(of: " ", with: "_").replacingOccurrences(of: "-", with: "_")
        return ["codex_desktop", "codex_work_desktop"].contains(originator)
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
        return HookEvent(provider: .codex, phase: phase, session: session, sentAt: sentAt, turnID: record.payload.turnID)
    }
}
