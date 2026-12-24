import AppKit
import QuartzCore
import SwiftUI

private let panelTint = Color(red: 0.64, green: 0.9, blue: 0.81)
private let doneTint = Color(red: 0.68, green: 0.89, blue: 0.57)
private let musicTint = Color(red: 1, green: 0.216, blue: 0.373)
private let spotifyTint = Color(red: 0.36, green: 0.88, blue: 0.55)
private let calendarTint = Color(red: 1, green: 0.26, blue: 0.27)
private let timerTint = Color(red: 1, green: 0.57, blue: 0.19)
private let todoTint = Color(red: 0, green: 0.57, blue: 1)
private let fileTint = Color(red: 0.235, green: 0.827, blue: 0.996)
private let noteTint = Color(red: 1, green: 0.839, blue: 0)
private let focusTint = Color(red: 1, green: 0.451, blue: 0.337)
private let agentTint = Color(red: 0.86, green: 0.20, blue: 0.95)
private let clipboardTint = Color(white: 0.82)

private extension MusicProvider {
    var accent: Color { self == .spotify ? spotifyTint : musicTint }
}

func editorialFont(_ size: CGFloat, relativeTo style: Font.TextStyle) -> Font {
    let name: String
    switch style {
    case .title, .title2, .title3, .largeTitle: name = "PlusJakartaSans-Regular_Bold"
    case .headline: name = "PlusJakartaSans-Regular_SemiBold"
    default: name = "PlusJakartaSans-Regular"
    }
    return .custom(name, size: size, relativeTo: style)
}

extension NotchFeature {
    var lucideIcon: String {
        switch self {
        case .dashboard: "home"
        case .clock: "clock"
        case .clipboard: "clip"
        case .pomodoro: "focus"
        default: rawValue
        }
    }

    var accent: Color {
        switch self {
        case .dashboard: Color(white: 0.96)
        case .music: musicTint
        case .calendar: calendarTint
        case .clock: timerTint
        case .ai: agentTint
        case .clipboard: clipboardTint
        case .files: fileTint
        case .notes: noteTint
        case .pomodoro: focusTint
        case .todo: todoTint
        case .teleprompter: Color(red: 0.64, green: 0.74, blue: 1)
        }
    }
}

@MainActor
struct LucideIcon: View {
    let name: String
    var size: CGFloat = 16
    private static var images: [String: NSImage] = [:]

