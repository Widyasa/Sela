import AppKit
import SwiftUI

private let panelInk = Color(red: 0.045, green: 0.047, blue: 0.056)
private let panelTint = Color(red: 0.66, green: 0.79, blue: 1)
private let doneTint = Color(red: 0.52, green: 0.86, blue: 0.68)

@MainActor
struct NotchView: View {
    @ObservedObject private var model: NotchModel
    @ObservedObject private var music: MusicLibrary
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(model: NotchModel) {
        self.model = model
        self.music = model.music
    }

    var body: some View {
        GeometryReader { geometry in
            let radius = min(24, 7 + max(0, geometry.size.height - model.topInset) / 5)
            let outline = UnevenRoundedRectangle(topLeadingRadius: 0, bottomLeadingRadius: radius,
                                                 bottomTrailingRadius: radius, topTrailingRadius: 0)
            ZStack {
                outline.fill(model.expanded ? panelInk : .black)
                ZStack {
                    if model.expanded {
                        expanded
                            .frame(width: model.expandedSize.width, height: model.expandedSize.height)
                            .overlay(alignment: .topTrailing) {
                                if let status = model.codexStatus {
                                    codexBadge(status)
                                        .frame(height: model.topInset)
                                        .padding(.trailing, 17)
                                }
                            }
                            .position(x: geometry.size.width / 2, y: model.expandedSize.height / 2)
                            .transition(.opacity)
                    } else {
                        compact
                            .position(x: geometry.size.width / 2, y: model.topInset / 2)
                            .transition(.opacity)
                    }
                }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: model.expanded)
            }
            .clipShape(outline)
            .contentShape(outline)
        }
        .environment(\.colorScheme, .dark)
        .onExitCommand { model.collapse() }
    }

    private var compact: some View {
        let layout = model.compactLayout
        return HStack(spacing: 0) {
            compactWing(showsStatus: layout.showsStatusOnLeft, width: layout.wingWidth)
            Color.clear.frame(width: layout.notchWidth).contentShape(Rectangle())
                .onTapGesture { model.expand() }
            compactWing(showsStatus: !layout.showsStatusOnLeft, width: layout.wingWidth)
        }
        .frame(height: model.topInset)
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func compactWing(showsStatus: Bool, width: CGFloat) -> some View {
        if width > 0 {
            Group {
                if showsStatus {
                    if model.compactPrimary == .ai, let status = model.codexStatus { codexBadge(status) }
                    else { compactStatus }
                } else if model.compactPrimary != .ai, let status = model.codexStatus {
                    codexBadge(status)
                } else {
                    Color.clear
                }
            }
            .frame(width: width)
        }
    }

    private func codexBadge(_ status: AIPhase) -> some View {
        let completed = status == .completed
        let title = completed ? "Codex done" : "Codex running"
        let tint = completed ? doneTint : panelTint
        return Button(action: model.openCodexActivity) {
            Label(title, systemImage: completed ? "checkmark.circle.fill" : "sparkle")
                .font(.system(size: 10, weight: .semibold))
                .lineLimit(1)
                .foregroundStyle(tint)
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .background(tint.opacity(0.14), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .help("Open Codex activity")
    }

    private var compactStatus: some View {
        Group {
            switch model.compactPrimary {
            case .clock:
                if let clock = model.clock {
                    if clock.pausedSeconds != nil {
                        Label(clock.remaining(at: .now), systemImage: "pause.fill")
                    } else {
                        TimelineView(.periodic(from: .now, by: 1)) {
                            Label(clock.remaining(at: $0.date), systemImage: "timer").monospacedDigit()
                        }
                    }
                }
            case .ai:
                if model.completion != nil {
                    Label("Done", systemImage: "checkmark.circle.fill").foregroundStyle(doneTint)
                } else {
                    Label(model.activities.first(where: { $0.phase == .running })?.provider.title ?? "AI",
                          systemImage: "sparkle")
                }
            case .music:
                if let track = music.playingTrack {
                    HStack(spacing: 5) {
                        TrackArtwork(track: track, size: 20, radius: 4)
                        Text(track.title).lineLimit(1).truncationMode(.tail)
                    }
                    .help(track.title)
                }
            default:
                EmptyView()
            }
        }
        .labelStyle(.titleAndIcon)
        .font(.system(size: 10, weight: .semibold))
        .foregroundStyle(panelTint)
        .padding(.horizontal, 9)
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .onTapGesture { model.expand() }
    }

    private var expanded: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 4) {
                ViewThatFits(in: .horizontal) {
                    tabButtons(iconOnly: false).fixedSize(horizontal: true, vertical: false)
                    tabButtons(iconOnly: true)
                }
                Spacer(minLength: 1)
                Button {
                    model.showSettings.toggle()
                } label: {
                    Image(systemName: "gearshape").frame(width: 26, height: 26)
                        .foregroundStyle(model.showSettings ? panelTint : .white.opacity(0.65))
                }
                .buttonStyle(.plain).help("Settings")
                Button {
                    model.collapse()
                } label: {
                    Image(systemName: "chevron.up").font(.system(size: 11, weight: .semibold)).frame(width: 22, height: 26)
                        .foregroundStyle(.white.opacity(0.6))
                }
                .buttonStyle(.plain).help("Collapse")
            }
            .padding(4)
            .background(.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))

            Group {
                if model.showSettings {
                    settings
                } else {
                    switch model.tab {
                    case .dashboard:
                        DashboardPane(music: music, calendar: model.calendar, history: model.clipboard,
                                      enabledTabs: model.enabledTabs, choose: model.choose)
                    case .music: MusicPane(library: music)
                    case .calendar: CalendarPane(calendar: model.calendar)
                    case .clock: timer
                    case .ai: ai
                    case .clipboard: ClipboardPane(history: model.clipboard)
                    case .files: ShelfPane(shelf: model.shelf, hovering: model.draggingFiles)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(.top, model.topInset + 7)
        .padding(.horizontal, 17)
        .padding(.bottom, 16)
    }

    private func tabButtons(iconOnly: Bool) -> some View {
        HStack(spacing: 4) {
            ForEach(model.tabs, id: \.self) { feature in
                Button {
                    model.showSettings = false
                    model.choose(feature)
                } label: {
                    let selected = model.tab == feature && !model.showSettings
                    HStack(spacing: 4) {
                        Image(systemName: feature.symbol)
                        if !iconOnly { Text(feature.title) }
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)
                    .padding(.horizontal, 9).frame(height: 30)
                    .foregroundStyle(selected ? .white : .white.opacity(0.56))
                    .background(selected ? Color.white.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(feature.title)
                .help(feature.title)
            }
        }
    }

    private var timer: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Clock", systemImage: "timer").font(.headline).foregroundStyle(panelTint)
            HStack(alignment: .center, spacing: 18) {
                if let clock = model.clock {
                    VStack(alignment: .leading, spacing: 6) {
                        Group {
                            if clock.pausedSeconds != nil {
                                Label(clock.remaining(at: .now), systemImage: "pause")
                            } else {
                                TimelineView(.periodic(from: .now, by: 1)) {
                                    Text(clock.remaining(at: $0.date))
                                }
                            }
                        }
                        .font(.system(size: 44, weight: .medium, design: .rounded)).monospacedDigit()
                        HStack {
                            Button(clock.pausedSeconds == nil ? "Pause" : "Resume") {
                                model.controlClockTimer(clock.pausedSeconds == nil ? .pause : .resume)
                            }
                            Button("Stop") { model.controlClockTimer(.stop) }
                        }
                        .disabled(!model.accessibilityGranted || model.clockControlPending || model.clockStarting)
                    }
                } else {
                    Text("No active timer").font(.title3.weight(.semibold))
                }
                Spacer()
                VStack(alignment: .leading, spacing: 5) {
                    Text("New timer").font(.callout.weight(.semibold))
                    HStack {
                        TextField("M:SS", text: $model.timerDuration)
                            .frame(width: 88)
                            .monospacedDigit()
                            .accessibilityLabel("Timer duration in minutes and seconds")
                            .onSubmit(startEnteredTimer)
                        Button("Start in Clock", action: startEnteredTimer)
                            .disabled(model.clockStarting || model.clockControlPending ||
                                      ClockTimerShortcut.seconds(in: model.timerDuration) == nil)
                    }
                    Text("M:SS or H:MM:SS").font(.caption).foregroundStyle(.secondary)
                }
            }
            if let message = model.clockControlMessage {
                Text(message).font(.callout).foregroundStyle(.secondary)
            } else if model.clockControlPending {
                Text("Updating timer in Clock…").font(.callout).foregroundStyle(.secondary)
            } else if let message = model.clockMessage {
                HStack {
                    Text(message).font(.callout).foregroundStyle(.secondary)
                    Button("Open Shortcuts", action: model.openShortcuts)
                }
            } else if model.clockStarting {
                Text("Starting timer in Clock…").font(.callout).foregroundStyle(.secondary)
            } else if !model.accessibilityGranted {
                Text("Allow Accessibility to sync and control timers from Clock or Siri.").font(.callout).foregroundStyle(.secondary)
            } else if model.clockIsEstimated {
                Text("Estimated countdown. Open Clock to check the timer.").font(.callout).foregroundStyle(.secondary)
            }
            HStack {
                Button("Open Clock", action: model.openClock)
                if model.accessibilityGranted {
                    Button("Refresh", action: model.refresh)
                } else {
                    Button("Allow Accessibility", action: model.requestAccessibility)
                }
            }
        }
        .panelCard()
    }

    private func startEnteredTimer() {
        guard let seconds = ClockTimerShortcut.seconds(in: model.timerDuration) else { return }
        model.startClockTimer(seconds: seconds)
    }

    private var ai: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("AI view", selection: $model.aiSection) {
                ForEach(AISection.allCases, id: \.self) { section in
                    Text(section.rawValue).tag(section)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            if model.aiSection == .usage {
                AIUsagePane(usage: model.aiUsage)
            } else {
                aiActivity
            }
        }
        .panelCard()
    }

    private var aiActivity: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("AI activity").font(.headline)
                Spacer()
                if model.activities.contains(where: { $0.phase != .running }) {
                    Button("Clear finished", action: model.clearActivityMarks)
                }
            }
            chatGPTDesktop
            HStack {
                Menu("Set up agent hooks…") {
                    ForEach(HookSetup.providers, id: \.self) { provider in
                        Button("Add \(provider.title) hooks") { model.installHook(provider) }
                    }
                }
                .menuStyle(.borderlessButton).fixedSize()
                if !model.accessibilityGranted, !model.chatGPTEnabled {
                    Button("Allow Desktop Access", action: model.requestAccessibility)
                }
                if let message = model.hookMessage {
                    Text(message).font(.caption).foregroundStyle(.secondary)
                }
            }
            if model.activities.isEmpty {
                Text("Waiting for activity")
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                ScrollView {
                    LazyVStack(spacing: 5) {
                        ForEach(model.activities) { activity in
                            HStack(spacing: 9) {
                                Image(systemName: activity.phase.symbol).foregroundStyle(activity.phase == .completed ? doneTint : panelTint)
                                Text(activity.provider.title).fontWeight(.medium)
                                Spacer()
                                Text(activity.phase.label).foregroundStyle(.secondary)
                            }
                            .font(.callout).padding(8)
                            .background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 7))
                        }
                    }
                }
            }
        }
    }

    private var chatGPTDesktop: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Label("ChatGPT Chat", systemImage: "macwindow").font(.callout.weight(.semibold))
                Text(chatGPTConnectionMessage).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if !model.chatGPTEnabled {
                Button("Connect ChatGPT", action: model.connectChatGPT)
            } else {
                switch model.chatGPTConnection {
                case .permissionRequired:
                    Button("Open Accessibility Settings", action: model.openAccessibilitySettings)
                    Button("Check again", action: model.connectChatGPT)
                case .appClosed:
                    Button("Open ChatGPT", action: model.openChatGPT)
                case .lookingForComposer, .monitoring:
                    Button("Disconnect", action: model.disconnectChatGPT)
                }
            }
        }
        .padding(8)
        .background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 7))
    }

    private var chatGPTConnectionMessage: String {
        guard model.chatGPTEnabled else { return "Codex and Work are detected automatically. Connect to also track Chat." }
        switch model.chatGPTConnection {
        case .permissionRequired: return "Allow Sela in Accessibility, then check again."
        case .appClosed: return "Open the ChatGPT Mac app to continue."
        case .lookingForComposer: return "ChatGPT is open. Open a chat to finish connecting."
        case .monitoring: return "Connected. Watching for activity in ChatGPT Chat."
        }
    }

    private var settings: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                LoginItemSetting(item: model.loginItem)
                Toggle("Show over fullscreen apps", isOn: $model.showInFullscreen)
                Toggle("Activity icons on the left", isOn: $model.iconsOnLeft)
                Divider()
                ForEach(model.tabOrder, id: \.self) { feature in
                    HStack {
                        Toggle(isOn: Binding(get: { model.enabledTabs.contains(feature) },
                                             set: { model.setTab(feature, enabled: $0) })) {
                            Label(feature.title, systemImage: feature.symbol)
                        }
                        .disabled(model.enabledTabs.count == 1 && model.enabledTabs.contains(feature))
                        Spacer()
                        Button { model.moveTab(feature, -1) } label: { Image(systemName: "chevron.up") }
                            .disabled(model.tabOrder.first == feature)
                            .help("Move \(feature.title) earlier")
                        Button { model.moveTab(feature, 1) } label: { Image(systemName: "chevron.down") }
                            .disabled(model.tabOrder.last == feature)
                            .help("Move \(feature.title) later")
                    }
                }
            }
            .font(.callout)
        }
        .panelCard()
    }
}

