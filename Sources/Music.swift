import AppKit
import Combine
import ImageIO

enum MusicProvider: String, CaseIterable, Codable, Sendable {
    case apple, spotify, youtube

    var title: String {
        switch self {
        case .apple: "Apple Music"
        case .spotify: "Spotify"
        case .youtube: "YouTube Music"
        }
    }

    var bundleID: String {
        switch self {
        case .apple: "com.apple.Music"
        case .spotify: "com.spotify.client"
        case .youtube: "com.google.Chrome"
        }
    }
}

struct Track: Codable, Equatable, Sendable {
    let title: String
    let artist: String
    let album: String
    let artwork: Data?
    let imageURL: URL?
    let playing: Bool
    let position: Double
    let duration: Double
    let captured: Date

    var identity: String { [title, artist, album].joined(separator: "|") }

    func position(at date: Date) -> Double {
        let current = position + (playing ? max(0, date.timeIntervalSince(captured)) : 0)
        return duration > 0 ? min(current, duration) : current
    }
}

enum MusicCommand: String, Codable, Sendable {
    case read, previous, toggle, next, play, pause

    struct Failure: Error, Sendable { let message: String }

    struct Reading: Sendable {
        let track: Track?
        var muted = false
    }

    var appleEventVerb: String? {
        switch self {
        case .read: nil
        case .previous: "Prev"
        case .toggle: "PlPs"
        case .next: "Next"
        case .play: "Play"
        case .pause: "Paus"
        }
    }

    func execute(on provider: MusicProvider, processID: pid_t, applicationURL: URL?,
                 previousTrack: Track?) -> Result<Reading, Failure> {
        guard provider != .youtube else { return .success(Reading(track: nil)) }
        if provider == .apple { return executeMusic(processID: processID, previousTrack: previousTrack) }
        let verb: String
        switch self {
        case .read: verb = ""
        case .previous: verb = "previous track"
        case .toggle: verb = "playpause"
        case .next: verb = "next track"
        case .play: verb = "play"
        case .pause: verb = "pause"
        }
        let target: String
        if let applicationURL {
            let path = applicationURL.path.replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
            target = "application \"\(path)\""
        } else {
            target = "application id \"\(provider.bundleID)\""
        }
        let script = NSAppleScript(source: """
        tell \(target)
            with timeout of 5 seconds
                \(verb)
                set playbackState to player state
                if playbackState is stopped then return {false, "", "", "", 0, 0, ""}
                set songTrack to current track
                set songTitle to name of songTrack
                set songArtist to ""
                set songAlbum to ""
                set elapsedSeconds to 0
                set totalSeconds to 0
                set coverValue to ""
                try
                    set songArtist to artist of songTrack
                end try
                try
                    set songAlbum to album of songTrack
                end try
                try
                    set elapsedSeconds to player position
                end try
                try
                    set totalSeconds to (duration of songTrack) / 1000
                end try
                try
                    set coverValue to artwork url of songTrack
                end try
                return {(playbackState is playing), songTitle, songArtist, songAlbum, elapsedSeconds, totalSeconds, coverValue}
            end timeout
        end tell
        """)
        var error: NSDictionary?
        guard let response = script?.executeAndReturnError(&error), error == nil else {
            let code = (error?[NSAppleScript.errorNumber] as? NSNumber)?.intValue
            let suffix = code.map { " (AppleScript \($0))" } ?? ""
            let message = code == -1743
                ? "Allow \(provider.title) in System Settings → Privacy & Security → Automation."
                : "\(provider.title) did not return playback\(suffix)."
            return .failure(Failure(message: message))
        }
        guard let title = response.atIndex(2)?.stringValue, !title.isEmpty else { return .success(Reading(track: nil)) }
        let cover = response.atIndex(7)
        return .success(Reading(track: Track(
            title: title, artist: response.atIndex(3)?.stringValue ?? "",
            album: response.atIndex(4)?.stringValue ?? "",
            artwork: nil,
            imageURL: cover?.stringValue.flatMap { URL(string: $0) },
            playing: response.atIndex(1)?.booleanValue ?? false,
            position: response.atIndex(5)?.doubleValue ?? 0, duration: response.atIndex(6)?.doubleValue ?? 0, captured: .now
        )))
    }