    var body: some View {
        Group {
            if let image = Self.image(named: name) {
                Image(nsImage: image).resizable().renderingMode(.template).scaledToFit()
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    static func image(named name: String) -> NSImage? {
        if let image = images[name] { return image }
        guard let url = Bundle.main.url(forResource: name, withExtension: "svg", subdirectory: "Icons"),
              let image = NSImage(contentsOf: url) else { return nil }
        images[name] = image
        return image
    }
}

struct NotchOutline: Shape {
    static func duration(expanded: Bool) -> TimeInterval { expanded ? 0.28 : 0.22 }

    var size: CGSize
    var shift: CGFloat = 0

    var animatableData: AnimatablePair<CGSize.AnimatableData, CGFloat> {
        get { AnimatablePair(size.animatableData, shift) }
        set { size.animatableData = newValue.first; shift = newValue.second }
    }

    static func shoulderWidth(for height: CGFloat) -> CGFloat { min(34, height / 4) }

    func path(in rect: CGRect) -> Path {
        guard size.width > 0, size.height > 0 else { return Path() }
        let shoulder = Self.shoulderWidth(for: size.height)
        let center = rect.midX - min(shift, max(0, (rect.width - size.width) / 2 - shoulder))
        let left = center - size.width / 2, right = center + size.width / 2
        let top = rect.minY, bottom = top + size.height
        let radius = min(45, size.height / 4, size.width / 2)

        // Two mirrored cubics meet each straight edge with zero curvature.
        var path = Path()
        func corner(from start: CGPoint, via vertex: CGPoint, to end: CGPoint) {
            func point(_ u: CGFloat, _ v: CGFloat) -> CGPoint {
                CGPoint(x: vertex.x + u * (start.x - vertex.x) + v * (end.x - vertex.x),
                        y: vertex.y + u * (start.y - vertex.y) + v * (end.y - vertex.y))
            }
            path.addCurve(to: point(0.22, 0.22), control1: point(0.67, 0), control2: point(0.44, 0))
            path.addCurve(to: end, control1: point(0, 0.44), control2: point(0, 0.67))
        }
        let start = CGPoint(x: left - shoulder, y: top)
        path.move(to: start)
        corner(from: start, via: CGPoint(x: left, y: top), to: CGPoint(x: left, y: top + shoulder))
        path.addLine(to: CGPoint(x: left, y: bottom - radius))
        corner(from: CGPoint(x: left, y: bottom - radius), via: CGPoint(x: left, y: bottom),
               to: CGPoint(x: left + radius, y: bottom))
        path.addLine(to: CGPoint(x: right - radius, y: bottom))
        corner(from: CGPoint(x: right - radius, y: bottom), via: CGPoint(x: right, y: bottom),
               to: CGPoint(x: right, y: bottom - radius))
        path.addLine(to: CGPoint(x: right, y: top + shoulder))
        corner(from: CGPoint(x: right, y: top + shoulder), via: CGPoint(x: right, y: top),
               to: CGPoint(x: right + shoulder, y: top))
        return path
    }
}

@MainActor
struct NotchView: View {
    private enum SettingsSection: String, CaseIterable { case layout = "Layout", music = "Music", general = "General" }
    @ObservedObject private var model: NotchModel
    @ObservedObject private var music: MusicLibrary
    @ObservedObject private var calendar: NotchCalendar
    @State private var settingsSection = SettingsSection.layout
    @State private var openLyricsOnSelect = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(model: NotchModel) {
        self.model = model
        self.music = model.music
        self.calendar = model.calendar
    }

    var body: some View {
        let floating = model.layout == .floating
        let layout = model.compactLayout
        let expandedSize = model.expandedSize
        let surface = model.expanded
            ? CGSize(width: expandedSize.width, height: expandedSize.height - (floating ? 60 : 0))
            : CGSize(width: layout.width, height: model.topInset)
        let shift = model.expanded ? 0 : (layout.leftWingWidth - layout.mainWingWidth) / 2
        let duration = NotchOutline.duration(expanded: model.expanded)
        let motion: Animation? = reduceMotion ? nil : model.expanded
            ? .timingCurve(0.24, 0.68, 0.32, 1, duration: duration)
            : .easeInOut(duration: duration)
        // Reveal the text once the moving edges have cleared the content.
        let reveal: AnyTransition = reduceMotion ? .identity : .asymmetric(
            insertion: .opacity.animation(.easeOut(duration: 0.11).delay(0.14)),
            removal: .opacity.animation(.easeOut(duration: 0.055))
        )
        GeometryReader { geometry in
            Color.black
                .overlay(alignment: .top) {
                    if model.expanded {
                        expanded
                            .frame(width: expandedSize.width, height: expandedSize.height)
                            .overlay(alignment: .bottom) {
                                if !floating { tabButtons.padding(.bottom, 13) }
                            }
                            .transition(reveal)
                    } else {
                        compact.offset(x: geometry.size.width > layout.width + 2 * model.topInset ? -shift : 0)
                            .transition(reveal)
                    }
                }
                .mask {
                    NotchOutline(size: surface, shift: shift)
                        .animation(motion, value: surface)
                }
                .overlay(alignment: .top) {
                    if model.expanded, floating {
                        tabButtons
                            .offset(y: expandedSize.height - 51)
                            .animation(motion, value: expandedSize)
                            .transition(.opacity.combined(with: .offset(y: -12)))
                    }
                }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: model.expanded)
        }
        .environment(\.colorScheme, .dark)
        .buttonStyle(GlassAction())
        .tint(panelTint)
        .onExitCommand { model.collapse() }
    }

    private var compact: some View {
        let layout = model.compactLayout
        return HStack(spacing: 0) {
            HStack(spacing: 5) {
                if let secondary = layout.secondary { secondaryButton(secondary) }
                if let primary = layout.primary { compactButton(primary, trailing: false) }
            }
            .padding(.trailing, layout.mainWingWidth > 0 ? 5 : 0)
            .frame(width: layout.leftWingWidth, alignment: .trailing)
            Color.clear.frame(width: layout.notchWidth).contentShape(Rectangle())
                .onTapGesture { model.expand() }
            HStack {
                if let primary = layout.primary, primary == .music || primary == .ai {
                    compactButton(primary, trailing: true)
                }
            }
            .frame(width: layout.mainWingWidth, alignment: .leading)
        }
        .frame(height: model.topInset)
        .frame(maxWidth: .infinity)
    }

    private var aiIsFinished: Bool {
        !model.activities.contains(where: { $0.phase == .running })
    }

    private func secondaryButton(_ feature: NotchFeature) -> some View {
        Button { model.openCompactActivity(feature) } label: {
            Group {
                if feature == .ai, aiIsFinished {
                    LucideIcon(name: "check", size: 10)
                } else if feature == .music, let track = music.playingTrack {
                    TrackArtwork(track: track, size: 16, radius: 4)
                } else {
                    LucideIcon(name: feature.lucideIcon, size: 11)
                }
            }
            .foregroundStyle(feature == .ai && aiIsFinished ? doneTint : feature.accent)
            .frame(width: 22, height: 22)
            .glassControl(tint: feature.accent, prominent: false)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(compactLabel(feature))
        .help(compactLabel(feature))
    }

    private func compactButton(_ feature: NotchFeature, trailing: Bool) -> some View {
        let button = Button { model.openCompactActivity(feature) } label: {
            Group {
                if trailing {
                    if feature == .music {
                        CompactMotion(wave: true, tint: music.playingProvider?.accent ?? musicTint)
                            .frame(width: 19, height: 14).accessibilityHidden(true)
                    } else if aiIsFinished {
                        LucideIcon(name: "check", size: 12).foregroundStyle(doneTint)
                    } else {
                        CompactMotion(wave: false, tint: agentTint)
                            .frame(width: 19, height: 14).accessibilityHidden(true)
                    }
                } else {
                    compactStatus(feature)
                }
            }
            .frame(minWidth: 29, minHeight: 23)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        return Group {
            if feature == .music || feature == .ai {
                button.accessibilityLabel(compactLabel(feature))
            } else {
                button
            }
        }
    }

    private func compactLabel(_ feature: NotchFeature) -> String {
        if feature == .music, let track = music.playingTrack { return "Now playing: \(track.title)" }
        if feature == .ai {
            if let running = model.activities.first(where: { $0.phase == .running }) { return "\(running.provider.title) running" }
            if let completion = model.completion { return "\(completion.title) done" }
        }
        return feature.title
    }

    private func codexBadge(_ status: AIPhase, iconOnly: Bool = false) -> some View {
        let completed = status == .completed
        let title = completed ? "Codex done" : "Codex running"
        let tint = completed ? doneTint : panelTint
        return Button(action: model.openCodexActivity) {
            HStack(spacing: 4) {
                LucideIcon(name: completed ? "check" : "ai", size: 12)
                if !iconOnly { Text(title) }
            }
                .font(.system(size: 10, weight: .semibold))
                .lineLimit(1)
                .foregroundStyle(tint)
                .padding(.horizontal, iconOnly ? 5 : 7)
                .padding(.vertical, 4)
                .background(iconOnly ? .clear : tint.opacity(0.14), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .help("Open Codex activity")
    }

    private func compactStatus(_ feature: NotchFeature) -> some View {
        Group {
            switch feature {
            case .clock:
                if let clock = model.clock {
                    if clock.pausedSeconds != nil {
                        compactCountdown(clock.remaining(at: .now), icon: "pause")
                    } else {
                        TimelineView(.periodic(from: .now, by: 1)) {
                            compactCountdown(clock.remaining(at: $0.date), icon: feature.lucideIcon)
                        }
                    }
                }
            case .pomodoro:
                if let reading = model.pomodoro.reading {
                    if reading.pausedSeconds != nil {
                        compactCountdown(reading.remaining(at: .now), icon: "pause")
                    } else {
                        TimelineView(.periodic(from: .now, by: 1)) {
                            compactCountdown(reading.remaining(at: $0.date), icon: feature.lucideIcon)
                        }
                    }
                }
            case .ai:
                LucideIcon(name: "ai", size: 15).foregroundStyle(aiIsFinished ? doneTint : agentTint)
            case .music:
                if let track = music.playingTrack {
                    TrackArtwork(track: track, size: 20, radius: 5)
                        .accessibilityHidden(true)
                }
            default:
                EmptyView()
            }
        }
        .font(.system(size: 10, weight: .semibold))
        .foregroundStyle(feature.accent)
    }

    private func compactCountdown(_ time: String, icon: String) -> some View {
        HStack(spacing: 4) {
            LucideIcon(name: icon, size: 10)
            Text(time).monospacedDigit()
        }
    }

    private var expanded: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                if let status = model.codexStatus {
                    codexBadge(status, iconOnly: music.playingTrack != nil)
                }
                Text(model.showSettings ? "Settings" : model.tab == .dashboard
                     ? calendar.today.formatted(.dateTime.weekday(.wide).day().month(.wide)) : model.tab.title)
                    .font(editorialFont(model.layout == .floating ? 19 : 23, relativeTo: .title2))
                    .tracking(-0.55)
                    .accessibilityAddTraits(.isHeader)
                if !model.showSettings, model.tab == .music {
                    Button("Music settings") { openSettings(section: .music) }.buttonStyle(GlassAction())
                }
                Spacer(minLength: 4)
                chromeButton("Settings", icon: "settings", selected: model.showSettings) {
                    if model.showSettings { model.showSettings = false }
                    else { openSettings(section: .layout) }
                }
                chromeButton("Collapse", icon: "close") {
                    model.collapse()
                }
            }

            Group {
                if model.showSettings {
                    settings
                } else {
                    switch model.tab {
                    case .dashboard:
                        DashboardPane(music: music, calendar: calendar, history: model.clipboard,
                                      notes: model.notes, timer: model.pomodoro, todos: model.todos,
                                      widgets: model.visibleWidgets.filter { !model.floatingWidgets.contains($0) },
                                      compact: model.layout == .floating, choose: model.choose,
                                      openLyrics: { openMusic(lyrics: true) }, newTodo: model.composeTodo,
                                      configure: { model.showSettings = true })
                    case .music:
                        MusicPane(library: music, compact: model.layout == .floating, startsWithLyrics: openLyricsOnSelect,
                                  openSetup: { openSettings(section: .music) })
                    case .calendar: CalendarPane(calendar: calendar, compact: model.layout == .floating)
                    case .clock: timer
                    case .ai: ai
                    case .clipboard: ClipboardPane(history: model.clipboard)
                    case .files: ShelfPane(shelf: model.shelf, hovering: model.draggingFiles)
                    case .notes: NotesPane(store: model.notes)
                    case .pomodoro: PomodoroPane(timer: model.pomodoro, compact: model.layout == .floating)
                    case .todo: TodoPane(store: model.todos, opensComposer: $model.opensTodoComposer)
                    case .teleprompter: EmptyView()
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(.top, model.topInset + 6)
        .padding(.horizontal, model.layout == .floating ? 18 : 22)
        .padding(.bottom, model.layout == .floating ? 75 : 69)
    }

    private func openSettings(section: SettingsSection) {
        settingsSection = section
        model.showSettings = true
    }

    private func openMusic(lyrics: Bool) {
        openLyricsOnSelect = lyrics
        model.openCompactActivity(.music)
    }

    private func chromeButton(_ title: String, icon: String, selected: Bool = false,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            LucideIcon(name: icon, size: 17)
                .frame(width: 30, height: 30)
                .foregroundStyle(selected ? panelTint : .white.opacity(0.9))
                .glassControl(tint: selected ? panelTint : .white, prominent: selected)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(title)
    }

    private var tabButtons: some View {
        HStack(spacing: 2) {
            ForEach(model.tabs, id: \.self) { feature in
                let selected = model.tab == feature && !model.showSettings
                Button {
                    model.showSettings = false
                    openLyricsOnSelect = false
                    model.choose(feature)
                } label: {
                    DockIcon(feature: feature, selected: selected)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(feature.title)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .help(feature.title)
            }
        }
        .padding(4)
        .background(model.layout == .floating ? Color.black : Color(white: 0.075), in: Capsule())
    }

    private var timer: some View {
        let compact = model.layout == .floating
        return VStack(alignment: .leading, spacing: compact ? 6 : 10) {
            HStack(alignment: .center, spacing: 18) {
                VStack(alignment: .leading, spacing: 6) {
                    Group {
                        if let clock = model.clock {
                            if clock.pausedSeconds != nil {
                                Text(clock.remaining(at: .now))
                            } else {
                                TimelineView(.periodic(from: .now, by: 1)) { Text(clock.remaining(at: $0.date)) }
                            }
                        } else {
                            Text("0:00").accessibilityHidden(true)
                        }
                    }
                    .countdown(tint: timerTint, compact: compact)
                    Text(model.clock.map { $0.pausedSeconds == nil ? "Clock timer running" : "Timer paused" }
                         ?? "No active timer")
                        .font(editorialFont(12, relativeTo: .caption)).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .trailing, spacing: 7) {
                    if let clock = model.clock {
                        HStack(spacing: 7) {
                            Button(clock.pausedSeconds == nil ? "Pause" : "Resume") {
                                model.controlClockTimer(clock.pausedSeconds == nil ? .pause : .resume)
                            }
                            .buttonStyle(GlassAction(tint: timerTint, prominent: true))
                            Button("Stop") { model.controlClockTimer(.stop) }
                                .buttonStyle(GlassAction(tint: timerTint))
                        }
                        .disabled(!model.accessibilityGranted || model.clockControlPending || model.clockStarting)
                    }
                    HStack(spacing: 7) {
                        TextField("M:SS", text: $model.timerDuration)
                            .panelField().frame(width: 76).monospacedDigit()
                            .accessibilityLabel("Timer duration in minutes and seconds").onSubmit(startEnteredTimer)
                        Button("Start in Clock", action: startEnteredTimer)
                            .buttonStyle(GlassAction(tint: timerTint, prominent: model.clock == nil))
                            .disabled(model.clockStarting || model.clockControlPending ||
                                      ClockTimerShortcut.seconds(in: model.timerDuration) == nil)
                    }
                }
            }
            .frame(maxHeight: .infinity)
            clockNotice.font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 8) {
                Button("Open Clock", action: model.openClock)
                if model.accessibilityGranted {
                    Button("Refresh", action: model.refresh)
                } else {
                    Button("Allow Accessibility", action: model.requestAccessibility)
                }
            }
            .buttonStyle(GlassAction())
        }
        .panelCard()
    }

    @ViewBuilder
    private var clockNotice: some View {
        if let message = model.clockControlMessage {
            Text(message)
        } else if model.clockControlPending {
            Text("Updating timer in Clock…")
        } else if let message = model.clockMessage {
            HStack {
                Text(message)
                Button("Open Shortcuts", action: model.openShortcuts).buttonStyle(GlassAction())
            }
        } else if model.clockStarting {
            Text("Starting timer in Clock…")
        } else if !model.accessibilityGranted {
            Text("Allow Accessibility to sync and control timers from Clock or Siri.")
        } else if model.clockIsEstimated {
            Text("Estimated countdown. Open Clock to check the timer.")
        }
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
            .pickerStyle(.segmented).frame(maxWidth: 230)
            if model.aiSection == .usage {
                AIUsagePane(usage: model.aiUsage)
            } else {
                aiActivity
            }
        }
        .panelCard()
    }

    private var aiActivity: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                if model.activities.isEmpty {
                    Text("Waiting for activity").font(.callout).foregroundStyle(.secondary)
                        .padding(.vertical, 6)
                }
                ForEach(model.activities) { activity in
                    let tint = activity.phase == .running ? agentTint : activity.phase == .completed ? doneTint : .secondary
                    HStack(spacing: 9) {
                        LucideIcon(name: activity.phase == .completed ? "check" : "ai", size: 13)
                            .foregroundStyle(tint)
                        Text(activity.provider.title).font(editorialFont(13, relativeTo: .callout))
                        Spacer()
                        Text(activity.phase.label).font(editorialFont(11, relativeTo: .caption))
                            .foregroundStyle(tint)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 8)
                    .background(Color(red: 0.10, green: 0.104, blue: 0.13), in: RoundedRectangle(cornerRadius: 9))
                }
                Divider().padding(.vertical, 2)
                HStack {
                    Menu("Set up agent hooks…") {
                        ForEach(HookSetup.providers, id: \.self) { provider in
                            Button("Add \(provider.title) hooks") { model.installHook(provider) }
                        }
                    }
                    .menuStyle(.borderlessButton).fixedSize()
                    if !model.accessibilityGranted, !model.chatGPTEnabled {
                        Button("Allow Desktop Access", action: model.requestAccessibility)
                            .buttonStyle(GlassAction())
                    }
                    Spacer()
                    if model.activities.contains(where: { $0.phase != .running }) {
                        Button("Clear finished", action: model.clearActivityMarks).buttonStyle(GlassAction())
                    }
                }
                if let message = model.hookMessage { Text(message).font(.caption).foregroundStyle(.secondary) }
                chatGPTDesktop
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var chatGPTDesktop: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Label { Text("ChatGPT Chat") } icon: { LucideIcon(name: "window") }.font(.callout.weight(.semibold))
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
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                ForEach(SettingsSection.allCases, id: \.self) { section in
                    Button(section.rawValue) { settingsSection = section }
                        .buttonStyle(GlassAction(tint: .white, prominent: settingsSection == section))
                        .accessibilityAddTraits(settingsSection == section ? .isSelected : [])
                }
                Spacer(minLength: 4)
                Button("Done") { model.showSettings = false }
                    .buttonStyle(GlassAction(tint: panelTint, prominent: true))
            }
            switch settingsSection {
            case .layout:
                HStack(spacing: 14) {
                    ForEach(SelaLayout.allCases, id: \.self) { layout in
                        Button { model.layout = layout } label: {
                            LayoutChoice(layout: layout, selected: model.layout == layout,
                                         compact: model.layout == .floating)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(model.layout == layout ? .isSelected : [])
                    }
                }
                .frame(maxHeight: .infinity, alignment: .top)
            case .music:
                ScrollView {
                    MusicPreferences(library: music).frame(maxWidth: .infinity, alignment: .leading)
                }
                .panelCard()
            case .general:
                ScrollView {
                    generalSettings
                }
                .panelCard()
            }
        }
    }

    private var generalSettings: some View {
        VStack(alignment: .leading, spacing: 10) {
            LoginItemSetting(item: model.loginItem)
            Toggle("Show over fullscreen apps", isOn: $model.showInFullscreen)
            Toggle("Activity icons on the left", isOn: $model.iconsOnLeft)
            Divider()
            Text("Dock icons").font(editorialFont(14, relativeTo: .headline)).accessibilityAddTraits(.isHeader)
            ForEach(model.tabOrder, id: \.self) { feature in
                HStack {
                    Toggle(isOn: Binding(get: { model.enabledTabs.contains(feature) },
                                         set: { model.setTab(feature, enabled: $0) })) {
                        Label {
                            Text(feature.title)
                        } icon: {
                            LucideIcon(name: feature.lucideIcon, size: 15).foregroundStyle(.secondary)
                        }
                    }
                    .disabled(model.enabledTabs.count == 1 && model.enabledTabs.contains(feature))
                    Spacer()
                    Button { model.moveTab(feature, -1) } label: { LucideIcon(name: "close") }
                        .disabled(model.tabOrder.first == feature)
                        .help("Move \(feature.title) earlier")
                    Button { model.moveTab(feature, 1) } label: { LucideIcon(name: "down") }
                        .disabled(model.tabOrder.last == feature)
                        .help("Move \(feature.title) later")
                }
            }
            Divider()
            Text("Dashboard widgets").font(editorialFont(14, relativeTo: .headline)).accessibilityAddTraits(.isHeader)
            Text("Choose up to four widgets. Show their icons in the dock to use them on the dashboard.")
                                .foregroundStyle(.secondary)
            ForEach(NotchModel.availableWidgets, id: \.self) { feature in
                Toggle(isOn: Binding(get: { model.dashboardWidgets.contains(feature) },
                                     set: { model.setDashboardWidget(feature, enabled: $0) })) {
                    Label {
                            Text(feature.title)
                        } icon: {
                            LucideIcon(name: feature.lucideIcon, size: 15).foregroundStyle(.secondary)
                        }
                }
                .disabled(model.dashboardWidgets.count >= 4 && !model.dashboardWidgets.contains(feature))
            }
            if model.layout == .floating {
                Toggle("Show Files below the dashboard", isOn: $model.showsFloatingFiles)
                    .disabled(!model.enabledTabs.contains(.files))
            }
        }
        .font(.callout)
    }
}

private struct LayoutChoice: View {
    let layout: SelaLayout
    let selected: Bool
    let compact: Bool

    var body: some View {
        let tint = selected ? Color(red: 0.72, green: 0.83, blue: 0.90) : .white
        let shape = RoundedRectangle(cornerRadius: 17)
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(layout.title).font(editorialFont(compact ? 13 : 16, relativeTo: .headline))
                Spacer()
                LucideIcon(name: selected ? "circle-check" : "circle")
                    .foregroundStyle(selected ? tint : .secondary).accessibilityHidden(true)
            }
            GeometryReader { geometry in
                let width = geometry.size.width
                let floating = layout == .floating
                ZStack {
                    RoundedRectangle(cornerRadius: 9)
                        .fill(LinearGradient(colors: [Color(red: 0.10, green: 0.17, blue: 0.19),
                                                      Color(red: 0.16, green: 0.24, blue: 0.28)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                    VStack(spacing: 4) {
                        RoundedRectangle(cornerRadius: 4).fill(.black)
                            .frame(width: width * (floating ? 0.45 : 0.62), height: compact ? 20 : 39)
                        Capsule().fill(.white.opacity(0.34)).frame(width: width * 0.24, height: 3)
                        Spacer(minLength: 0)
                        if floating {
                            HStack(spacing: 3) {
                                RoundedRectangle(cornerRadius: 3).fill(.black.opacity(0.88)).frame(width: width * 0.21)
                                RoundedRectangle(cornerRadius: 3).fill(.black.opacity(0.88))
                                RoundedRectangle(cornerRadius: 3).fill(.black.opacity(0.88)).frame(width: width * 0.24)
                            }
                            .frame(height: compact ? 9 : 21).padding(.horizontal, 6)
                        }
                    }
                    .padding(.vertical, 5)
                }
            }
            .frame(height: compact ? 54 : 123)
            .accessibilityHidden(true)
            Text(layout == .floating ? "To-do, Clipboard and Files below" : "All widgets stay in the notch")
                .font(editorialFont(11, relativeTo: .caption)).foregroundStyle(.secondary)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(selected ? Color(red: 0.075, green: 0.114, blue: 0.145) : Color(white: 0.067), in: shape)
        .contentShape(shape)
    }
}

private struct DockIcon: View {
    let feature: NotchFeature
    let selected: Bool
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        LucideIcon(name: feature.lucideIcon, size: 17)
            .foregroundStyle(.white.opacity(selected || hovering ? 1 : 0.68))
            .frame(width: 38, height: 34)
            .background(.white.opacity(selected ? 0.18 : hovering ? 0.09 : 0), in: Capsule())
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.13), value: hovering)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.13), value: selected)
    }
}

private struct CompactMotion: NSViewRepresentable {
    let wave: Bool
    let tint: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeNSView(context: Context) -> CompactIndicatorView {
        let view = CompactIndicatorView()
        view.wantsLayer = true
        return view
    }