private struct LoginItemSetting: View {
    @ObservedObject var item: LoginItem

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Toggle("Open at Login", isOn: Binding(get: { item.requested }, set: item.setEnabled))
            if item.requiresApproval || item.message != nil {
                Text(item.message ?? "Allow Sela in macOS Login Items to finish setup.")
                    .font(.caption).foregroundStyle(.secondary)
                Button("Open Login Items…", action: item.openSystemSettings)
            }
        }
        .onAppear(perform: item.refresh)
    }
}

private struct AIUsagePane: View {
    @ObservedObject var usage: AIUsage

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("Codex usage").font(.headline)
                Spacer()
                if usage.loading { ProgressView().controlSize(.small) }
                Button("Refresh", action: usage.refresh).disabled(usage.loading)
            }
            ForEach(Array(usage.windows.enumerated()), id: \.offset) { _, window in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(window.label).font(.callout)
                        Spacer()
                        Text("\(Int(window.remaining.rounded()))% remaining")
                            .font(.callout.weight(.semibold)).monospacedDigit()
                    }
                    ProgressView(value: window.remaining, total: 100).tint(panelTint)
                    if let reset = window.resetDate {
                        Text("Resets \(reset.formatted(date: .abbreviated, time: .shortened))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
            }
            if let message = usage.message {
                Text(message).font(.callout).foregroundStyle(.secondary)
            }
            if let updated = usage.updatedAt {
                Text("Updated \(updated.formatted(date: .omitted, time: .shortened))")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .onAppear(perform: usage.refreshIfNeeded)
    }
}

