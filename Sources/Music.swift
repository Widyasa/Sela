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
    var imageURL: URL?
    let playing: Bool
    let position: Double
    let duration: Double
    let captured: Date
    var appleID: String? = nil
    var spotifyURI: String? = nil
    var favorited: Bool? = nil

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
        var needsRefresh = false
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
                if playbackState is stopped then return {false, "", "", "", 0, 0, "", ""}
                set songTrack to current track
                set songTitle to name of songTrack
                set songArtist to ""
                set songAlbum to ""
                set elapsedSeconds to 0
                set totalSeconds to 0
                set coverValue to ""
                set songURI to ""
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
                try
                    set songURI to id of songTrack
                end try
                return {(playbackState is playing), songTitle, songArtist, songAlbum, elapsedSeconds, totalSeconds, coverValue, songURI}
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
            position: response.atIndex(5)?.doubleValue ?? 0, duration: response.atIndex(6)?.doubleValue ?? 0, captured: .now,
            spotifyURI: Track.spotifyURI(from: response.atIndex(8)?.stringValue)
        )))
    }

    private func executeMusic(processID: pid_t, previousTrack: Track?) -> Result<Reading, Failure> {
        let target = NSAppleEventDescriptor(processIdentifier: processID)
        do {
            if let appleEventVerb { _ = try sendEvent("hook", appleEventVerb, target: target) }
            let state = try musicProperty("pPlS", target: target)?.enumCodeValue
            if state == fourCC("kPSS") { return .success(Reading(track: nil)) }
            guard let current = try musicProperty("pTrk", target: target),
                  current.descriptorType == fourCC("obj "),
                  let song = try musicTrack(current, target: target) else { return .success(Reading(track: nil)) }

            let sameTrack = previousTrack.map { song.matchesAppleTrack($0) } == true
            var image = sameTrack ? previousTrack?.artwork : nil
            if image == nil, let cover = objectSpecifier(
                want: "cArt", form: "indx", key: NSAppleEventDescriptor(int32: 1), of: current
            ) {
                image = Self.smallArtwork((try? musicProperty("pRaw", of: cover, target: target))?.data)
                    ?? Self.smallArtwork((try? musicProperty("pPCT", of: cover, target: target))?.data)
            }
            let position = (try? musicProperty("pPos", target: target))?.doubleValue ?? 0
            let latestState = try musicProperty("pPlS", target: target)?.enumCodeValue
            if latestState == fourCC("kPSS") { return .success(Reading(track: nil)) }
            guard let latest = try musicProperty("pTrk", target: target),
                  let latestSong = try musicTrack(latest, target: target), song.matchesAppleTrack(latestSong) else {
                return .success(Reading(track: nil, needsRefresh: true))
            }
            let playing = latestState == fourCC("kPSP")
            let muted = playing && (
                (try? musicProperty("pMut", target: target))?.booleanValue == true ||
                (try? musicProperty("pVol", target: target))?.int32Value == 0
            )
            return .success(Reading(track: Track(title: song.title, artist: song.artist, album: song.album,
                                                 artwork: image, imageURL: sameTrack ? previousTrack?.imageURL : nil,
                                                 playing: playing, position: max(0, position), duration: song.duration,
                                                 captured: .now, appleID: song.appleID, favorited: latestSong.favorited), muted: muted))
        } catch {
            let code = (error as NSError).code
            if code == -1728 { return .success(Reading(track: nil)) }
            return .failure(Failure(message: code == -1743
                ? "Allow Apple Music in System Settings → Privacy & Security → Automation."
                : "Apple Music did not return playback (Apple event \(code))."))
        }
    }

    private func musicTrack(_ reference: NSAppleEventDescriptor, target: NSAppleEventDescriptor) throws -> Track? {
        // Music resolves the reference to one track and returns its metadata in a single reply.
        guard let properties = try musicProperty("pALL", of: reference, target: target),
              let title = properties.forKeyword(fourCC("pnam"))?.stringValue, !title.isEmpty else { return nil }
        let id = properties.forKeyword(fourCC("pPIS"))?.stringValue
        return Track(title: title, artist: properties.forKeyword(fourCC("pArt"))?.stringValue ?? "",
                     album: properties.forKeyword(fourCC("pAlb"))?.stringValue ?? "", artwork: nil, imageURL: nil,
                     playing: false, position: 0, duration: max(0, properties.forKeyword(fourCC("pDur"))?.doubleValue ?? 0),
                     captured: .now, appleID: id.flatMap { $0.isEmpty ? nil : $0 },
                     favorited: properties.forKeyword(fourCC("pLov"))?.booleanValue)
    }

    func toggleAppleFavorite(expected track: Track, processID: pid_t) -> Result<Bool, Failure> {
        let target = NSAppleEventDescriptor(processIdentifier: processID)
        do {
            guard let current = try musicProperty("pTrk", target: target),
                  let song = try musicTrack(current, target: target), song.matchesAppleTrack(track),
                  let previous = try musicProperty("pLov", of: current, target: target)?.booleanValue,
                  let property = objectSpecifier(want: "prop", form: "prop",
                                                 key: NSAppleEventDescriptor(typeCode: fourCC("pLov")), of: current) else {
                return .failure(Failure(message: "The track changed or Apple Music did not expose its favorite state."))
            }
            _ = try sendEvent("core", "setd", target: target, directObject: property,
                              data: NSAppleEventDescriptor(boolean: !previous))
            guard let confirmed = try musicProperty("pLov", of: current, target: target)?.booleanValue,
                  confirmed != previous else {
                return .failure(Failure(message: "Apple Music did not confirm the favorite change."))
            }
            return .success(confirmed)
        } catch {
            return .failure(Failure(message: (error as NSError).code == -1743
                ? "Allow Apple Music in System Settings → Privacy & Security → Automation."
                : "Apple Music couldn’t update the favorite for this track."))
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
                           directObject: NSAppleEventDescriptor? = nil,
                           data: NSAppleEventDescriptor? = nil) throws -> NSAppleEventDescriptor? {
        let event = NSAppleEventDescriptor(eventClass: fourCC(eventClass), eventID: fourCC(eventID),
                                           targetDescriptor: target, returnID: -1, transactionID: 0)
        if let directObject { event.setParam(directObject, forKeyword: fourCC("----")) }
        if let data { event.setParam(data, forKeyword: fourCC("data")) }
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
    @Published private(set) var changingFavorite = false
    @Published private(set) var favoriteError: String?
    lazy var spotifyLikes = SpotifyLikes()
    var changed: (() -> Void)?
    private var pendingRefresh: Set<MusicProvider> = []
    private var pendingControl: [MusicProvider: MusicCommand] = [:]
    private var playbackRevision: [MusicProvider: UInt64] = [:]
    private var appleRetry: Task<Void, Never>?
    private var appleCoverTask: Task<Void, Never>?
    private var appleCoverRequest: UUID?
    private var appleCoverResults: [String: AppleMusicArtwork.Result] = [:]
    private var expectedAppleTrack: Track?
    private var appleRetriesRemaining = 0
    private var expectsApplePlayback = false
    private var cachedLyrics: [String: (lyrics: Lyrics?, expires: Date)] = [:]
    private var chrome: ChromeMusicBridge?
    private var manualProvider = false

    override init() {
        super.init()
        let center = DistributedNotificationCenter.default()
        center.addObserver(self, selector: #selector(playerChanged(_:)), name: Notification.Name("com.apple.Music.playerInfo"), object: nil)
        center.addObserver(self, selector: #selector(playerChanged(_:)), name: Notification.Name("com.spotify.client.PlaybackStateChanged"), object: nil)
        chrome = ChromeMusicBridge { [weak self] track in self?.replace(track, for: .youtube) }
        chrome?.start()
        Task { [weak self] in
            // Reconcile playback even when Music drops an update notification.
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(8), tolerance: .seconds(1)) } catch { return }
                guard let self else { return }
                if connected.contains(.apple), !loading.contains(.apple),
                   !NSRunningApplication.runningApplications(withBundleIdentifier: MusicProvider.apple.bundleID).isEmpty {
                    run(.read, provider: .apple)
                }
            }
        }
    }

    var track: Track? { tracks[provider] }
    var playingProvider: MusicProvider? {
        if track?.playing == true { return provider }
        return MusicProvider.allCases.first { tracks[$0]?.playing == true }
    }
    var playingTrack: Track? { playingProvider.flatMap { tracks[$0] } }

    func select(_ provider: MusicProvider) {
        self.provider = provider
        favoriteError = nil
        manualProvider = true
        if connected.contains(provider) { run(.read, provider: provider) }
    }

    func toggleAppleFavorite(_ track: Track) {
        guard connected.contains(.apple), !changingFavorite,
              let player = NSRunningApplication.runningApplications(withBundleIdentifier: MusicProvider.apple.bundleID).first else { return }
        changingFavorite = true
        favoriteError = nil
        let pid = player.processIdentifier
        Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                MusicCommand.read.toggleAppleFavorite(expected: track, processID: pid)
            }.value
            guard let self else { return }
            changingFavorite = false
            guard var current = tracks[.apple], current.matchesAppleTrack(track) else { return }
            switch result {
            case .success(let favorite):
                playbackRevision[.apple, default: 0] &+= 1
                current.favorited = favorite
                tracks[.apple] = current
                run(.read, provider: .apple, userInitiated: true)
            case .failure(let error):
                favoriteError = error.message
            }
        }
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
                if provider == .apple {
                    setApplePlaybackExpected(false)
                    expectedAppleTrack = nil
                }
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
            if command != .read { expectedAppleTrack = nil }
            if command == .play { setApplePlaybackExpected(true) }
            if command == .pause { setApplePlaybackExpected(false) }
            if command == .next || command == .previous { appleRetriesRemaining = 3 }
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
                if reading.needsRefresh {
                    _ = scheduleAppleRetry()
                    return
                }
                if let expected = expectedAppleTrack,
                   reading.track?.matchesAppleTrack(expected, allowMissingID: true) != true, scheduleAppleRetry() {
                    return
                }
                expectedAppleTrack = nil
                if expectsApplePlayback, reading.track?.playing != true {
                    if scheduleAppleRetry() { return }
                    errors[provider] = "Apple Music hasn’t started playback. Choose a playable track in Music."
                    expectsApplePlayback = false
                    replace(reading.track, for: provider)
                    return
                }
                expectsApplePlayback = false
                if let next = reading.track, next.artwork == nil {
                    if tracks[.apple]?.matchesAppleTrack(next, allowMissingID: true) != true {
                        // Tracks first discovered by a read may publish artwork after metadata.
                        appleRetriesRemaining = 3
                    }
                    _ = scheduleAppleRetry()
                } else {
                    setApplePlaybackExpected(false)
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

    func lyrics(for track: Track) async throws -> Lyrics? {
        let key = track.identity
        if let cached = cachedLyrics[key], cached.expires > .now { return cached.lyrics }
        let result = try await Lyrics.find(for: track)
        try Task.checkCancellation()
        if cachedLyrics.count >= 20 { cachedLyrics.removeAll(keepingCapacity: true) }
        cachedLyrics[key] = (result, .now.addingTimeInterval(result == nil ? 300 : 3600))
        return result
    }

    private func replace(_ next: Track?, for provider: MusicProvider) {
        let prior = tracks[provider]
        tracks[provider] = next
        if provider == .apple { updateAppleCover(previous: prior, current: next) }
        if next?.playing == true, track?.playing != true, !manualProvider { self.provider = provider }
        changed?()
    }

    private func updateAppleCover(previous: Track?, current: Track?) {
        if current?.matchesAppleTrack(previous, allowMissingID: true) != true || current?.artwork != nil {
            appleCoverTask?.cancel()
            appleCoverTask = nil
            appleCoverRequest = nil
        }
        guard let current, connected.contains(.apple), current.artwork == nil, current.imageURL == nil, appleCoverTask == nil,
              !current.artist.isEmpty, !current.album.isEmpty else { return }

        let key = current.identity
        if let cached = appleCoverResults[key], Date.now < cached.expires {
            tracks[.apple]?.imageURL = cached.url
            return
        }
        let request = UUID()
        appleCoverRequest = request
        appleCoverTask = Task { [weak self] in
            let url = try? await AppleMusicArtwork.find(for: current)
            guard let self, appleCoverRequest == request, !Task.isCancelled else { return }
            appleCoverTask = nil
            appleCoverRequest = nil
            if appleCoverResults.count >= 32 { appleCoverResults.removeAll(keepingCapacity: true) }
            appleCoverResults[key] = AppleMusicArtwork.Result(url: url, expires: .now.addingTimeInterval(url == nil ? 90 : 3600))
            guard current.matchesAppleTrack(tracks[.apple], allowMissingID: true), tracks[.apple]?.artwork == nil,
                  let url else { return }
            tracks[.apple]?.imageURL = url
            changed?()
        }
    }

    @objc private func playerChanged(_ notification: Notification) {
        let provider: MusicProvider = notification.name.rawValue.hasPrefix("com.spotify") ? .spotify : .apple
        guard provider == .apple || connected.contains(provider) else { return }
        if let fields = notification.userInfo,
           let state = (fields["Player State"] as? String)?.lowercased(),
           ["playing", "paused", "stopped"].contains(state) {
            playbackRevision[provider, default: 0] &+= 1
            let next = state == "stopped" ? nil : Track.fromPlayerInfo(
                fields, playing: state == "playing", previous: tracks[provider], apple: provider == .apple
            )
            if provider == .apple {
                setApplePlaybackExpected(state == "playing")
                if state == "paused" { appleRetriesRemaining = 3 }
                expectedAppleTrack = next
            }
            if state == "stopped" || next != nil { replace(next, for: provider) }
        }
        run(.read, provider: provider)
    }
}