    func updateNSView(_ view: CompactIndicatorView, context: Context) {
        view.configure(wave: wave, tint: NSColor(tint).cgColor, animated: !reduceMotion)
    }

    static func dismantleNSView(_ view: CompactIndicatorView, coordinator: ()) {
        view.layer?.sublayers?.forEach { $0.removeAllAnimations() }
    }
}

private final class CompactIndicatorView: NSView {
    private var wave = false
    private var tint: CGColor?
    private var animated = false
    private var marks: [CALayer] = []

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func configure(wave: Bool, tint: CGColor, animated: Bool) {
        guard let layer, marks.isEmpty || self.wave != wave || self.tint != tint || self.animated != animated else { return }
        self.wave = wave
        self.tint = tint
        self.animated = animated
        marks.forEach { $0.removeFromSuperlayer() }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        marks = (0..<(wave ? 5 : 3)).map { index in
            let mark = CALayer()
            let width: CGFloat = wave ? 2 : 3.5
            mark.bounds = CGRect(x: 0, y: 0, width: width, height: wave ? 12 : width)
            mark.cornerRadius = width / 2
            mark.backgroundColor = tint
            if wave {
                mark.setAffineTransform(CGAffineTransform(scaleX: 1, y: [0.35, 0.68, 1, 0.68, 0.35][index]))
            } else {
                mark.opacity = [1, 0.65, 0.35][index]
            }
            layer.addSublayer(mark)
            if animated {
                let pulse = CAKeyframeAnimation(keyPath: wave ? "transform.scale.y" : "opacity")
                pulse.values = wave ? [0.28, 0.80, 0.42, 1, 0.28] : [0.28, 1, 0.28, 0.28]
                pulse.duration = wave ? 0.9 : 1.05
                pulse.timeOffset = Double(index) * 0.16
                pulse.repeatCount = .infinity
                mark.add(pulse, forKey: "compactActivity")
            }
            return mark
        }
        CATransaction.commit()
        needsLayout = true
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let spacing: CGFloat = wave ? 4 : 6
        for (index, mark) in marks.enumerated() {
            let offset = (CGFloat(index) - CGFloat(marks.count - 1) / 2) * spacing
            mark.position = CGPoint(x: bounds.midX + offset, y: bounds.midY)
        }
        CATransaction.commit()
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
                    LucideIcon(name: finished ? "check" : feature.lucideIcon, size: 12)
                        .foregroundStyle(finished ? doneTint : feature.accent)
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

extension View {
    func panelField() -> some View {
        textFieldStyle(.plain)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 9))
    }

    func countdown(tint: Color, compact: Bool) -> some View {
        font(editorialFont(compact ? 49 : 71, relativeTo: .largeTitle))
            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.65).foregroundStyle(tint)
    }

    func glassControl(tint: Color, prominent: Bool) -> some View {
        background {
            Capsule().fill(LinearGradient(colors: [tint.opacity(prominent ? 0.26 : 0.085), .white.opacity(0.035)],
                                          startPoint: .topLeading, endPoint: .bottomTrailing))
        }
    }

    func panelCard(padding: CGFloat = 14) -> some View {
        let shape = RoundedRectangle(cornerRadius: 19)
        return frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(padding)
            .background {
                shape.fill(LinearGradient(colors: [Color(red: 0.064, green: 0.073, blue: 0.083),
                                                    Color(red: 0.044, green: 0.050, blue: 0.058)],
                                          startPoint: .top, endPoint: .bottom))
            }
    }
}

struct GlassAction: ButtonStyle {
    var tint: Color = .white
    var prominent = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(editorialFont(11, relativeTo: .caption))
            .padding(.horizontal, 12).padding(.vertical, 6)
            .foregroundStyle(tint)
            .glassControl(tint: tint, prominent: prominent || configuration.isPressed)
            .opacity(isEnabled ? 1 : 0.45)
    }
}

private struct PlaybackLine: View {
    let fraction: Double
    let tint: Color

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(tint.opacity(0.20))
                Capsule().fill(tint).frame(width: geometry.size.width * min(1, max(0, fraction)))
            }
        }
        .frame(height: 2)
        .accessibilityHidden(true)
    }
}

private func playbackTime(_ duration: Double) -> String {
    let seconds = Int(max(0, duration))
    return String(format: "%d:%02d", seconds / 60, seconds % 60)
}

private struct DashboardPane: View {
    @ObservedObject var music: MusicLibrary
    @ObservedObject var calendar: NotchCalendar
    @ObservedObject var history: ClipboardHistory
    @ObservedObject var notes: LocalNotes
    @ObservedObject var timer: PomodoroTimer
    @ObservedObject var todos: LocalTodos
    let widgets: [NotchFeature]
    let compact: Bool
    let choose: (NotchFeature) -> Void
    let openLyrics: () -> Void
    let newTodo: () -> Void
    let configure: () -> Void