@MainActor
struct ActivityButtons: View {
    private static let buttonWidth: CGFloat = 25
    private static let spacing: CGFloat = 3
    private static let inset: CGFloat = 4
    @ObservedObject var model: NotchModel

    static func frame(for count: Int, along island: NSRect, height: CGFloat, onLeft: Bool) -> NSRect {
        let width = CGFloat(count) * buttonWidth + CGFloat(max(0, count - 1)) * spacing + inset * 2
        let gap: CGFloat = 6
        let x = onLeft ? island.minX - gap - width : island.maxX + gap
        return NSRect(x: x, y: island.maxY - height, width: width, height: height)
    }

    var body: some View {
        let features = model.alternateActivities
        HStack(spacing: Self.spacing) {
            ForEach(features, id: \.self) { feature in
                let finished = feature == .ai && model.completion != nil
                Button {
                    model.chooseAlternate(feature)
                } label: {
                    Image(systemName: finished ? "checkmark.circle.fill" : feature.symbol)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(finished ? doneTint : panelTint)
                        .frame(width: Self.buttonWidth)
                        .frame(maxHeight: .infinity)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(finished ? "Show AI completion" : "Show \(feature.title)")
                .help("Show \(feature.title)")
            }
        }
        .padding(.horizontal, Self.inset)
        .frame(maxHeight: .infinity)
        .background {
            Capsule().fill(.black).padding(.vertical, 3)
        }
        .environment(\.colorScheme, .dark)
    }
}

private extension View {
    func panelCard() -> some View {
        frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(13)
            .background(.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 11))
    }
}

