import AppKit
import Darwin

@MainActor
final class ChromeMusicBridge {
    struct BrowserTrack: Codable {
        let title: String
        let artist: String
        let album: String
        let imageURL: URL?
        let playing: Bool
        let position: Double
        let duration: Double

        func local(captured: Date) -> Track? {
            guard !title.isEmpty, position.isFinite, duration.isFinite else { return nil }
            let host = imageURL?.host?.lowercased() ?? ""
            let imageHosts = ["ytimg.com", "ggpht.com", "googleusercontent.com"]
            let validImage = imageURL?.scheme == "https" && imageHosts.contains { host == $0 || host.hasSuffix("." + $0) }
            return Track(title: String(title.prefix(300)), artist: String(artist.prefix(300)), album: String(album.prefix(300)),
                         artwork: nil, imageURL: validImage ? imageURL : nil, playing: playing,
                         position: max(0, position), duration: max(0, duration), captured: captured)
        }
    }

    struct Message: Codable { let track: BrowserTrack? }

    struct Snapshot: Codable {
        let track: BrowserTrack?
        let hostPID: pid_t
        let captured: Date

        func currentTrack(hostIsAlive: (pid_t) -> Bool) -> Track? {
            guard hostPID > 0, hostIsAlive(hostPID),
                  captured <= .now else { return nil }
            return track?.local(captured: captured)
        }
    }

    private nonisolated static var folder: URL {
        URL(fileURLWithPath: "/tmp/dev.widyasa.macnotch.music.\(getuid())", isDirectory: true)
    }

    private nonisolated static var state: URL { folder.appending(path: "state.json") }
    private nonisolated static var command: URL { folder.appending(path: "command.json") }
    private var watcher: DispatchSourceFileSystemObject?
    private var mostRecentMessage: Data?
    private let onUpdate: (Track?) -> Void

    init(onUpdate: @escaping (Track?) -> Void) { self.onUpdate = onUpdate }

    func start() {
        guard watcher == nil, (try? Self.createFolder()) != nil else { return }
        let fd = open(Self.folder.path, O_EVTONLY | O_NOFOLLOW)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: .write, queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                self?.loadSnapshot()
            }
        }
        source.setCancelHandler { close(fd) }
        watcher = source
        source.resume()
        loadSnapshot()
    }

    func loadSnapshot() {
        guard let data = try? Data(contentsOf: Self.state),
              let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data) else { return }
        let track = snapshot.currentTrack { kill($0, 0) == 0 || errno == EPERM }
        if data != mostRecentMessage || track == nil {
            mostRecentMessage = data
            onUpdate(track)
        }
    }

    static func send(_ value: MusicCommand) throws {
        try createFolder()
        try JSONEncoder().encode(value).write(to: command, options: .atomic)
    }

    static var extensionFolder: URL? {
        Bundle.main.resourceURL?.appending(path: "ChromeMusic", directoryHint: .isDirectory)
    }

    static func install() throws {
        guard let extensionFolder, let executable = Bundle.main.executableURL,
              let id = try? String(contentsOf: extensionFolder.appending(path: "extension-id"), encoding: .utf8)
                .trimmingCharacters(in: .whitespacesAndNewlines) else { throw CocoaError(.fileNoSuchFile) }
        let target = URL.applicationSupportDirectory.appending(path: "Google/Chrome/NativeMessagingHosts", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        let manifest: [String: Any] = [
            "name": "dev.widyasa.macnotch.music", "description": "Sela YouTube Music playback",
            "type": "stdio", "path": executable.path, "allowed_origins": ["chrome-extension://\(id)/"]
        ]
        let manifestURL = target.appending(path: "dev.widyasa.macnotch.music.json")
        try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys]).write(to: manifestURL, options: .atomic)
        NSWorkspace.shared.activateFileViewerSelecting([extensionFolder])
    }

    nonisolated static func runHost() {
        guard (try? createFolder()) != nil else { return }
        let input = FileHandle.standardInput
        let output = FileHandle.standardOutput
        let fd = open(folder.path, O_EVTONLY | O_NOFOLLOW)
        guard fd >= 0 else { return }
        let observer = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: .write, queue: .global(qos: .utility))
        observer.setEventHandler {
            guard let metadata = try? command.resourceValues(forKeys: [.contentModificationDateKey]),
                  let date = metadata.contentModificationDate, Date.now.timeIntervalSince(date) < 4,
                  let payload = try? Data(contentsOf: command),
                  let value = try? JSONDecoder().decode(MusicCommand.self, from: payload) else { return }
            try? FileManager.default.removeItem(at: command)
            if let json = try? JSONSerialization.data(withJSONObject: ["action": value.rawValue]) {
                var count = UInt32(json.count).littleEndian
                let header = withUnsafeBytes(of: &count) { Data($0) }
                try? output.write(contentsOf: header + json)
            }
        }
        observer.setCancelHandler { close(fd) }
        observer.resume()
        defer {
            observer.cancel()
            if let bytes = try? Data(contentsOf: state),
               let snapshot = try? JSONDecoder().decode(Snapshot.self, from: bytes),
               snapshot.hostPID == getpid(),
               let empty = try? JSONEncoder().encode(Snapshot(track: nil, hostPID: getpid(), captured: .now)) {
                try? empty.write(to: state, options: .atomic)
            }
        }
        while let header = read(input, bytes: 4) {
            let count = header.withUnsafeBytes { Int(UInt32(littleEndian: $0.loadUnaligned(as: UInt32.self))) }
            guard (1...65_536).contains(count), let data = read(input, bytes: count) else { break }
            guard let message = try? JSONDecoder().decode(Message.self, from: data),
                  let validated = try? JSONEncoder().encode(Snapshot(track: message.track, hostPID: getpid(), captured: .now)) else { continue }
            try? validated.write(to: state, options: .atomic)
        }
    }

    private nonisolated static func read(_ handle: FileHandle, bytes: Int) -> Data? {
        var data = Data()
        while data.count < bytes {
            guard let chunk = try? handle.read(upToCount: bytes - data.count), !chunk.isEmpty else { return nil }
            data.append(chunk)
        }
        return data
    }

    private nonisolated static func createFolder() throws {
        let made = mkdir(folder.path, 0o700)
        if made != 0, errno != EEXIST { throw CocoaError(.fileWriteNoPermission) }
        var details = stat()
        guard lstat(folder.path, &details) == 0, details.st_mode & S_IFMT == S_IFDIR,
              details.st_mode & 0o077 == 0, details.st_uid == getuid() else {
            throw CocoaError(.fileWriteNoPermission)
        }
    }
}