    var body: some View {
        if widgets.isEmpty {
            VStack(spacing: 9) {
                Text("Choose what to show on your dashboard.").font(.callout).foregroundStyle(.secondary)
                Button("Edit Widgets", action: configure)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .panelCard()
        } else if compact, Set(widgets) == Set([.music, .calendar]) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    nowPlaying(artworkSize: 50).panelCard(padding: 10)
                        .frame(height: 72)
                    CalendarAgenda(calendar: calendar, compact: true)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                CalendarMonthGrid(calendar: calendar, compact: true)
                    .panelCard(padding: 11)
            }
        } else {
            GeometryReader { shelf in
                let spacing: CGFloat = 12
                let standard: [NotchFeature] = [.music, .calendar, .clipboard, .todo]
                let arranged = Set(widgets) == Set(standard) ? standard : widgets
                let count = min(arranged.count, 3)
                let contentWidth = max(0, shelf.size.width - spacing * CGFloat(count - 1))
                let proportional = arranged == standard
                let artworkSize = min(140, max(55, shelf.size.height - 147))
                HStack(alignment: .top, spacing: spacing) {
                    ForEach(arranged.prefix(arranged.count == 4 ? 2 : arranged.count), id: \.self) { feature in
                        let ratio = proportional ? (feature == .music ? 0.30 : 0.33) : 1.0 / CGFloat(count)
                        widget(feature, artworkSize: artworkSize).frame(width: contentWidth * ratio)
                    }
                    if arranged.count == 4 {
                        VStack(spacing: spacing) {
                            ForEach(arranged.suffix(2), id: \.self) { feature in
                                widget(feature, artworkSize: 44)
                            }
                        }
                        .frame(width: contentWidth * (proportional ? 0.37 : 1.0 / CGFloat(count)))
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func widget(_ feature: NotchFeature, artworkSize: CGFloat) -> some View {
        switch feature {
        case .music:
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 7) {
                    LucideIcon(name: "music", size: 15).foregroundStyle(musicProvider.accent)
                    Text("Now Playing").font(editorialFont(13, relativeTo: .headline))
                }
                nowPlaying(artworkSize: min(artworkSize, compact ? 42 : 140))
            }
            .panelCard(padding: 12)
        case .calendar:
            VStack(alignment: .leading, spacing: 8) {
                CalendarMonthGrid(calendar: calendar, compact: true)
                Divider()
                CalendarAgenda(calendar: calendar, compact: true)
            }
            .panelCard(padding: 12)
        case .clipboard:
            ClipboardWidget(history: history, compact: true) { choose(.clipboard) }
        case .notes:
            section(feature, title: feature.title, tint: noteTint) {
                if let note = notes.notes.first {
                    Text(note.title).font(.headline).lineLimit(1)
                    let preview = note.text.prefix(800).split(maxSplits: 1, whereSeparator: \.isNewline)
                        .dropFirst().first?.drop(while: \.isNewline)
                    if let preview, !preview.isEmpty {
                        Text(preview).font(.callout).foregroundStyle(.secondary).lineLimit(7)
                    }
                } else {
                    description(notes.error ?? "Open Notes to start writing.")
                }
            }
        case .pomodoro:
            section(feature, title: feature.title, tint: focusTint) {
                if let reading = timer.reading, let session = timer.session {
                    Text(session.mode.rawValue).font(.callout).foregroundStyle(.secondary)
                    PomodoroCountdown(reading: reading).font(.system(size: 35, weight: .medium, design: .rounded))
                    Button(session.pausedSeconds == nil ? "Pause" : "Resume", action: timer.togglePause)
                } else {
                    description(timer.finished.map { "\($0.rawValue) session complete." } ?? "No active session.")
                    Button("Start 25 min") { timer.start(.focus, minutes: 25) }
                }
            }
        case .todo:
            section(feature, title: feature.title, tint: todoTint) { TodoPreview(store: todos) }
        default:
            EmptyView()
        }
    }

    private var musicProvider: MusicProvider { music.playingProvider ?? music.provider }

    private func section<Content: View>(_ feature: NotchFeature, title: String, tint: Color,
                                        @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                LucideIcon(name: feature.lucideIcon, size: 14).foregroundStyle(tint)
                Text(title).font(editorialFont(13, relativeTo: .headline)).lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button {
                    if feature == .todo { newTodo() }
                    else { choose(feature) }
                } label: {
                    LucideIcon(name: feature == .todo ? "plus" : "open", size: 12).frame(width: 23, height: 23)
                        .glassControl(tint: tint, prominent: false)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help(feature == .todo ? "New task" : "Open " + feature.title)
                .accessibilityLabel(feature == .todo ? "New task" : "Open " + feature.title)
            }
            content()
        }
        .panelCard(padding: 10)
    }

    private func nowPlaying(artworkSize: CGFloat) -> some View {
        let provider = musicProvider
        let canControl = provider == .youtube || music.connected.contains(provider)
        return Group {
            if let track = music.tracks[provider] {
                if compact {
                    HStack(spacing: 9) {
                        Button(action: openPlayer) { TrackArtwork(track: track, size: artworkSize, radius: 9) }
                            .buttonStyle(.plain).accessibilityLabel("Open Music")
                        VStack(alignment: .leading, spacing: 4) {
                            trackText(track, provider: provider)
                            if track.duration > 0 {
                                if track.playing {
                                    TimelineView(.periodic(from: .now, by: 1)) { playbackProgress(track, at: $0.date) }
                                } else {
                                    playbackProgress(track, at: .now)
                                }
                            }
                        }
                        if canControl { playbackButton(track, provider: provider) }
                    }
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        TrackArtwork(track: track, size: artworkSize, radius: 13)
                            .frame(maxWidth: .infinity)
                        Spacer(minLength: 0)
                        trackText(track, provider: provider)
                        HStack(spacing: 8) {
                            if canControl { playbackButton(track, provider: provider) }
                            shortcut(icon: "open", label: "Open Music", tint: provider.accent, action: openPlayer)
                            shortcut(icon: "notes", label: "Open Lyrics", tint: provider.accent, action: openLyrics)
                        }
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Text(provider.title).font(editorialFont(14, relativeTo: .headline))
                    description(music.errors[provider] ?? (music.loading.contains(provider) ? "Reading playback…" : "No track playing"))
                    if !canControl {
                        Button("Connect") { music.enable(provider) }.buttonStyle(GlassAction(tint: provider.accent))
                    } else if provider == .apple {
                        Button("Play") { music.run(.play, provider: provider, userInitiated: true) }
                            .buttonStyle(GlassAction(tint: provider.accent))
                            .disabled(music.controlling.contains(provider))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
        }
    }

    private func trackText(_ track: Track, provider: MusicProvider) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(track.title).font(editorialFont(compact ? 14 : 21, relativeTo: .headline))
                .lineLimit(compact ? 1 : 2)
            Text([track.artist, provider.title].filter { !$0.isEmpty }.joined(separator: " · "))
                .font(editorialFont(10, relativeTo: .caption)).lineLimit(1).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func playbackProgress(_ track: Track, at date: Date) -> some View {
        PlaybackLine(fraction: track.position(at: date) / track.duration, tint: musicProvider.accent)
    }

    private func openPlayer() {
        if music.provider != musicProvider { music.select(musicProvider) }
        choose(.music)
    }

    private func playbackButton(_ track: Track, provider: MusicProvider) -> some View {
        let command: MusicCommand = provider == .apple ? (track.playing ? .pause : .play) : .toggle
        let label = track.playing ? "Pause" : "Play"
        return shortcut(icon: track.playing ? "pause" : "play", label: label, tint: provider.accent) {
            music.run(command, provider: provider, userInitiated: true)
        }
        .disabled(music.controlling.contains(provider))
    }

    private func shortcut(icon: String, label: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            LucideIcon(name: icon, size: 13).foregroundStyle(tint)
                .frame(width: 32, height: 32).glassControl(tint: tint, prominent: false)
        }
        .buttonStyle(.plain).accessibilityLabel(label).help(label)
    }

    private func description(_ message: String) -> some View {
        Text(message).font(.caption).foregroundStyle(.secondary)
    }
}

private struct CalendarPane: View {
    @ObservedObject var calendar: NotchCalendar
    let compact: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 13) {
            if compact {
                CalendarAgenda(calendar: calendar, compact: true).panelCard(padding: 12)
            }
            CalendarMonthGrid(calendar: calendar, compact: compact)
                .panelCard(padding: 12)
            if !compact { CalendarAgenda(calendar: calendar).panelCard() }
        }
    }
}

private struct CalendarMonthGrid: View {
    @ObservedObject var calendar: NotchCalendar
    var compact = false
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 3), count: 7)
    private var dayHeight: CGFloat { compact ? 17 : 25 }

    var body: some View {
        VStack(spacing: compact ? 4 : 7) {
            HStack(spacing: 4) {
                Text(calendar.month.formatted(.dateTime.month(.wide).year()))
                    .font(editorialFont(compact ? 12 : 15, relativeTo: .headline))
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                monthButton("back", "Previous month", -1)
                monthButton("chev", "Next month", 1)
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
                        let hasEvents = !calendar.events(on: day).isEmpty
                        Button {
                            calendar.select(day)
                        } label: {
                            ZStack(alignment: .bottom) {
                                if selected { Circle().fill(calendarTint).frame(width: dayHeight, height: dayHeight) }
                                Text(day.formatted(.dateTime.day()))
                                    .font(editorialFont(compact ? 11 : 13, relativeTo: .caption))
                                    .frame(height: dayHeight)
                                if hasEvents, !selected {
                                    Circle().fill(calendarTint).frame(width: 3, height: 3).offset(y: 1)
                                }
                            }
                            .frame(maxWidth: .infinity).frame(height: dayHeight)
                            .foregroundStyle(dayColor(day, selected: selected))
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

    private func dayColor(_ day: Date, selected: Bool) -> Color {
        if selected { return .black }
        let systemCalendar = Calendar.current
        if systemCalendar.isDate(day, inSameDayAs: calendar.today) { return calendarTint }
        let weekday = systemCalendar.component(.weekday, from: day)
        return weekday == 1 || weekday == 7 ? Color(white: 0.68) : .white
    }

    private func monthButton(_ symbol: String, _ label: String, _ offset: Int) -> some View {
        Button { calendar.changeMonth(offset) } label: {
            LucideIcon(name: symbol, size: 16).foregroundStyle(calendarTint).frame(width: 20, height: 20)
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
                .font(editorialFont(compact ? 12 : 16, relativeTo: .headline))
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
                                HStack(spacing: 7) {
                                    Capsule().fill(calendarTint).frame(width: 2, height: 14)
                                    Text(event.allDay ? "All day" : event.starts.formatted(date: .omitted, time: .shortened))
                                        .font(.caption2.monospacedDigit()).foregroundStyle(calendarTint)
                                        .fixedSize()
                                    Text(event.title).font(editorialFont(compact ? 11 : 13, relativeTo: .callout))
                                        .lineLimit(compact ? 1 : 2)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(compact ? 6 : 7)
                                .background(calendarTint.opacity(0.10), in: RoundedRectangle(cornerRadius: 7))
                            }
                        }
                    }
                }
            } else {
                if let message = calendar.message {
                    Text(message).font(compact ? .caption : .callout).foregroundStyle(.secondary)
                }
                if calendar.access == .denied || calendar.access == .restricted {
                    Button("Open Calendar Settings", action: calendar.openSettings).buttonStyle(GlassAction(tint: calendarTint))
                } else {
                    Button(calendar.requesting ? "Connecting…" : "Connect Calendar", action: calendar.request)
                        .buttonStyle(GlassAction(tint: calendarTint))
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

private struct PanelSearch: View {
    let title: String
    @Binding var query: String
    var dismiss: (() -> Void)?
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 6) {
            LucideIcon(name: "search", size: 13).foregroundStyle(.secondary)
            TextField(title, text: $query)
                .textFieldStyle(.plain).focused($focused)
                .onAppear { if dismiss != nil { focused = true } }
                .onKeyPress(.escape) {
                    guard dismiss != nil || !query.isEmpty else { return .ignored }
                    clear()
                    return .handled
                }
            if !query.isEmpty || dismiss != nil {
                Button(action: clear) {
                    LucideIcon(name: "x", size: 12).frame(width: 20, height: 20).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(dismiss == nil ? "Clear search" : "Close search")
            }
        }
        .font(.callout)
        .padding(.leading, 10).padding(.trailing, 6)
        .frame(height: 27)
        .glassControl(tint: .white, prominent: false)
    }

    private func clear() {
        query = ""
        dismiss?()
    }
}

private struct ClipboardPane: View {
    private enum Filter: String, CaseIterable {
        case all = "All", pinned = "Pinned", text = "Text", links = "Links", images = "Images"

        func matches(_ item: ClipboardHistory.Item) -> Bool {
            switch self {
            case .all: true
            case .pinned: item.pinned == true
            case .text: item.kind == .text
            case .links: item.kind == .link
            case .images: item.kind == .image
            }
        }
    }

    @ObservedObject var history: ClipboardHistory
    @State private var filter = Filter.all

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                if !history.items.isEmpty {
                    PanelSearch(title: "Search clipboard", query: $history.query)
                        .frame(minWidth: 110)
                    ForEach(Filter.allCases, id: \.self) { option in
                        Button(option.rawValue) { filter = option }
                            .buttonStyle(GlassAction(tint: filter == option ? .white : clipboardTint, prominent: filter == option))
                            .accessibilityAddTraits(filter == option ? .isSelected : [])
                    }
                }
                Toggle("History", isOn: Binding(get: { history.enabled }, set: history.setEnabled))
                    .toggleStyle(.switch).controlSize(.small)
                    .accessibilityLabel("Clipboard history")
                if !history.items.isEmpty {
                    Button("Clear…") { history.confirmClear = true }.buttonStyle(GlassAction())
                }
            }
            if let error = history.error {
                Text(error).font(.caption).foregroundStyle(panelTint)
            }
            if history.items.isEmpty {
                Text(history.enabled ? "Copy text, a link, or a screenshot to see it here." : "Turn on history to keep up to 50 items for 24 hours.")
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                let items = history.orderedItems.filter { filter.matches($0) && $0.matches(history.query) }
                if items.isEmpty {
                    Text(filter == .pinned && history.query.isEmpty ? "Pinned items stay here." : "No matching items.")
                        .font(.callout).foregroundStyle(.secondary)
                } else {
                    ScrollView {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 288), spacing: 7)], spacing: 6) {
                            ForEach(items) { item in clipboardRow(item) }
                        }
                    }
                }
            }
        }
        .confirmationDialog("Clear clipboard history?", isPresented: $history.confirmClear) {
            Button("Clear all items", role: .destructive, action: history.clear)
        } message: {
            Text("This also removes pinned items.")
        }
        .panelCard(padding: 11)
    }

    private func clipboardRow(_ item: ClipboardHistory.Item) -> some View {
        let pinned = item.pinned == true
        let pinLabel = pinned ? "Unpin clipboard item" : "Pin clipboard item"
        return HStack(spacing: 7) {
            Button {
                history.copy(item)
            } label: {
                HStack(spacing: 9) {
                    if let thumbnail = history.thumbnail(item) {
                        Image(nsImage: thumbnail).resizable().scaledToFit().frame(width: 34, height: 24)
                    } else {
                        LucideIcon(name: item.lucideIcon, size: 13).foregroundStyle(clipboardTint).frame(width: 24)
                    }
                    Text(item.text ?? "Screenshot").font(editorialFont(12, relativeTo: .callout)).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).help("Copy to clipboard")
            Button { history.togglePin(item.id) } label: {
                LucideIcon(name: "pin", size: 13)
                    .foregroundStyle(pinned ? panelTint : .secondary)
                    .frame(width: 24, height: 24).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityLabel(pinLabel).help(pinLabel)
            Button { history.remove(item.id) } label: {
                LucideIcon(name: "x", size: 13).frame(width: 24, height: 24).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityLabel("Remove clipboard item").help("Remove")
        }
        .font(.callout).padding(.horizontal, 6).padding(.vertical, 4)
        .background(.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 8))
    }
}

private extension ClipboardHistory.Item {
    var lucideIcon: String {
        switch kind {
        case .link: "link"
        case .image: "file"
        case .text: "clip"
        }
    }

    var swatch: (hex: String, fill: Color, ink: Color)? {
        guard kind == .text, let text else { return nil }
        let hex = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let digits = hex.dropFirst()
        guard hex.first == "#", digits.utf8.count == 6, digits.utf8.allSatisfy({
            (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0)
        }), let value = UInt32(digits, radix: 16) else { return nil }
        let red = Double(value >> 16) / 255
        let green = Double(value >> 8 & 255) / 255
        let blue = Double(value & 255) / 255
        let linear = [red, green, blue].map { channel in
            channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
        }
        let luminance = linear[0] * 0.2126 + linear[1] * 0.7152 + linear[2] * 0.0722
        return (hex.uppercased(), Color(red: red, green: green, blue: blue), luminance > 0.179 ? .black : .white)
    }
}

@MainActor
struct FloatingShelfView: View {
    @ObservedObject var model: NotchModel

    var body: some View {
        GeometryReader { geometry in
            let widgets = model.shelfWidgets
            let width = max(0, geometry.size.width - CGFloat(widgets.count - 1) * 14)
            let todoWidth = widgets.contains(.todo) ? (widgets.count == 1 ? width : width * 0.24) : 0
            HStack(spacing: 14) {
                if widgets.contains(.todo) {
                    VStack(alignment: .leading, spacing: 9) {
                        HStack {
                            VStack(alignment: .leading, spacing: 1) {
                                Text("To-do").font(editorialFont(19, relativeTo: .title3))
                                Text("Today").font(.caption).foregroundStyle(todoTint)
                            }
                            Spacer()
                            Button(action: model.composeTodo) {
                                LucideIcon(name: "plus", size: 14).foregroundStyle(todoTint)
                                    .frame(width: 32, height: 32).glassControl(tint: todoTint, prominent: false)
                            }
                            .buttonStyle(.plain).accessibilityLabel("New task")
                        }
                        TodoPreview(store: model.todos, spacious: true)
                    }
                    .panelCard(padding: 15)
                    .frame(width: todoWidth)
                }
                if widgets.contains(.clipboard) {
                    ClipboardWidget(history: model.clipboard)
                        .frame(width: (width - todoWidth) * (widgets.contains(.files) ? 0.57 : 1))
                }
                if widgets.contains(.files) {
                    FileWidget(shelf: model.shelf)
                        .overlay {
                            if model.draggingFiles {
                                Text("Release to add files")
                                    .font(.headline).foregroundStyle(fileTint)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                                    .background(Color(white: 0.08).opacity(0.95), in: RoundedRectangle(cornerRadius: 19))
                                    .allowsHitTesting(false)
                            }
                        }
                }
            }
        }
        .environment(\.colorScheme, .dark)
    }
}

struct ShelfPages {
    let rows: Int
    let width: CGFloat
    let capacity: Int
    let count: Int

    init(size: CGSize, items: Int, compact: Bool, feature: NotchFeature) {
        let minimum: CGFloat = compact ? 180 : (feature == .files ? 128 : 140)
        let columns = max(1, Int((size.width + 8) / (minimum + 8)))
        width = max(0, (size.width + 8) / CGFloat(columns) - 8)
        rows = compact ? max(1, Int((size.height - 33) / 22)) : 1
        capacity = columns * rows
        count = (items + capacity - 1) / capacity
    }
}

private struct DashboardStrip<Item: Identifiable, Notice: View, Card: View>: View {
    let feature: NotchFeature
    let items: [Item]
    @Binding var query: String
    var compact = false
    var open: (() -> Void)?
    @ViewBuilder var notice: () -> Notice
    @ViewBuilder var card: (Item) -> Card
    @State private var searching = false
    @State private var page: Int? = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geometry in
            let pages = ShelfPages(size: geometry.size, items: items.count, compact: compact, feature: feature)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 5) {
                    if searching {
                        PanelSearch(title: "Search \(feature.title.lowercased())", query: $query) { searching = false }
                    } else {
                        if compact, geometry.size.width > 205 { LucideIcon(name: feature.lucideIcon, size: 14) }
                        Text(feature.title)
                            .font(editorialFont(compact ? 13 : 19, relativeTo: compact ? .headline : .title3))
                            .lineLimit(1).minimumScaleFactor(0.83).accessibilityAddTraits(.isHeader)
                        Spacer(minLength: 0)
                        if !compact, pages.count > 1 {
                            Text("\((page ?? 0) + 1) / \(pages.count)")
                                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                .padding(.trailing, 4)
                        }
                        control("search", "Search \(feature.title.lowercased())") { searching = true }
                    }
                    if pages.count > 1 {
                        let current = page ?? 0
                        control("back", "Previous \(feature.title.lowercased()) page") { move(to: current - 1) }
                            .disabled(current <= 0)
                        control("chev", "Next \(feature.title.lowercased()) page") { move(to: current + 1) }
                            .disabled(current >= pages.count - 1)
                    }
                    if let open, !searching { control("open", "Open \(feature.title)", action: open) }
                }
                .frame(height: 27)
                notice()
                if !items.isEmpty {
                    ScrollView(.horizontal) {
                        LazyHStack(spacing: 0) {
                            ForEach(0..<pages.count, id: \.self) { index in
                                LazyHGrid(rows: Array(repeating: GridItem(.flexible(), spacing: 2), count: pages.rows), spacing: 8) {
                                    ForEach(items.dropFirst(index * pages.capacity).prefix(pages.capacity)) { item in
                                        card(item).frame(width: pages.width)
                                    }
                                }
                                .frame(width: geometry.size.width, alignment: .leading)
                            }
                        }
                        .scrollTargetLayout()
                    }
                    .scrollIndicators(.hidden)
                    .scrollTargetBehavior(.paging)
                    .scrollPosition(id: $page)
                    // SwiftUI can leave the first page blank when filtering removes the visible page.
                    .id(pages.count)
                } else if !query.isEmpty {
                    Text("No matching items.").font(.callout).foregroundStyle(.secondary)
                }
            }
            .onChange(of: query) { page = 0 }
            .onChange(of: pages.count) { page = max(0, min(page ?? 0, pages.count - 1)) }
        }
        .panelCard(padding: compact ? 10 : 13)
    }

    private func move(to index: Int) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.23)) { page = index }
    }

    private func control(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            LucideIcon(name: icon, size: compact ? 13 : 15)
                .frame(width: compact ? 22 : 27, height: compact ? 22 : 27)
                .glassControl(tint: .white, prominent: false)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel(label).help(label)
    }
}