private struct DashboardPane: View {
    @ObservedObject var music: MusicLibrary
    @ObservedObject var calendar: NotchCalendar
    @ObservedObject var history: ClipboardHistory
    let enabledTabs: Set<NotchFeature>
    let choose: (NotchFeature) -> Void
    @State private var copiedItem: UUID?

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            section(.music) { nowPlaying }
            section(.calendar) {
                CalendarMonthGrid(calendar: calendar, compact: true)
                Divider()
                CalendarAgenda(calendar: calendar, compact: true)
            }
            section(.clipboard) { clipboard }
        }
    }

    private var musicProvider: MusicProvider { music.playingProvider ?? music.provider }

    private func section<Content: View>(_ feature: NotchFeature,
                                        @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(feature.title, systemImage: feature.symbol)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(panelTint)
                Spacer(minLength: 0)
                if enabledTabs.contains(feature) {
                    Button {
                        if feature == .music, music.provider != musicProvider { music.select(musicProvider) }
                        choose(feature)
                    } label: {
                        Image(systemName: "arrow.up.right").font(.caption.weight(.semibold)).frame(width: 22, height: 22)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help("Open " + feature.title)
                    .accessibilityLabel("Open " + feature.title)
                }
            }
            content()
        }
        .panelCard()
    }

    private var nowPlaying: some View {
        let provider = musicProvider
        let canControl = provider == .youtube || music.connected.contains(provider)
        return VStack(alignment: .leading, spacing: 9) {
            Text(provider.title).font(.caption).foregroundStyle(.secondary)
            if let track = music.tracks[provider] {
                HStack(alignment: .center, spacing: 9) {
                    TrackArtwork(track: track, size: 42, radius: 7)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(track.title).font(.callout.weight(.semibold)).lineLimit(2)
                        if !track.artist.isEmpty {
                            Text(track.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
                .help([track.title, track.artist].filter { !$0.isEmpty }.joined(separator: " • "))

                if track.duration > 0 {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        let elapsed = track.position(at: context.date)
                        VStack(spacing: 4) {
                            GeometryReader { bar in
                                Capsule().fill(.white.opacity(0.1))
                                    .overlay(alignment: .leading) {
                                        Capsule().fill(panelTint)
                                            .frame(width: bar.size.width * min(1, max(0, elapsed / track.duration)))
                                    }
                            }
                            .frame(height: 3)
                            HStack {
                                Text(playbackTime(elapsed))
                                Spacer()
                                Text(playbackTime(track.duration))
                            }
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Playback progress")
                        .accessibilityValue("\(playbackTime(elapsed)) of \(playbackTime(track.duration))")
                    }
                }
                if canControl {
                    HStack(spacing: 12) {
                        playbackButton(.previous, icon: "backward.fill", label: "Previous track", provider: provider)
                        let command: MusicCommand = provider == .apple ? (track.playing ? .pause : .play) : .toggle
                        playbackButton(command, icon: track.playing ? "pause.fill" : "play.fill",
                                       label: track.playing ? "Pause" : "Play", provider: provider)
                        playbackButton(.next, icon: "forward.fill", label: "Next track", provider: provider)
                    }
                }
            } else {
                description(music.loading.contains(provider) ? "Reading playback…" : "No track playing")
            }

            if let error = music.errors[provider] {
                description(error)
            } else if !canControl {
                Button("Connect") { music.enable(provider) }
            } else if music.tracks[provider] == nil, provider == .apple {
                Button("Play") { music.run(.play, provider: provider, userInitiated: true) }
                    .disabled(music.controlling.contains(provider))
            }
            if let track = music.tracks[provider] {
                Divider()
                Text("Lyrics").font(.caption.weight(.semibold)).foregroundStyle(panelTint)
                TrackLyrics(library: music, track: track, compact: true).id(track.identity)
            }
        }
        .controlSize(.small)
    }

    private func playbackTime(_ duration: Double) -> String {
        let seconds = max(0, Int(duration))
        return "\(seconds / 60):" + String(format: "%02d", seconds % 60)
    }

    private func playbackButton(_ command: MusicCommand, icon: String, label: String,
                                provider: MusicProvider) -> some View {
        Button {
            music.run(command, provider: provider, userInitiated: true)
        } label: {
            Image(systemName: icon).font(.system(size: 12, weight: .semibold)).frame(width: 26, height: 26)
                .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .disabled(music.controlling.contains(provider))
        .accessibilityLabel(label)
        .help(label)
    }

    private var clipboard: some View {
        VStack(alignment: .leading, spacing: 7) {
            if !history.enabled {
                Button("Enable Clipboard History") { history.setEnabled(true) }
                    .controlSize(.small)
            }
            if let error = history.error { description(error) }
            if history.items.isEmpty, history.enabled {
                description("Copy text, a link, or a screenshot.")
            }
            ForEach(history.items.prefix(4)) { item in
                Button {
                    history.copy(item)
                    copiedItem = item.id
                } label: {
                    HStack(spacing: 6) {
                        if let thumbnail = history.thumbnail(item) {
                            Image(nsImage: thumbnail).resizable().scaledToFit().frame(width: 17, height: 15)
                        } else {
                            let icon = item.kind == .link ? "link" : item.kind == .image ? "photo" : "text.alignleft"
                            Image(systemName: icon).frame(width: 17)
                        }
                        Text(item.text ?? "Screenshot").lineLimit(1)
                        Spacer(minLength: 0)
                        if copiedItem == item.id { Image(systemName: "checkmark").foregroundStyle(doneTint) }
                    }
                    .font(.caption).padding(6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .help(copiedItem == item.id ? "Copied" : "Copy to clipboard")
            }
        }
    }

    private func description(_ message: String) -> some View {
        Text(message).font(.caption).foregroundStyle(.secondary)
    }
}

private struct CalendarPane: View {
    @ObservedObject var calendar: NotchCalendar

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            CalendarMonthGrid(calendar: calendar).frame(maxWidth: 275)
            Rectangle().fill(.white.opacity(0.11)).frame(width: 1)
            CalendarAgenda(calendar: calendar)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .panelCard()
    }
}

private struct CalendarMonthGrid: View {
    @ObservedObject var calendar: NotchCalendar
    var compact = false
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 3), count: 7)
    private var dayHeight: CGFloat { compact ? 19 : 24 }

    var body: some View {
        VStack(spacing: compact ? 4 : 7) {
            HStack(spacing: 4) {
                Text(calendar.month.formatted(.dateTime.month(compact ? .abbreviated : .wide).year()))
                    .font(compact ? .caption.weight(.semibold) : .headline)
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                monthButton("chevron.left", "Previous month", -1)
                monthButton("chevron.right", "Next month", 1)
            }
            LazyVGrid(columns: columns, spacing: compact ? 2 : 3) {
                ForEach(Array(calendar.headings.enumerated()), id: \.offset) { _, day in
                    Text(day).font(.caption2).foregroundStyle(.secondary)
                        .frame(height: compact ? 13 : 16)
                        .accessibilityHidden(true)
                }
                ForEach(Array(calendar.days.enumerated()), id: \.offset) { _, day in
                    if let day {
                        let selected = Calendar.current.isDate(day, inSameDayAs: calendar.selected)
                        let today = Calendar.current.isDateInToday(day)
                        let hasEvents = !calendar.events(on: day).isEmpty
                        Button {
                            calendar.selected = day
                        } label: {
                            VStack(spacing: 1) {
                                Text(day.formatted(.dateTime.day()))
                                    .font(.system(size: compact ? 11 : 12, weight: selected ? .semibold : .regular,
                                                  design: .monospaced))
                                Circle().fill(hasEvents ? panelTint : .clear).frame(width: 3, height: 3)
                            }
                            .frame(maxWidth: .infinity).frame(height: dayHeight)
                            .background(selected ? Color.white.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: 5))
                            .foregroundStyle(today ? panelTint : .white)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(day.formatted(date: .complete, time: .omitted))
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    } else {
                        Color.clear.frame(height: dayHeight).accessibilityHidden(true)
                    }
                }
            }
        }
    }

    private func monthButton(_ symbol: String, _ label: String, _ offset: Int) -> some View {
        Button { calendar.changeMonth(offset) } label: {
            Image(systemName: symbol).font(.caption.weight(.semibold)).frame(width: 20, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel(label).help(label)
    }
}

private struct CalendarAgenda: View {
    @ObservedObject var calendar: NotchCalendar
    var compact = false

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 5 : 9) {
            Text(calendar.selected.formatted(.dateTime.weekday(compact ? .abbreviated : .wide).day().month(.abbreviated)))
                .font(compact ? .caption.weight(.semibold) : .headline)
                .foregroundStyle(compact ? .secondary : .primary)
                .accessibilityAddTraits(.isHeader)
            if calendar.canRead {
                if calendar.selectedEntries.isEmpty {
                    Text(calendar.loading ? "Loading events…" : "No events")
                        .font(compact ? .caption : .callout).foregroundStyle(.secondary)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: compact ? 5 : 8) {
                            ForEach(calendar.selectedEntries) { event in
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(event.title).font(compact ? .caption : .callout).lineLimit(2)
                                    Text(event.allDay ? "All day" : event.starts.formatted(date: .omitted, time: .shortened))
                                        .font(compact ? .caption2 : .caption).foregroundStyle(panelTint)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(compact ? 6 : 7)
                                .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 6))
                            }
                        }
                    }
                }
            } else {
                if let message = calendar.message {
                    Text(message).font(compact ? .caption : .callout).foregroundStyle(.secondary)
                }
                if calendar.access == .denied || calendar.access == .restricted {
                    Button("Open Calendar Settings", action: calendar.openSettings)
                } else {
                    Button(calendar.requesting ? "Connecting…" : "Connect Calendar", action: calendar.request)
                        .disabled(calendar.requesting)
                    if calendar.message != nil {
                        Button("Open Calendar Settings", action: calendar.openSettings)
                    }
                }
            }
        }
        .controlSize(compact ? .small : .regular)
    }
}

