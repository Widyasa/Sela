import AppKit
import Combine
import Darwin

enum AISection: String, CaseIterable {
    case activity = "Activity"
    case usage = "Usage"
}

struct UsageWindow: Decodable, Equatable, Sendable {
    let usedPercent: Double
    let windowDurationMins: Int?
    let resetsAt: TimeInterval?

    var remaining: Double { min(100, max(0, 100 - usedPercent)) }

    var label: String {
        guard let minutes = windowDurationMins, minutes > 0 else { return "Usage window" }
        if minutes.isMultiple(of: 1_440) { return "\(minutes / 1_440)-day limit" }
        if minutes.isMultiple(of: 60) { return "\(minutes / 60)-hour limit" }
        return "\(minutes)-minute limit"
    }

    var resetDate: Date? {
        resetsAt.flatMap { $0 > 0 ? Date(timeIntervalSince1970: $0) : nil }
    }
}

@MainActor
final class AIUsage: ObservableObject {
    @Published private(set) var windows: [UsageWindow] = []
    @Published private(set) var updatedAt: Date?
    @Published private(set) var message: String?
    @Published private(set) var loading = false

    func refreshIfNeeded() {
        if updatedAt.map({ Date.now.timeIntervalSince($0) < 120 }) != true { refresh() }
    }

    func refresh() {
        guard !loading else { return }
        guard let executable = codexExecutable() else {
            message = "Install ChatGPT for Mac or the Codex CLI to read usage."
            return
        }
        loading = true
        message = nil
        Task {
            let result = await Task.detached(priority: .utility) {
                Result { try CodexUsageClient.read(using: executable) }
            }.value
            loading = false
            switch result {
            case .success(let windows):
                self.windows = windows
                updatedAt = .now
                if windows.isEmpty { message = "Codex did not report a usage window for this account." }
            case .failure:
                message = windows.isEmpty
                    ? "Couldn’t read Codex usage. Check that Codex is signed in and online."
                    : "Refresh failed. Showing the last successful reading."
            }
        }
    }

    private func codexExecutable() -> URL? {
        let desktop = ["com.openai.codex", "com.openai.chatgpt", "com.openai.chat"]
            .compactMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }
            .map { $0.appending(path: "Contents/Resources/codex-cli/bin/codex") }
        let candidates = desktop + [
            .homeDirectory.appending(path: ".local/bin/codex"),
            URL(filePath: "/opt/homebrew/bin/codex"),
            URL(filePath: "/usr/local/bin/codex")
        ]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }
}

enum CodexUsageClient {
    enum Failure: Error { case unavailable, deadline }

    private struct Reply: Decodable {
        struct Limits: Decodable {
            let primary: UsageWindow?
            let secondary: UsageWindow?
        }
        struct Payload: Decodable {
            let rateLimits: Limits?
            let rateLimitsByLimitId: [String: Limits]?
        }
        let result: Payload
    }

    static func read(using executable: URL, timeout: Duration = .seconds(8)) throws -> [UsageWindow] {
        let process = Process()
        let input = Pipe()
        let output = Pipe()
        process.executableURL = executable
        process.arguments = ["app-server", "--listen", "stdio://"]
        process.currentDirectoryURL = .homeDirectory
        // Retain the input reader so an early server exit cannot raise SIGPIPE.
        process.standardInput = input.fileHandleForReading
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        defer {
            try? input.fileHandleForWriting.close()
            if process.isRunning { process.terminate() }
        }

        let deadline = ContinuousClock.now + timeout
        var buffer = Data()
        try input.fileHandleForWriting.write(contentsOf: Data("""
        {"id":1,"method":"initialize","params":{"clientInfo":{"name":"mac_notch","version":"1.0"}}}

        """.utf8))
        _ = try response(id: 1, from: output.fileHandleForReading, buffer: &buffer, deadline: deadline)
        try input.fileHandleForWriting.write(contentsOf: Data("""
        {"method":"initialized"}
        {"id":2,"method":"account/rateLimits/read"}

        """.utf8))
        let line = try response(id: 2, from: output.fileHandleForReading, buffer: &buffer, deadline: deadline)
        let result = try JSONDecoder().decode(Reply.self, from: line).result
        guard let limits = result.rateLimitsByLimitId?["codex"] ?? result.rateLimits else { return [] }
        return [limits.primary, limits.secondary].compactMap { $0 }
    }

    private static func response(id: Int, from stream: FileHandle, buffer: inout Data,
                                 deadline: ContinuousClock.Instant) throws -> Data {
        var chunk = [UInt8](repeating: 0, count: 4_096)
        while ContinuousClock.now < deadline {
            if let newline = buffer.firstIndex(of: 10) {
                let line = Data(buffer[..<newline])
                buffer.removeSubrange(...newline)
                guard let reply = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                      reply["id"] as? Int == id else { continue }
                guard reply["result"] != nil else { throw Failure.unavailable }
                return line
            }
            let remaining = ContinuousClock.now.duration(to: deadline).components
            let milliseconds = remaining.seconds * 1_000 + remaining.attoseconds / 1_000_000_000_000_000
            var descriptor = pollfd(fd: stream.fileDescriptor, events: Int16(POLLIN), revents: 0)
            let ready = poll(&descriptor, 1, Int32(clamping: max(1, milliseconds)))
            if ready == 0 { throw Failure.deadline }
            if ready < 0, errno == EINTR { continue }
            guard ready > 0 else { throw Failure.unavailable }
            let count = Darwin.read(stream.fileDescriptor, &chunk, chunk.count)
            if count < 0, errno == EINTR { continue }
            guard count > 0, buffer.count + count <= 512 * 1_024 else { throw Failure.unavailable }
            buffer.append(contentsOf: chunk.prefix(count))
        }
        throw Failure.deadline
    }
}