private struct ClipboardWidget: View {
    @ObservedObject var history: ClipboardHistory
    var compact = false
    var open: (() -> Void)?
    @State private var query = ""
    @State private var copiedItem: UUID?

    var body: some View {
        DashboardStrip(feature: .clipboard, items: history.orderedItems.filter { $0.matches(query) },
                       query: $query, compact: compact, open: open) {
            if !history.enabled {
                Button("Enable History") { history.setEnabled(true) }.buttonStyle(GlassAction())
            } else if history.items.isEmpty && query.isEmpty {
                Text("Copy text, a link, or a screenshot.").font(.callout).foregroundStyle(.secondary)
            }
            if let error = history.error { Text(error).font(.caption).foregroundStyle(panelTint) }
        } card: { item in
            Button {
                history.copy(item)
                copiedItem = item.id
            } label: {
                if compact { compactPreview(item) } else { preview(item) }
            }
            .buttonStyle(.plain).help(copiedItem == item.id ? "Copied" : "Copy to clipboard")
        }
    }

    private func compactPreview(_ item: ClipboardHistory.Item) -> some View {
        HStack(spacing: 6) {
            if let thumbnail = history.thumbnail(item) {
                Image(nsImage: thumbnail).resizable().scaledToFit().frame(width: 17, height: 15)
            } else {
                LucideIcon(name: item.lucideIcon, size: 12).frame(width: 17)
            }
            Text(item.text ?? "Screenshot").lineLimit(1)
            Spacer(minLength: 0)
            if copiedItem == item.id {
                LucideIcon(name: "check", size: 12).foregroundStyle(doneTint)
            } else if item.pinned == true {
                LucideIcon(name: "pin", size: 11).foregroundStyle(panelTint)
            }
        }
        .font(editorialFont(11, relativeTo: .caption))
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
    }