    private func executeMusic(processID: pid_t, previousTrack: Track?) -> Result<Reading, Failure> {
        let target = NSAppleEventDescriptor(processIdentifier: processID)
        do {
            if let appleEventVerb { _ = try sendEvent("hook", appleEventVerb, target: target) }
            let state = try musicProperty("pPlS", target: target)?.enumCodeValue
            if state == fourCC("kPSS") { return .success(Reading(track: nil)) }
            guard let current = objectSpecifier(want: "prop", form: "prop", key: NSAppleEventDescriptor(typeCode: fourCC("pTrk"))),
                  let title = try musicProperty("pnam", of: current, target: target)?.stringValue,
                  !title.isEmpty else { return .success(Reading(track: nil)) }
            let artist = (try? musicProperty("pArt", of: current, target: target))?.stringValue ?? ""
            let album = (try? musicProperty("pAlb", of: current, target: target))?.stringValue ?? ""
            let position = (try? musicProperty("pPos", target: target))?.doubleValue ?? 0
            let duration = (try? musicProperty("pDur", of: current, target: target))?.doubleValue ?? 0
            let sameTrack = previousTrack?.title == title && previousTrack?.artist == artist && previousTrack?.album == album
            var image = sameTrack ? previousTrack?.artwork : nil
            if image == nil, let cover = objectSpecifier(
                want: "cArt", form: "indx", key: NSAppleEventDescriptor(int32: 1), of: current
            ) {
                image = Self.smallArtwork((try? musicProperty("pRaw", of: cover, target: target))?.data)
                    ?? Self.smallArtwork((try? musicProperty("pPCT", of: cover, target: target))?.data)
            }
            let playing = state == fourCC("kPSP")
            let muted = playing && (
                (try? musicProperty("pMut", target: target))?.booleanValue == true ||
                (try? musicProperty("pVol", target: target))?.int32Value == 0
            )
            return .success(Reading(track: Track(title: title, artist: artist, album: album, artwork: image, imageURL: nil,
                                                 playing: playing, position: position, duration: duration, captured: .now),
                                    muted: muted))
        } catch {
            let code = (error as NSError).code
            if code == -1728 { return .success(Reading(track: nil)) }
            return .failure(Failure(message: code == -1743
                ? "Allow Apple Music in System Settings → Privacy & Security → Automation."
                : "Apple Music did not return playback (Apple event \(code))."))
        }
    }

    private func musicProperty(_ name: String, of container: NSAppleEventDescriptor? = nil,
                               target: NSAppleEventDescriptor) throws -> NSAppleEventDescriptor? {
        guard let object = objectSpecifier(want: "prop", form: "prop",
                                           key: NSAppleEventDescriptor(typeCode: fourCC(name)), of: container) else {
            throw CocoaError(.coderInvalidValue)
        }
        return try sendEvent("core", "getd", target: target, directObject: object)
    }

    private func objectSpecifier(want: String, form: String, key: NSAppleEventDescriptor,
                                 of container: NSAppleEventDescriptor? = nil) -> NSAppleEventDescriptor? {
        let value = NSAppleEventDescriptor.record()
        value.setDescriptor(NSAppleEventDescriptor(typeCode: fourCC(want)), forKeyword: fourCC("want"))
        value.setDescriptor(NSAppleEventDescriptor(enumCode: fourCC(form)), forKeyword: fourCC("form"))
        value.setDescriptor(key, forKeyword: fourCC("seld"))
        value.setDescriptor(container ?? .null(), forKeyword: fourCC("from"))
        return value.coerce(toDescriptorType: fourCC("obj "))
    }

    private func sendEvent(_ eventClass: String, _ eventID: String, target: NSAppleEventDescriptor,
                           directObject: NSAppleEventDescriptor? = nil) throws -> NSAppleEventDescriptor? {
        let event = NSAppleEventDescriptor(eventClass: fourCC(eventClass), eventID: fourCC(eventID),
                                           targetDescriptor: target, returnID: -1, transactionID: 0)
        if let directObject { event.setParam(directObject, forKeyword: fourCC("----")) }
        let reply = try event.sendEvent(options: .waitForReply, timeout: 3)
        if let code = reply.paramDescriptor(forKeyword: fourCC("errn"))?.int32Value, code != 0 {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(code))
        }
        return reply.paramDescriptor(forKeyword: fourCC("----"))
    }

    private func fourCC(_ text: String) -> UInt32 {
        text.utf8.reduce(0) { ($0 << 8) | UInt32($1) }
    }

    private static func smallArtwork(_ data: Data?) -> Data? {
        guard let data, data.count < 18_000_000,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: 180
              ] as CFDictionary) else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, "public.jpeg" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? output as Data : nil
    }
}