extension Track {
    static func spotifyURI(from value: String?) -> String? {
        guard let value else { return nil }
        let prefix = "spotify:track:"
        let id = value.hasPrefix(prefix) ? String(value.dropFirst(prefix.count)) : value
        guard id.utf8.count == 22, id.utf8.allSatisfy({
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0)
        }) else { return nil }
        return prefix + id
    }

    func matchesAppleTrack(_ other: Track?, allowMissingID: Bool = false) -> Bool {
        guard let other, title == other.title, artist == other.artist, album == other.album else { return false }
        if appleID != other.appleID, !allowMissingID || (appleID != nil && other.appleID != nil) { return false }
        return duration <= 0 || other.duration <= 0 || abs(duration - other.duration) < 2
    }

    static func fromPlayerInfo(_ fields: [AnyHashable: Any], playing: Bool, previous: Track?, apple: Bool = false) -> Track? {
        let incomingTitle = (fields["Name"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        guard let title = incomingTitle ?? (!playing ? previous?.title : nil) else { return nil }
        let sameTitle = previous?.title == title
        let artist = fields["Artist"] as? String ?? (sameTitle ? previous?.artist ?? "" : "")
        let album = fields["Album"] as? String ?? (sameTitle ? previous?.album ?? "" : "")
        let id = (fields["PersistentID"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let spotifyURI = spotifyURI(from: fields["Track ID"] as? String)
        let duration = (fields["Total Time"] as? NSNumber).map { $0.doubleValue / 1000 }
        let now = Date.now
        let incoming = Track(title: title, artist: artist, album: album, artwork: nil, imageURL: nil,
                             playing: playing, position: 0, duration: duration ?? 0, captured: now, appleID: apple ? id : nil,
                             spotifyURI: apple ? nil : spotifyURI)
        guard let previous else { return incoming }
        let sameTrack = apple ? incoming.matchesAppleTrack(previous, allowMissingID: true) : incoming.identity == previous.identity
        guard sameTrack else { return incoming }
        return Track(title: title, artist: artist, album: album, artwork: previous.artwork, imageURL: previous.imageURL,
                     playing: playing, position: previous.position(at: now),
                     duration: duration ?? previous.duration, captured: now, appleID: apple ? id ?? previous.appleID : nil,
                     spotifyURI: apple ? nil : spotifyURI, favorited: apple ? previous.favorited : nil)
    }
}

enum AppleMusicArtwork {
    struct Result {
        let url: URL?
        let expires: Date
    }

    struct Song: Decodable {
        let trackName: String?
        let artistName: String?
        let collectionName: String?
        let trackTimeMillis: Int?
        let artworkUrl100: URL?
    }

    private struct Response: Decodable { let results: [Song] }

    static func find(for track: Track) async throws -> URL? {
        let region = Locale.current.region?.identifier ?? "US"
        if let artwork = try? await searchSongs(for: track, region: region) { return artwork }
        try Task.checkCancellation()
        return try await searchAlbums(for: track, region: region)
    }

    private static func searchSongs(for track: Track, region: String) async throws -> URL? {
        var endpoint = URLComponents()
        endpoint.scheme = "https"
        endpoint.host = "itunes.apple.com"
        endpoint.path = "/search"
        endpoint.queryItems = [
            URLQueryItem(name: "term", value: "\(track.title) \(track.artist)"),
            URLQueryItem(name: "media", value: "music"),
            URLQueryItem(name: "entity", value: "song"),
            URLQueryItem(name: "country", value: region),
            URLQueryItem(name: "limit", value: "25")
        ]
        guard let url = endpoint.url else { return nil }
        let data = try await fetch(url)
        return match(track, in: try JSONDecoder().decode(Response.self, from: data).results)
    }

    private static func searchAlbums(for track: Track, region: String) async throws -> URL? {
        // The public Apple Music catalog also contains releases missing from the iTunes search index.
        var endpoint = URLComponents()
        endpoint.scheme = "https"
        endpoint.host = "music.apple.com"
        endpoint.path = "/\(region.lowercased())/search"
        endpoint.queryItems = [
            URLQueryItem(name: "term", value: "\(track.album) \(track.artist)"),
            URLQueryItem(name: "l", value: "en")
        ]
        guard let url = endpoint.url else { return nil }
        let data = try await fetch(url)
        guard data.count <= 2_000_000, let page = String(data: data, encoding: .utf8) else { return nil }
        return try matchAlbum(track, in: page)
    }

    private static func fetch(_ url: URL) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 8))
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return data
    }

    static func matchAlbum(_ track: Track, in html: String) throws -> URL? {
        let album = normalized(track.album, album: true)
        let artist = normalized(track.artist)
        guard !album.isEmpty, !artist.isEmpty,
              let start = html.range(of: #"<script\b[^>]*\bid=["']serialized-server-data["'][^>]*>"#,
                                     options: [.regularExpression, .caseInsensitive]),
              let end = html.range(of: "</script>", options: .caseInsensitive, range: start.upperBound..<html.endIndex),
              let catalog = try JSONSerialization.jsonObject(with: Data(html[start.upperBound..<end.lowerBound].utf8))
                as? [String: Any],
              let pages = catalog["data"] as? [[String: Any]] else { return nil }

        var matches: Set<URL> = []
        for page in pages {
            let sections = (page["data"] as? [String: Any])?["sections"] as? [[String: Any]] ?? []
            for section in sections {
                for item in section["items"] as? [[String: Any]] ?? [] {
                    let descriptor = item["contentDescriptor"] as? [String: Any]
                    guard descriptor?["kind"] as? String == "album" else { continue }
                    let name = item["title"] as? String ?? linkTitles(item["titleLinks"]).first
                    let credit = (item["subtitle"] as? String)?.split(separator: "·", maxSplits: 1).last.map(String.init)
                    let artistNames = credit.map { [$0] } ?? linkTitles(item["subtitleLinks"])
                    guard normalized(name, album: true) == album, artistNames.map({ normalized($0) }).contains(artist),
                          let image = (item["artwork"] as? [String: Any])?["dictionary"] as? [String: Any],
                          let template = image["url"] as? String,
                          let url = URL(string: template.replacingOccurrences(of: "{w}", with: "180")
                            .replacingOccurrences(of: "{h}", with: "180").replacingOccurrences(of: "{f}", with: "jpg")),
                          isAppleArtwork(url) else { continue }
                    matches.insert(url)
                }
            }
        }
        // Multiple releases with different covers need a song-level match.
        return matches.count == 1 ? matches.first : nil
    }

    private static func linkTitles(_ value: Any?) -> [String] {
        (value as? [[String: Any]])?.compactMap { $0["title"] as? String } ?? []
    }

    static func match(_ track: Track, in songs: [Song]) -> URL? {
        let title = normalized(track.title)
        let artist = normalized(track.artist)
        let album = normalized(track.album, album: true)
        guard !title.isEmpty, !artist.isEmpty, !album.isEmpty else { return nil }

        return songs.lazy.compactMap { song -> URL? in
            guard normalized(song.trackName) == title, normalized(song.artistName) == artist,
                  normalized(song.collectionName, album: true) == album,
                  let artwork = song.artworkUrl100, isAppleArtwork(artwork) else { return nil }
            if track.duration > 0, let millis = song.trackTimeMillis, abs(Double(millis) / 1000 - track.duration) > 5 {
                return nil
            }
            return artwork
        }.first
    }

    private static func isAppleArtwork(_ url: URL) -> Bool {
        url.scheme == "https" && url.host?.hasSuffix(".mzstatic.com") == true
    }

    private static func normalized(_ value: String?, album: Bool = false) -> String {
        var name = (value ?? "").folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                                         locale: Locale(identifier: "en_US_POSIX"))
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        if album {
            for suffix in [" - single", " - ep"] where name.hasSuffix(suffix) {
                name = String(name.dropLast(suffix.count))
            }
        }
        return name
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

    struct Record: Decodable {
        let trackName: String
        let artistName: String
        let albumName: String?
        let duration: Double?
        let plainLyrics: String?
        let syncedLyrics: String?
    }

    static func find(for track: Track) async throws -> Lyrics? {
        let title = withoutFeaturing(track.title)
        guard !title.isEmpty, !track.artist.isEmpty else { return nil }
        var url = URLComponents()
        url.scheme = "https"
        url.host = "lrclib.net"
        url.path = "/api/search"
        url.queryItems = [URLQueryItem(name: "track_name", value: title), URLQueryItem(name: "artist_name", value: track.artist)]
        guard let endpoint = url.url else { return nil }
        var request = URLRequest(url: endpoint, timeoutInterval: 12)
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        request.setValue("Sela/\(version) (https://github.com/Widyasa/Sela)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            if http.statusCode == 404 { return nil }
            throw URLError(.badServerResponse)
        }
        return match(track, in: try JSONDecoder().decode([Record].self, from: data))
    }

    static func match(_ track: Track, in records: [Record]) -> Lyrics? {
        let title = normalized(withoutFeaturing(track.title))
        let artist = normalized(track.artist)
        let album = normalized(track.album)
        guard !title.isEmpty, !artist.isEmpty else { return nil }
        let matches = records.compactMap { record -> (lyrics: Lyrics, rank: Int, difference: Double)? in
            let credit = normalized(record.artistName)
            guard normalized(withoutFeaturing(record.trackName)) == title,
                  credit == artist || credit.hasPrefix(artist + ",") else { return nil }
            let difference = record.duration.map { track.duration > 0 ? abs($0 - track.duration) : 0 } ?? 0
            guard difference <= 6 else { return nil }
            let plain = record.plainLyrics?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let rows = parse(record.syncedLyrics ?? "")
            guard !plain.isEmpty || !rows.isEmpty else { return nil }
            let exactAlbum = !album.isEmpty && normalized(record.albumName ?? "") == album
            let rank = (rows.isEmpty ? 0 : 2) + (exactAlbum ? 1 : 0)
            return (Lyrics(plain: plain, rows: rows), rank, difference)
        }
        return matches.min {
            $0.rank == $1.rank ? $0.difference < $1.difference : $0.rank > $1.rank
        }?.lyrics
    }

    private static func withoutFeaturing(_ title: String) -> String {
        let range = title.range(of: #"(?i)\s+(?:[\(\[]\s*)?(?:feat\.?|ft\.?|featuring)\s+"#, options: .regularExpression)
        return (range.map { String(title[..<$0.lowerBound]) } ?? title).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func normalized(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                      locale: Locale(identifier: "en_US_POSIX"))
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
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