    private func preview(_ item: ClipboardHistory.Item) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14)
        let swatch = item.swatch
        return VStack(alignment: .leading, spacing: 6) {
            if let thumbnail = history.thumbnail(item) {
                Color.clear.overlay { Image(nsImage: thumbnail).resizable().scaledToFill() }
                    .clipped().clipShape(RoundedRectangle(cornerRadius: 9))
            } else if let swatch {
                Text(swatch.hex).font(editorialFont(16, relativeTo: .headline)).foregroundStyle(swatch.ink)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(swatch.fill, in: RoundedRectangle(cornerRadius: 9))
            } else if item.kind == .link {
                VStack(spacing: 5) {
                    LucideIcon(name: "link", size: 16).foregroundStyle(fileTint)
                    Text(item.text ?? "Link").lineLimit(2).multilineTextAlignment(.center)
                }
                .font(editorialFont(12, relativeTo: .caption))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Text(item.text ?? "Screenshot")
                    .font(editorialFont(13, relativeTo: .callout)).lineLimit(4)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            HStack(spacing: 5) {
                Circle().fill(swatch?.fill ?? (item.kind == .text ? .white : fileTint)).frame(width: 4, height: 4)
                Text(swatch == nil ? item.kind.rawValue.capitalized : "Color")
                    .font(.caption2).foregroundStyle(.secondary)
                Spacer()
                if copiedItem == item.id { LucideIcon(name: "check", size: 12).foregroundStyle(doneTint) }
                if item.pinned == true { LucideIcon(name: "pin", size: 10).foregroundStyle(panelTint) }
            }
        }
        .padding(9)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(white: 0.095), in: shape)
        .contentShape(shape)
    }
}

private struct TodoPreview: View {
    @ObservedObject var store: LocalTodos
    var spacious = false

    var body: some View {
        if let error = store.error {
            Text(error).font(.caption).foregroundStyle(.secondary)
        } else if store.preview.isEmpty {
            Text("No open tasks for today.").font(.caption).foregroundStyle(.secondary)
        } else {
            VStack(alignment: .leading, spacing: spacious ? 7 : 3) {
                ForEach(store.preview) { item in
                    HStack(spacing: 7) {
                        TodoCheck(item: item) { store.toggle(item.id) }
                        Text(item.title).font(editorialFont(spacious ? 13 : 11, relativeTo: .caption)).lineLimit(1)
                    }
                }
            }
        }
    }
}

private struct TodoCheck: View {
    let item: LocalTodos.Item
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            LucideIcon(name: item.done ? "circle-check" : "circle", size: 16)
                .foregroundStyle(item.done ? todoTint : .white.opacity(0.6))
                .frame(width: 22, height: 22).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.done ? "Reopen \(item.title)" : "Complete \(item.title)")
    }
}

private struct TodoPane: View {
    private enum Filter: String, CaseIterable { case today = "Today", all = "All", completed = "Completed" }

    @ObservedObject var store: LocalTodos
    @Binding var opensComposer: Bool
    @State private var filter = Filter.today
    @State private var title = ""
    @State private var editing: LocalTodos.Item?
    @State private var adding = false
    @State private var dated = false
    @State private var date = Date.now
    @FocusState private var editingTitle: Bool

    private var reminderAction: String {
        if store.requesting { return "Connecting…" }
        if store.needsAccess { return "Allow Reminders" }
        if store.reminderError != nil { return "Retry sync" }
        return store.listID == nil ? "Sync Reminders" : "Reminders"
    }

    private var visible: [LocalTodos.Item] {
        store.items.filter { item in
            switch filter {
            case .today: item.isToday
            case .all: true
            case .completed: item.done
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                ForEach(Filter.allCases, id: \.self) { option in
                    Button(option.rawValue) { filter = option }
                        .buttonStyle(GlassAction(tint: filter == option ? todoTint : .white, prominent: filter == option))
                        .accessibilityAddTraits(filter == option ? .isSelected : [])
                }
                Spacer()
                Button { store.connectReminders() } label: {
                    HStack(spacing: 6) {
                        LucideIcon(name: "refresh", size: 12)
                        Text(reminderAction)
                    }
                }
                .buttonStyle(GlassAction(tint: store.listID == nil ? .white : todoTint))
                .disabled(store.requesting || !store.loaded)
                .accessibilityLabel(reminderAction == "Reminders" ? "Sync Reminders" : reminderAction)
                .help(store.listID == nil ? "Sync existing and new tasks with a dedicated Sela list in Reminders" :
                            "Sync changes with the Sela list in Reminders")
                Button { edit(nil) } label: {
                    LucideIcon(name: "plus", size: 15).foregroundStyle(todoTint)
                        .frame(width: 31, height: 31).glassControl(tint: todoTint, prominent: true)
                }
                .buttonStyle(.plain).accessibilityLabel("New task").help("New task")
            }
            if adding {
                HStack {
                    TextField("Task title", text: $title).panelField().focused($editingTitle).onSubmit(save)
                    Toggle("Due date", isOn: $dated).toggleStyle(.switch).controlSize(.small).fixedSize()
                    if dated {
                        DatePicker("Due date", selection: $date, displayedComponents: .date).labelsHidden().fixedSize()
                    }
                    Button("Save", action: save).disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    Button("Cancel") { adding = false }
                }
                .buttonStyle(GlassAction(tint: todoTint))
            }
            if let error = store.error {
                HStack {
                    Text(error).font(.caption).foregroundStyle(.secondary)
                    if !store.loaded { Button("Retry", action: store.load).buttonStyle(GlassAction()) }
                }
            } else if store.needsAccess {
                Text("Allow Reminders in System Settings to sync. Tasks are saved locally.")
                    .font(.caption).foregroundStyle(.secondary)
            } else if let message = store.reminderError {
                HStack {
                    Text(message).font(.caption).foregroundStyle(.secondary)
                    if store.missingList {
                        Button("Use a new Sela list") { store.connectReminders(newList: true) }
                            .buttonStyle(GlassAction()).disabled(store.requesting)
                    }
                }
            }
            if visible.isEmpty {
                Text("No tasks in this view.").font(.callout).foregroundStyle(.secondary)
            } else {
                ScrollView {
                    LazyVStack(spacing: 5) {
                        ForEach(visible) { item in
                            HStack(spacing: 7) {
                                TodoCheck(item: item) { store.toggle(item.id) }
                                Button { edit(item) } label: {
                                    Text(item.title).font(editorialFont(13, relativeTo: .callout))
                                        .strikethrough(item.done).lineLimit(1)
                                }
                                .buttonStyle(.plain).help("Edit task")
                                Spacer(minLength: 4)
                                if let due = item.due {
                                    Text(due.formatted(date: .abbreviated, time: .omitted))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Button { store.remove(item.id) } label: {
                                    LucideIcon(name: "trash", size: 14).foregroundStyle(.secondary)
                                        .frame(width: 24, height: 24).contentShape(Rectangle())
                                }
                                .buttonStyle(.plain).accessibilityLabel("Remove \(item.title)")
                                .help(item.reminderID == nil ? "Remove task" : "Remove from To-do and Reminders")
                            }
                            .padding(.vertical, 5).padding(.horizontal, 3)
                        }
                    }
                }
            }
        }
        .panelCard()
        .onChange(of: opensComposer, initial: true) { _, open in
            if open {
                edit(nil)
                opensComposer = false
            }
        }
    }

    private func edit(_ item: LocalTodos.Item?) {
        editing = item
        title = item?.title ?? ""
        dated = item?.due != nil
        date = item?.due ?? .now
        adding = true
        editingTitle = true
    }

    private func save() {
        let current = editing.flatMap { original in store.items.first { $0.id == original.id } }
        let updatedTitle = title == editing?.title ? current?.title ?? title : title
        var due = dated ? date : nil
        if let current, due == editing?.due { due = current.due }
        guard store.save(id: current?.id, title: updatedTitle, due: due) else { return }
        if filter == .completed, editing == nil { filter = .all }
        adding = false
    }
}

private struct FileWidget: View {
    @ObservedObject var shelf: FileShelf
    @State private var query = ""