@MainActor
final class MusicLibrary: NSObject, ObservableObject {
    @Published var provider: MusicProvider = .apple
    @Published private(set) var tracks: [MusicProvider: Track] = [:]
    @Published private(set) var connected = Set(
        UserDefaults.standard.stringArray(forKey: "musicProviders")?.compactMap(MusicProvider.init(rawValue:)) ?? []
    )
    @Published private(set) var errors: [MusicProvider: String] = [:]
    @Published private(set) var loading: Set<MusicProvider> = []
    @Published private(set) var controlling: Set<MusicProvider> = []
    @Published private(set) var lyricsOpen = false
    @Published private(set) var lyrics: Lyrics?
    @Published private(set) var lyricsMessage: String?
    var changed: (() -> Void)?
    private var pendingRefresh: Set<MusicProvider> = []
    private var pendingControl: [MusicProvider: MusicCommand] = [:]
    private var playbackRevision: [MusicProvider: UInt64] = [:]
    private var appleRetry: Task<Void, Never>?
    private var appleRetriesRemaining = 0
    private var expectsApplePlayback = false
    private var lyricsTask: Task<Void, Never>?
    private var cachedLyrics: [String: Lyrics] = [:]
    private var chrome: ChromeMusicBridge?
    private var manualProvider = false