private struct ClipboardPane: View {
    @ObservedObject var history: ClipboardHistory

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Toggle("Clipboard history", isOn: Binding(get: { history.enabled }, set: history.setEnabled))
                    .toggleStyle(.switch).controlSize(.small)
                Spacer()
                if !history.items.isEmpty {
                    Button("Clear…") { history.confirmClear = true }
                }
            }
            if !history.items.isEmpty {
                TextField("Search clipboard", text: $history.query).textFieldStyle(.roundedBorder)
            }
            if let error = history.error {
                Text(error).font(.caption).foregroundStyle(panelTint)
            }
            if history.items.isEmpty {
                Text(history.enabled ? "Copy text, a link, or a screenshot to see it here." : "Turn on history to keep up to 50 items for 24 hours.")
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                let filtered = history.items.filter {
                    history.query.isEmpty || ($0.text ?? "Screenshot").localizedCaseInsensitiveContains(history.query)
                }
                ScrollView {
                    LazyVStack(spacing: 5) {
                        ForEach(filtered) { item in
                            HStack {
                                Button {
                                    history.copy(item)
                                } label: {
                                    HStack(spacing: 8) {
                                        if let thumbnail = history.thumbnail(item) {
                                            Image(nsImage: thumbnail).resizable().scaledToFit().frame(width: 34, height: 23)
                                        } else {
                                            Image(systemName: item.kind == .link ? "link" : "text.alignleft").frame(width: 23)
                                        }
                                        Text(item.text ?? "Screenshot").lineLimit(1)
                                        Spacer(minLength: 0)
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain).help("Copy to clipboard")
                                Button { history.remove(item.id) } label: { Image(systemName: "xmark") }
                                    .buttonStyle(.plain).accessibilityLabel("Remove clipboard item").help("Remove")
                            }
                            .font(.callout).padding(7)
                            .background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 7))
                        }
                    }
                }
            }
        }
        .confirmationDialog("Clear clipboard history?", isPresented: $history.confirmClear) {
            Button("Clear history", role: .destructive, action: history.clear)
        }
        .panelCard()
    }
}