    var body: some View {
        DashboardStrip(feature: .files, items: shelf.items.filter { $0.matches(query) }, query: $query) {
            if shelf.items.isEmpty && query.isEmpty {
                Label {
                    Text("Drop files here").font(.callout)
                } icon: {
                    LucideIcon(name: "files", size: 18)
                }
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 14))
            }
            if let error = shelf.error { Text(error).font(.caption).foregroundStyle(panelTint) }
        } card: { item in
            FileTile(shelf: shelf, item: item)
        }
    }
}

private struct ShelfPane: View {
    @ObservedObject var shelf: FileShelf
    let hovering: Bool
    @State private var query = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 12) {
                PanelSearch(title: "Search files", query: $query)
                Text("Drop files here or drag a tile out to copy").font(.caption).foregroundStyle(.secondary)
                    .fixedSize()
            }
            if let error = shelf.error { Text(error).font(.caption).foregroundStyle(panelTint) }
            if shelf.items.isEmpty || hovering {
                VStack(spacing: 9) {
                    LucideIcon(name: "files", size: 27).foregroundStyle(fileTint)
                    Text(hovering ? "Release to add to the tray" : "Drag files into the tray")
                        .font(editorialFont(13, relativeTo: .callout)).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(hovering ? fileTint.opacity(0.11) : .white.opacity(0.025), in: RoundedRectangle(cornerRadius: 14))
            } else {
                let items = shelf.items.filter { $0.matches(query) }
                if items.isEmpty {
                    Text("No matching files.").font(.callout).foregroundStyle(.secondary)
                } else {
                    ScrollView {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 8)], spacing: 8) {
                            ForEach(items) { item in
                                FileTile(shelf: shelf, item: item).frame(height: 80)
                            }
                        }
                    }
                }
            }
        }
        .panelCard(padding: 11)
    }
}

private struct FileTile: View {
    let shelf: FileShelf
    let item: FileShelf.Item

    var body: some View {
        let url = item.resolvedURL
        let name = url.lastPathComponent
        VStack(spacing: 3) {
            VStack(spacing: 4) {
                LucideIcon(name: url.hasDirectoryPath ? "files" : "file", size: 21).foregroundStyle(fileTint)
                Text(name).font(editorialFont(12, relativeTo: .caption)).lineLimit(1).truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .overlay { FileDragHandle(url: url) }
            .help(name)

            HStack(spacing: 9) {
                Button { shelf.reveal(item) } label: {
                    LucideIcon(name: "files", size: 13).frame(width: 25, height: 23).contentShape(Rectangle())
                }
                .accessibilityLabel("Reveal \(name) in Finder").help("Reveal in Finder")
                ShareLink(item: url) {
                    LucideIcon(name: "share", size: 13).frame(width: 25, height: 23).contentShape(Rectangle())
                }
                .accessibilityLabel("Share \(name)").help("Share file")
                Button { shelf.remove(item) } label: {
                    LucideIcon(name: "x", size: 13).frame(width: 25, height: 23).contentShape(Rectangle())
                }
                .accessibilityLabel("Remove \(name) from tray").help("Remove from tray")
            }
            .buttonStyle(.plain).font(.caption).foregroundStyle(.secondary)
        }
        .padding(.vertical, 6).padding(.horizontal, 8)
        .background(Color(white: 0.095), in: RoundedRectangle(cornerRadius: 14))
    }
}

private struct NotesPane: View {
    @ObservedObject var store: LocalNotes
    @AppStorage("selectedSelaNote") private var selected = ""
    @State private var search = ""
    @State private var confirmDelete = false
    @FocusState private var editing: UUID?

    private var current: LocalNotes.Note? {
        store.notes.first(where: { $0.id.uuidString == selected }) ?? store.notes.first
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    PanelSearch(title: "Search notes", query: $search)
                    Button {
                        guard let id = store.create() else { return }
                        search = ""
                        selected = id.uuidString
                        editing = id
                    } label: {
                        LucideIcon(name: "plus").foregroundStyle(noteTint)
                            .frame(width: 31, height: 31).glassControl(tint: noteTint, prominent: true)
                    }
                    .buttonStyle(.plain).accessibilityLabel("New note").help("New note")
                }
                let currentID = current?.id
                let matches = store.notes.filter { search.isEmpty || $0.text.localizedStandardContains(search) }
                if matches.isEmpty {
                    Text(search.isEmpty ? "No notes yet." : "No matching notes.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(matches) { note in
                            let active = currentID == note.id
                            Button {
                                selected = note.id.uuidString
                            } label: {
                                Text(note.title).font(editorialFont(13, relativeTo: .headline)).lineLimit(1)
                                    .foregroundStyle(active ? noteTint : .white)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(10)
                                    .background(active ? noteTint.opacity(0.12) : .white.opacity(0.035),
                                                in: RoundedRectangle(cornerRadius: 9))
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(active ? .isSelected : [])
                        }
                    }
                }
            }
            .panelCard(padding: 12)
            .frame(width: 232)

            VStack(alignment: .leading, spacing: 9) {
                if let error = store.error {
                    HStack {
                        Text(error).font(.caption).foregroundStyle(.secondary)
                        Button("Retry") {
                            store.load()
                            store.save()
                        }
                    }
                }
                if let note = current {
                    HStack {
                        Text("On My Mac").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button { confirmDelete = true } label: {
                            LucideIcon(name: "trash", size: 15).frame(width: 29, height: 29)
                                .glassControl(tint: .white, prominent: false)
                        }
                        .buttonStyle(.plain).accessibilityLabel("Delete Note").help("Delete note")
                    }
                    TextEditor(text: Binding(
                        get: { store.notes.first(where: { $0.id == note.id })?.text ?? "" },
                        set: { store.update(note.id, text: $0) }
                    ))
                    .font(editorialFont(14, relativeTo: .body))
                    .scrollContentBackground(.hidden)
                    .accessibilityLabel("Note text")
                    .focused($editing, equals: note.id)
                    .id(note.id)
                } else {
                    Text("Create a note to start writing.")
                        .font(.callout).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .panelCard()
        }
        .confirmationDialog("Delete this note?", isPresented: $confirmDelete, presenting: current) { note in
            Button("Delete Note", role: .destructive) { store.remove(note.id) }
        }
        .onAppear(perform: store.load)
        .onDisappear(perform: store.save)
    }
}

private struct PomodoroPane: View {
    @ObservedObject var timer: PomodoroTimer
    let compact: Bool
    @State private var mode = PomodoroTimer.Mode.focus
    @State private var minutes = ""

    private var duration: Int? {
        if minutes.isEmpty { return mode.defaultMinutes }
        return Int(minutes).flatMap { (1...480).contains($0) ? $0 : nil }
    }