    override init() {
        super.init()
        let center = DistributedNotificationCenter.default()
        center.addObserver(self, selector: #selector(playerChanged(_:)), name: Notification.Name("com.apple.Music.playerInfo"), object: nil)
        center.addObserver(self, selector: #selector(playerChanged(_:)), name: Notification.Name("com.spotify.client.PlaybackStateChanged"), object: nil)
        chrome = ChromeMusicBridge { [weak self] track in self?.replace(track, for: .youtube) }
        chrome?.start()
    }

    var track: Track? { tracks[provider] }
    var playingTrack: Track? {
        if let track, track.playing { return track }
        return MusicProvider.allCases.compactMap { tracks[$0] }.first(where: \.playing)
    }

    func select(_ provider: MusicProvider) {
        if self.provider != provider { closeLyrics() }
        self.provider = provider
        manualProvider = true
        if connected.contains(provider) { run(.read, provider: provider) }
    }

    func enable(_ provider: MusicProvider) {
        if provider == .youtube {
            do {
                try ChromeMusicBridge.install()
                errors[.youtube] = nil
            } catch {
                errors[.youtube] = "Chrome host setup failed. \(error.localizedDescription)"
            }
            return
        }
        let applications = NSWorkspace.shared
        errors[provider] = nil
        connected.insert(provider)
        UserDefaults.standard.set(connected.map(\.rawValue).sorted(), forKey: "musicProviders")
        if applications.runningApplications.contains(where: { $0.bundleIdentifier == provider.bundleID }) {
            run(.read, provider: provider, userInitiated: true)
        } else {
            openPlayer(provider)
        }
    }

    func openPlayer(_ provider: MusicProvider) {
        if provider == .youtube {
            if let url = URL(string: "https://music.youtube.com"),
               let chrome = NSWorkspace.shared.urlForApplication(withBundleIdentifier: provider.bundleID) {
                NSWorkspace.shared.open([url], withApplicationAt: chrome, configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
            }
        } else if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: provider.bundleID) {
            NSWorkspace.shared.openApplication(at: app, configuration: .init())
        } else {
            errors[provider] = "Install \(provider.title) to connect playback."
        }
    }

    func run(_ command: MusicCommand, provider: MusicProvider, userInitiated: Bool = false) {
        if provider == .youtube {
            if command != .read {
                do { try ChromeMusicBridge.send(command) }
                catch { errors[.youtube] = "The Chrome music connection is unavailable." }
            }
            return
        }
        guard connected.contains(provider) else { return }
        if errors[provider]?.hasPrefix("Allow ") == true, !userInitiated { return }
        guard let runningApp = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == provider.bundleID }) else {
            if provider == .apple, command == .play, let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: provider.bundleID) {
                launchAppleMusic(at: app)
            } else {
                playbackRevision[provider, default: 0] &+= 1
                pendingControl[provider] = nil
                if provider == .apple { setApplePlaybackExpected(false) }
                replace(nil, for: provider)
            }
            return
        }
        run(command, provider: provider, processID: runningApp.processIdentifier)
    }

    private func launchAppleMusic(at url: URL) {
        guard !controlling.contains(.apple) else { return }
        controlling.insert(.apple)
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { [weak self] app, _ in
            let processID = app?.processIdentifier
            Task { @MainActor in
                guard let self else { return }
                if let processID {
                    self.run(.play, provider: .apple, processID: processID)
                } else {
                    self.controlling.remove(.apple)
                    self.errors[.apple] = "Couldn’t open Apple Music."
                }
            }
        }
    }

    private func run(_ command: MusicCommand, provider: MusicProvider, processID: pid_t) {
        guard !loading.contains(provider) else {
            if command == .read {
                pendingRefresh.insert(provider)
            } else {
                controlling.insert(provider)
                pendingControl[provider] = command
            }
            return
        }
        if command != .read { controlling.insert(provider) }
        if provider == .apple {
            if command == .play { setApplePlaybackExpected(true) }
            if command == .pause { setApplePlaybackExpected(false) }
        }
        loading.insert(provider)
        let previousTrack = tracks[provider]
        let revision = playbackRevision[provider, default: 0]
        let applicationURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: provider.bundleID)
        Task { [weak self] in
            let result = await Task.detached(priority: .utility) {
                command.execute(on: provider, processID: processID, applicationURL: applicationURL, previousTrack: previousTrack)
            }.value
            guard let self else { return }
            loading.remove(provider)
            if revision == playbackRevision[provider, default: 0] {
                apply(result, provider: provider)
            } else if case .failure(let failure) = result, failure.message.hasPrefix("Allow ") {
                errors[provider] = failure.message
            }
            if let next = pendingControl.removeValue(forKey: provider) {
                run(next, provider: provider, processID: processID)
            } else {
                controlling.remove(provider)
                if pendingRefresh.remove(provider) != nil { run(.read, provider: provider) }
            }
        }
    }

    private func apply(_ result: Result<MusicCommand.Reading, MusicCommand.Failure>, provider: MusicProvider) {
        switch result {
        case .success(let reading):
            if provider == .apple {
                if expectsApplePlayback, reading.track?.playing != true {
                    if scheduleAppleRetry() { return }
                    errors[provider] = "Apple Music hasn’t started playback. Choose a playable track in Music."
                    expectsApplePlayback = false
                    replace(reading.track, for: provider)
                    return
                }
                if reading.track?.playing == true {
                    expectsApplePlayback = false
                    if reading.track?.artwork == nil {
                        _ = scheduleAppleRetry()
                    } else {
                        setApplePlaybackExpected(false)
                    }
                }
            }
            errors[provider] = reading.muted ? "Apple Music is muted or its volume is at zero." : nil
            replace(reading.track, for: provider)
        case .failure(let failure):
            if provider == .apple, expectsApplePlayback, !failure.message.hasPrefix("Allow "), scheduleAppleRetry() { return }
            errors[provider] = failure.message
        }
    }

    private func setApplePlaybackExpected(_ expected: Bool) {
        appleRetry?.cancel()
        appleRetry = nil
        expectsApplePlayback = expected
        appleRetriesRemaining = expected ? 3 : 0
    }

    private func scheduleAppleRetry() -> Bool {
        if appleRetry != nil { return true }
        guard appleRetriesRemaining > 0 else { return false }
        appleRetriesRemaining -= 1
        let delay = 450 * (3 - appleRetriesRemaining)
        appleRetry = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
            guard let self else { return }
            appleRetry = nil
            run(.read, provider: .apple)
        }
        return true
    }

    func refresh() {
        if provider == .youtube { chrome?.loadSnapshot() }
        for provider in connected { run(.read, provider: provider) }
    }

    func openLyrics() {
        guard track != nil else { return }
        lyricsOpen = true
        lookupLyrics()
    }

    func closeLyrics() {
        guard lyricsOpen || lyrics != nil || lyricsMessage != nil else { return }
        lyricsTask?.cancel()
        lyricsOpen = false
        lyrics = nil
        lyricsMessage = nil
    }

    private func replace(_ next: Track?, for provider: MusicProvider) {
        let priorIdentity = tracks[provider]?.identity
        tracks[provider] = next
        if next?.playing == true, track?.playing != true, !manualProvider { self.provider = provider }
        if lyricsOpen, self.provider == provider, priorIdentity != next?.identity { lookupLyrics() }
        changed?()
    }

    private func lookupLyrics() {
        lyricsTask?.cancel()
        lyrics = nil
        guard let track else { lyricsMessage = "No song playing."; return }
        if let cached = cachedLyrics[track.identity] {
            lyrics = cached
            lyricsMessage = nil
            return
        }
        lyricsMessage = "Finding lyrics…"
        lyricsTask = Task { [weak self] in
            do {
                let found = try await Lyrics.find(for: track)
                guard !Task.isCancelled, let self else { return }
                if let found {
                    if cachedLyrics.count >= 20 { cachedLyrics.removeAll(keepingCapacity: true) }
                    cachedLyrics[track.identity] = found
                    lyrics = found
                }
                lyricsMessage = found == nil ? "Lyrics unavailable for this track." : nil
            } catch {
                guard !Task.isCancelled else { return }
                self?.lyricsMessage = "Could not load lyrics."
            }
        }
    }

    @objc private func playerChanged(_ notification: Notification) {
        let provider: MusicProvider = notification.name.rawValue.hasPrefix("com.spotify") ? .spotify : .apple
        guard provider == .apple || connected.contains(provider) else { return }
        if let fields = notification.userInfo,
           let state = (fields["Player State"] as? String)?.lowercased(),
           ["playing", "paused", "stopped"].contains(state) {
            playbackRevision[provider, default: 0] &+= 1
            if provider == .apple {
                setApplePlaybackExpected(state == "playing")
            }
            if state == "stopped" {
                replace(nil, for: provider)
            } else if let track = Track.fromPlayerInfo(fields, playing: state == "playing", previous: tracks[provider]) {
                replace(track, for: provider)
            }
        }
        run(.read, provider: provider)
    }
}