private struct ShelfPane: View {
    @ObservedObject var shelf: FileShelf
    let hovering: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Drop files here", systemImage: "tray.and.arrow.down")
                .font(.callout.weight(.semibold)).foregroundStyle(hovering ? panelTint : .white.opacity(0.8))
                .frame(maxWidth: .infinity, minHeight: 43)
                .background(hovering ? panelTint.opacity(0.13) : .white.opacity(0.03), in: RoundedRectangle(cornerRadius: 8))
                .overlay {
                    RoundedRectangle(cornerRadius: 8).strokeBorder(.white.opacity(0.15), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                }
            if let error = shelf.error { Text(error).font(.caption).foregroundStyle(panelTint) }
            if shelf.items.isEmpty {
                Text("Drag from Finder or another app. Drag an item out to send a copy to your destination.")
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                ScrollView {
                    LazyVStack(spacing: 5) {
                        ForEach(shelf.items) { item in
                            let url = shelf.url(for: item)
                            HStack {
                                Label(url.lastPathComponent, systemImage: "doc")
                                    .lineLimit(1)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                                    .overlay(FileDragHandle(url: url))
                                Button { shelf.remove(item) } label: { Image(systemName: "xmark") }
                                    .buttonStyle(.plain).accessibilityLabel("Remove \(url.lastPathComponent)").help("Remove from shelf")
                            }
                            .font(.callout).padding(7)
                            .background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 7))
                        }
                    }
                }
            }
        }
        .panelCard()
    }
}