    var body: some View {
        HStack(spacing: 26) {
            VStack(alignment: .leading, spacing: 8) {
                let activeMode = timer.session?.mode ?? mode
                Group {
                    if let reading = timer.reading {
                        PomodoroCountdown(reading: reading)
                    } else {
                        Text("\(duration ?? mode.defaultMinutes):00")
                    }
                }
                .countdown(tint: focusTint, compact: compact)
                Text("\(activeMode.rawValue) session")
                    .font(editorialFont(12, relativeTo: .caption)).foregroundStyle(.secondary)
                if let finished = timer.finished {
                    Text("\(finished.rawValue) session complete.").font(.callout).foregroundStyle(.secondary)
                } else if timer.session?.pausedSeconds != nil {
                    Text("Paused").font(.callout).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(alignment: .leading, spacing: 10) {
                if let session = timer.session {
                    HStack {
                        Button(session.pausedSeconds == nil ? "Pause" : "Resume", action: timer.togglePause)
                            .buttonStyle(GlassAction(tint: focusTint, prominent: true))
                        Button("Stop", action: timer.stop).buttonStyle(GlassAction(tint: focusTint))
                    }
                } else {
                    Picker("Session type", selection: $mode) {
                        ForEach(PomodoroTimer.Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .labelsHidden().pickerStyle(.segmented)
                    .onChange(of: mode) { _, _ in minutes = "" }

                    HStack {
                        TextField("\(mode.defaultMinutes)", text: $minutes).panelField()
                            .monospacedDigit().accessibilityLabel("Session length in minutes")
                            .onSubmit(start)
                        Text("min").foregroundStyle(.secondary)
                        Button("Start", action: start).buttonStyle(GlassAction(tint: focusTint, prominent: true))
                            .disabled(duration == nil)
                    }
                    Text("1–480 minutes").font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(width: 210, alignment: .leading)
        }
        .padding(compact ? 2 : 6)
        .frame(maxHeight: .infinity)
        .panelCard()
    }

    private func start() {
        guard let duration else { return }
        timer.start(mode, minutes: duration)
    }
}

private struct PomodoroCountdown: View {
    let reading: ClockReading

    var body: some View {
        Group {
            if reading.pausedSeconds == nil {
                TimelineView(.periodic(from: .now, by: 1)) { Text(reading.remaining(at: $0.date)) }
            } else {
                Text(reading.remaining(at: .now))
            }
        }
        .monospacedDigit()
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
            LucideIcon(name: "music", size: min(size * 0.55, 20)).foregroundStyle(panelTint)
        }
    }
}

private struct MusicPreferences: View {
    @ObservedObject var library: MusicLibrary
    @AppStorage("musicLyricsOnOpen") private var lyricsOnOpen = false
    @AppStorage("musicShowsFavorites") private var showsFavorites = true

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Music").font(.headline).accessibilityAddTraits(.isHeader)
            HStack {
                Picker("Player", selection: Binding(get: { library.provider }, set: library.select)) {
                    ForEach(MusicProvider.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .fixedSize()
                if library.provider == .youtube || !library.connected.contains(library.provider) {
                    Button(library.provider == .youtube ? "Set up Chrome" : "Connect player") {
                        library.enable(library.provider)
                    }
                }
            }
            Toggle("Show lyrics on open", isOn: $lyricsOnOpen)
            Toggle("Show the Favorite or Like icon", isOn: $showsFavorites)
            if library.provider == .spotify { SpotifyLikeSettings(likes: library.spotifyLikes) }
        }
    }
}

private struct SpotifyLikeSettings: View {
    @ObservedObject var likes: SpotifyLikes
    @State private var clientID = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if likes.authorized {
                HStack {
                    Label { Text("Spotify Likes connected") } icon: { LucideIcon(name: "circle-check") }.foregroundStyle(spotifyTint)
                    Button("Disconnect", action: likes.disconnect)
                }
            } else {
                Text("Add this redirect URL to your Spotify developer app, then enter its Client ID.")
                    .font(.caption).foregroundStyle(.secondary)
                Text(SpotifyLikes.callback).font(.caption.monospaced()).textSelection(.enabled)
                HStack {
                    TextField("Spotify Client ID", text: $clientID).panelField()
                        .disabled(likes.connecting)
                    if likes.connecting {
                        Button("Cancel", action: likes.disconnect)
                    } else {
                        Button("Connect Spotify Likes") { likes.connect(clientID: clientID) }
                            .disabled(clientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                Link("Spotify Developer Dashboard", destination: URL(string: "https://developer.spotify.com/dashboard")!)
                    .font(.caption)
            }
            if let message = likes.message { Text(message).font(.caption).foregroundStyle(.secondary) }
        }
    }
}

private struct SpotifyLikeButton: View {
    @ObservedObject var likes: SpotifyLikes
    let uri: String?
    let compact: Bool
    let openSetup: () -> Void
    @State private var liked: Bool?
    @State private var updating = false
    @State private var message: String?

    private var title: String {
        if !likes.authorized { return "Set up Spotify Likes" }
        return liked == true ? "Remove from Spotify Liked Songs" : "Like on Spotify"
    }

    var body: some View {
        VStack(alignment: .trailing, spacing: 3) {
            Button {
                if !likes.authorized { openSetup(); return }
                guard let uri else { return }
                guard let liked else { Task { await loadStatus() }; return }
                updating = true
                message = nil
                Task { @MainActor in
                    defer { updating = false }
                    do {
                        try await likes.setLiked(!liked, uri: uri)
                        self.liked = !liked
                    } catch is CancellationError {
                    } catch {
                        message = error.localizedDescription
                    }
                }
            } label: {
                LucideIcon(name: liked == true ? "heart-filled" : "heart")
                    .foregroundStyle(spotifyTint).frame(width: compact ? 28 : 39, height: compact ? 28 : 39)
                    .glassControl(tint: spotifyTint, prominent: liked == true)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(title)
            .accessibilityAddTraits(liked == true ? .isSelected : [])
            .help(title)
            .disabled(updating || (likes.authorized && uri == nil))
            if let message {
                Button("Retry") { Task { await loadStatus() } }
                    .controlSize(.small).help(message)
                    .accessibilityHint(message)
            }
        }
        .task(id: likes.authorized) { await loadStatus() }
    }

    private func loadStatus() async {
        guard likes.authorized, let uri, !updating else { return }
        updating = true
        message = nil
        defer { updating = false }
        do {
            let status = try await likes.liked(uri: uri)
            if !Task.isCancelled { liked = status }
        } catch is CancellationError {
        } catch {
            message = error.localizedDescription
        }
    }
}

private struct MusicPane: View {
    @ObservedObject var library: MusicLibrary
    let openSetup: () -> Void
    let compact: Bool
    @AppStorage("musicShowsFavorites") private var showsFavorites = true
    @State private var lyricsOpen: Bool

    init(library: MusicLibrary, compact: Bool, startsWithLyrics: Bool, openSetup: @escaping () -> Void) {
        self.library = library
        self.compact = compact
        self.openSetup = openSetup
        _lyricsOpen = State(initialValue: startsWithLyrics || UserDefaults.standard.bool(forKey: "musicLyricsOnOpen"))
    }

    private var canControl: Bool { library.provider == .youtube || library.connected.contains(library.provider) }
    private var accent: Color { library.provider.accent }

    var body: some View {
        GeometryReader { geometry in
            HStack(alignment: .top, spacing: 13) {
                player.panelCard(padding: compact ? 11 : 14)
                    .frame(width: (geometry.size.width - 13) * 0.47)
                lyricsCard.panelCard(padding: compact ? 11 : 14)
            }
        }
    }

    private var lyricsCard: some View {
        VStack(alignment: .leading, spacing: compact ? 5 : 12) {
            HStack {
                Text("Lyrics").font(editorialFont(compact ? 14 : 17, relativeTo: .headline))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if lyricsOpen, library.track != nil {
                    Button("Hide") { lyricsOpen = false }.buttonStyle(GlassAction(tint: accent, prominent: true))
                }
            }
            if lyricsOpen, let track = library.track {
                TrackLyrics(library: library, track: track, compact: compact, accent: accent).id(track.identity)
            } else {
                VStack(spacing: compact ? 6 : 12) {
                    LucideIcon(name: "notes", size: compact ? 18 : 24).foregroundStyle(.secondary)
                    if library.track != nil {
                        Text("Follow the song line by line")
                            .font(editorialFont(compact ? 11 : 13, relativeTo: .callout)).foregroundStyle(.secondary)
                        Button("Show lyrics") { lyricsOpen = true }.buttonStyle(GlassAction(tint: accent, prominent: true))
                    } else {
                        Text("Play a song to show lyrics.").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private var player: some View {
        VStack(alignment: .leading, spacing: compact ? 5 : 10) {
            if let track = library.track {
                HStack(alignment: .top, spacing: compact ? 10 : 15) {
                    TrackArtwork(track: track, size: compact ? 55 : 91, radius: compact ? 10 : 13)
                    VStack(alignment: .leading, spacing: compact ? 2 : 5) {
                        Text(track.title).font(editorialFont(compact ? 16 : 22, relativeTo: .title2))
                            .lineLimit(compact ? 1 : 2)
                        Text(track.artist).font(editorialFont(compact ? 10 : 13, relativeTo: .callout))
                            .lineLimit(1).foregroundStyle(.secondary)
                        providerMenu
                    }
                }
                Spacer(minLength: 2)
                if track.duration > 0 {
                    if track.playing {
                        TimelineView(.periodic(from: .now, by: 1)) { progress(track, date: $0.date) }
                    } else { progress(track, date: .now) }
                }
                Spacer(minLength: 2)
                HStack(spacing: compact ? 6 : 10) {
                    if canControl {
                        let playback: MusicCommand = library.provider == .apple ? (track.playing ? .pause : .play) : .toggle
                        control("prev", "Previous track", .previous)
                        control(track.playing ? "pause" : "play", track.playing ? "Pause" : "Play", playback, prominent: true)
                        control("next", "Next track", .next)
                    } else {
                        Button("Connect player") { library.enable(library.provider) }
                            .buttonStyle(GlassAction(tint: accent))
                    }
                    Spacer(minLength: 3)
                    if showsFavorites { favoriteButton(track) }
                }
                if !compact {
                    Text(track.playing ? "Playing" : "Paused").font(.caption).foregroundStyle(.secondary)
                }
                if let error = library.favoriteError ?? library.errors[library.provider] {
                    Text(error).font(.caption).foregroundStyle(.secondary)
                }
            } else {
                HStack {
                    providerMenu
                    Spacer()
                    Button(action: openSetup) { LucideIcon(name: "settings", size: 13) }
                        .buttonStyle(GlassAction())
                        .accessibilityLabel("Music settings")
                }
                VStack(spacing: 8) {
                    LucideIcon(name: "music", size: 24).foregroundStyle(accent)
                    Text(library.errors[library.provider] ?? emptyDescription)
                        .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    HStack {
                        if library.provider == .apple, canControl {
                            Button("Play") { library.run(.play, provider: .apple, userInitiated: true) }
                                .disabled(library.controlling.contains(.apple))
                        } else {
                            Button(library.provider == .youtube ? "Set up Chrome" : "Connect player") {
                                library.enable(library.provider)
                            }
                        }
                        if library.provider != .youtube {
                            Button("Open player") { library.openPlayer(library.provider) }
                        }
                    }
                    .buttonStyle(GlassAction(tint: accent))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private var providerMenu: some View {
        Menu {
            ForEach(MusicProvider.allCases, id: \.self) { provider in
                Button(provider.title) { library.select(provider) }
            }
            Divider()
            Button("Music settings", action: openSetup)
        } label: {
            Text(library.provider.title)
                .font(editorialFont(compact ? 10 : 12, relativeTo: .caption))
                .foregroundStyle(accent)
        }
        .menuStyle(.borderlessButton).tint(accent).fixedSize()
        .accessibilityLabel("Player: \(library.provider.title)")
    }

    @ViewBuilder
    private func favoriteButton(_ track: Track) -> some View {
        if library.provider == .apple, canControl {
            let favorite = track.favorited == true
            let label = favorite ? "Remove Favorite in Apple Music" : "Favorite in Apple Music"
            Button { library.toggleAppleFavorite(track) } label: {
                LucideIcon(name: favorite ? "star-filled" : "star")
                    .foregroundStyle(musicTint).frame(width: compact ? 28 : 39, height: compact ? 28 : 39)
                    .glassControl(tint: musicTint, prominent: favorite)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
            .accessibilityAddTraits(favorite ? .isSelected : [])
            .help(label)
            .disabled(library.changingFavorite)
        } else if library.provider == .spotify {
            SpotifyLikeButton(likes: library.spotifyLikes, uri: track.spotifyURI, compact: compact, openSetup: openSetup)
                .id(track.spotifyURI)
        }
    }

    private var emptyDescription: String {
        if library.loading.contains(library.provider) { return "Reading playback…" }
        if library.provider == .youtube { return "Load the Sela extension in Chrome, then play a song in YouTube Music." }
        return "Play a song in \(library.provider.title) to see it here."
    }

    private func progress(_ track: Track, date: Date) -> some View {
        let elapsed = track.position(at: date)
        return VStack(spacing: 5) {
            PlaybackLine(fraction: elapsed / track.duration, tint: accent)
            HStack {
                Text(playbackTime(elapsed))
                Spacer()
                Text(playbackTime(track.duration))
            }
            .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
        }
    }

    private func control(_ icon: String, _ label: String, _ command: MusicCommand, prominent: Bool = false) -> some View {
        Button {
            library.run(command, provider: library.provider, userInitiated: true)
        } label: {
            LucideIcon(name: icon, size: compact ? 15 : 18)
                .frame(width: compact ? 28 : 39, height: compact ? 28 : 39)
                .foregroundStyle(prominent ? accent : .white.opacity(0.9))
                .glassControl(tint: prominent ? accent : .white, prominent: prominent)
        }
        .buttonStyle(.plain).accessibilityLabel(label).help(label)
        .disabled(library.controlling.contains(library.provider))
    }
}

private struct TrackLyrics: View {
    let library: MusicLibrary
    let track: Track
    let compact: Bool
    let accent: Color
    @State private var lyrics: Lyrics?
    @State private var message = "Finding lyrics…"
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if let lyrics {
                if lyrics.rows.isEmpty {
                    ScrollView {
                        Text(lyrics.plain).font(editorialFont(compact ? 11 : 14, relativeTo: .callout))
                            .lineSpacing(compact ? 3 : 9)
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
        return ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: compact ? 3 : 8) {
                    ForEach(rows) { row in
                        let active = row.id == currentID
                        Text(row.text)
                            .font(active ? .system(size: compact ? 11 : 14, weight: .semibold)
                                  : editorialFont(compact ? 11 : 14, relativeTo: .callout))
                            .foregroundStyle(active ? (library.provider == .spotify
                                ? Color(red: 0.88, green: 1, blue: 0.90) : Color(red: 1, green: 0.89, blue: 0.92)) : .secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 7).padding(.vertical, compact ? 4 : 7)
                            .background(active ? accent.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: 7))
                            .accessibilityAddTraits(active ? .isSelected : []).id(row.id)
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