extension Track {
    static func fromPlayerInfo(_ fields: [AnyHashable: Any], playing: Bool, previous: Track?) -> Track? {
        let incomingTitle = (fields["Name"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        guard let title = incomingTitle ?? (!playing ? previous?.title : nil) else { return nil }
        let sameTitle = previous?.title == title
        let artist = fields["Artist"] as? String ?? (sameTitle ? previous?.artist ?? "" : "")
        let album = fields["Album"] as? String ?? (sameTitle ? previous?.album ?? "" : "")
        let sameTrack = sameTitle && previous?.artist == artist && previous?.album == album
        let duration = (fields["Total Time"] as? NSNumber).map { $0.doubleValue / 1000 }
        let now = Date.now
        return Track(title: title, artist: artist, album: album,
                     artwork: sameTrack ? previous?.artwork : nil, imageURL: sameTrack ? previous?.imageURL : nil,
                     playing: playing, position: sameTrack ? previous?.position(at: now) ?? 0 : 0,
                     duration: duration ?? (sameTrack ? previous?.duration ?? 0 : 0), captured: now)
    }
}

struct Lyrics: Sendable {
    struct Line: Identifiable, Sendable {
        let id: Int
        let seconds: Double
        let text: String
    }

    let plain: String
    let rows: [Line]

    private struct Response: Decodable {
        let plainLyrics: String?
        let syncedLyrics: String?
    }

    static func find(for track: Track) async throws -> Lyrics? {
        var url = URLComponents()
        url.scheme = "https"
        url.host = "lrclib.net"
        url.path = "/api/search"
        url.queryItems = [URLQueryItem(name: "track_name", value: track.title), URLQueryItem(name: "artist_name", value: track.artist)]
        guard let endpoint = url.url else { return nil }
        var request = URLRequest(url: endpoint, timeoutInterval: 12)
        request.setValue("Sela/0.3.0", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            if http.statusCode == 404 { return nil }
            throw URLError(.badServerResponse)
        }
        let matches = try JSONDecoder().decode([Response].self, from: data)
        guard let best = matches.first(where: { !($0.syncedLyrics ?? "").isEmpty || !($0.plainLyrics ?? "").isEmpty }) else { return nil }
        return Lyrics(plain: best.plainLyrics ?? "", rows: parse(best.syncedLyrics ?? ""))
    }

    static func parse(_ source: String) -> [Line] {
        source.components(separatedBy: .newlines).enumerated().compactMap { index, line in
            guard line.first == "[", let close = line.firstIndex(of: "]") else { return nil }
            let minutesAndSeconds = line[line.index(after: line.startIndex)..<close].split(separator: ":")
            guard minutesAndSeconds.count == 2, let minutes = Double(minutesAndSeconds[0]),
                  let seconds = Double(minutesAndSeconds[1]), minutes.isFinite, seconds.isFinite else { return nil }
            return Line(id: index, seconds: minutes * 60 + seconds, text: String(line[line.index(after: close)...]))
        }.sorted(by: { $0.seconds < $1.seconds })
    }
}