private struct TrackArtwork: View {
    let track: Track
    let size: CGFloat
    let radius: CGFloat

    var body: some View {
        Group {
            if let data = track.artwork, let image = NSImage(data: data) {
                Image(nsImage: image).resizable().scaledToFill()
            } else if let url = track.imageURL, url.scheme == "https" {
                AsyncImage(url: url) { image in image.resizable().scaledToFill() } placeholder: { placeholder }
                    .id(url)
            } else {
                placeholder
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius))
        .accessibilityHidden(true)
    }

    private var placeholder: some View {
        ZStack {
            Color.white.opacity(0.08)
            Image(systemName: "music.note").font(.system(size: min(size * 0.48, 18))).foregroundStyle(panelTint)
        }
    }
}

private struct MusicPane: View {
    @ObservedObject var library: MusicLibrary
    @State private var lyricsOpen = false

    private var canControl: Bool { library.provider == .youtube || library.connected.contains(library.provider) }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Menu(library.provider.title) {
                    ForEach(MusicProvider.allCases, id: \.self) { provider in
                        Button(provider.title) { library.select(provider) }
                    }
                }
                .menuStyle(.borderlessButton).fixedSize()
                Spacer()
                if library.track != nil, library.provider != .youtube, canControl {
                    Button("Refresh") { library.run(.read, provider: library.provider, userInitiated: true) }
                }
            }
            if let track = library.track {
                HStack(spacing: 12) {
                    TrackArtwork(track: track, size: 52, radius: 8)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(track.title).font(.headline).lineLimit(1)
                        Text(track.artist).font(.callout).lineLimit(1).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if canControl {
                        let playback: MusicCommand = library.provider == .apple ? (track.playing ? .pause : .play) : .toggle
                        control("backward.fill", "Previous track", .previous)
                        control(track.playing ? "pause.fill" : "play.fill", track.playing ? "Pause" : "Play", playback)
                        control("forward.fill", "Next track", .next)
                    } else {
                        Button("Connect Apple Music") { library.enable(.apple) }
                    }
                    Button(lyricsOpen ? "Hide lyrics" : "Lyrics") { lyricsOpen.toggle() }
                }
                if let error = library.errors[library.provider] {
                    Text(error).font(.caption).foregroundStyle(.secondary)
                }
                if lyricsOpen {
                    TrackLyrics(library: library, track: track).id(track.identity)
                } else if track.duration > 0 {
                    if track.playing {
                        TimelineView(.periodic(from: .now, by: 1)) { progress(track, date: $0.date) }
                    } else { progress(track, date: .now) }
                }
            } else {
                Text(library.errors[library.provider] ?? emptyDescription)
                    .font(.callout).foregroundStyle(.secondary)
                HStack {
                    if library.provider == .apple, canControl {
                        Button("Play") { library.run(.play, provider: .apple, userInitiated: true) }
                            .disabled(library.controlling.contains(.apple))
                    } else {
                        Button(library.provider == .youtube ? "Set up Chrome" : "Connect \(library.provider.title)") {
                            library.enable(library.provider)
                        }
                    }
                    if library.provider != .youtube {
                        Button("Open player") { library.openPlayer(library.provider) }
                    }
                }
            }
        }
        .panelCard()
        .onChange(of: library.provider) { _, _ in lyricsOpen = false }
    }

    private var emptyDescription: String {
        if library.loading.contains(library.provider) { return "Reading playback…" }
        if library.provider == .youtube { return "Load the Sela extension in Chrome, then play a song in YouTube Music." }
        return "Play a song in \(library.provider.title) to see it here."
    }

    private func progress(_ track: Track, date: Date) -> some View {
        ProgressView(value: track.position(at: date), total: track.duration).tint(panelTint)
    }

    private func control(_ symbol: String, _ label: String, _ command: MusicCommand) -> some View {
        Button {
            library.run(command, provider: library.provider, userInitiated: true)
        } label: {
            Image(systemName: symbol).frame(width: 23, height: 24)
        }
        .buttonStyle(.plain).accessibilityLabel(label).help(label)
        .disabled(library.controlling.contains(library.provider))
    }

}

private struct TrackLyrics: View {
    let library: MusicLibrary
    let track: Track
    var compact = false
    @State private var lyrics: Lyrics?
    @State private var message = "Finding lyrics…"
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if let lyrics {
                if lyrics.rows.isEmpty {
                    ScrollView {
                        Text(lyrics.plain).font(compact ? .caption : .callout)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else if track.playing {
                    TimelineView(.periodic(from: .now, by: 0.35)) { context in
                        lyricsRows(lyrics.rows, current: track.position(at: context.date))
                    }
                } else {
                    lyricsRows(lyrics.rows, current: track.position)
                }
            } else {
                Text(message).font(compact ? .caption : .callout).foregroundStyle(.secondary)
                if !compact, library.provider == .apple {
                    Button("Open in Music") { library.openPlayer(.apple) }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task {
            do {
                let result = try await library.lyrics(for: track)
                try Task.checkCancellation()
                lyrics = result
                message = "Lyrics unavailable for this track."
            } catch {
                if !Task.isCancelled { message = "Could not load lyrics." }
            }
        }
    }

    private func lyricsRows(_ rows: [Lyrics.Line], current: Double) -> some View {
        let currentID = rows.last(where: { $0.seconds <= current })?.id
        let font: Font = compact ? .caption : .callout
        return ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 5) {
                    ForEach(rows) { row in
                        let active = row.id == currentID
                        Text(row.text).font(font.weight(active ? .semibold : .regular))
                            .foregroundStyle(active ? panelTint : .secondary).id(row.id)
                    }
                }
            }
            .onChange(of: currentID, initial: true) { _, id in
                if let id { withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) { reader.scrollTo(id, anchor: .center) } }
            }
        }
    }
}

private struct FileDragHandle: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> FileDragView { FileDragView(url: url) }
    func updateNSView(_ view: FileDragView, context: Context) { view.url = url }
}

@MainActor
private final class FileDragView: NSView, NSDraggingSource {
    var url: URL

    init(url: URL) {
        self.url = url
        super.init(frame: .zero)
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init(url:)") }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDragged(with event: NSEvent) {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        let item = NSDraggingItem(pasteboardWriter: url as NSURL)
        let point = convert(event.locationInWindow, from: nil)
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        item.setDraggingFrame(NSRect(x: point.x - 13, y: point.y - 13, width: 26, height: 26), contents: icon)
        beginDraggingSession(with: [item], event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }
}
