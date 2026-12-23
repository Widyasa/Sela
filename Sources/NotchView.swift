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
    var figCraftIcon: String {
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
struct FigCraftIcon: View {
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

struct NotchOutline: InsettableShape {
    let bottomRadius: CGFloat
    private(set) var insetAmount: CGFloat = 0

    static func shoulderWidth(for height: CGFloat) -> CGFloat {
        min(16, height / 4)
    }

    func inset(by amount: CGFloat) -> Self {
        var copy = self
        copy.insetAmount += amount
        return copy
    }

    func path(in rect: CGRect) -> Path {
        let shoulder = min(Self.shoulderWidth(for: rect.height), rect.width / 4)
        let upper = shoulder + insetAmount
        let left = rect.minX + upper
        let right = rect.maxX - upper
        let top = rect.minY - insetAmount
        let bottom = rect.maxY - insetAmount
        let lower = min(bottomRadius - insetAmount, (right - left) / 2, bottom - top - upper)
        guard lower > 0 else { return Path() }

        // The fill closes across the screen edge. Leave the rim open between the two shoulders.
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: top))
        path.addArc(tangent1End: CGPoint(x: left, y: top), tangent2End: CGPoint(x: left, y: bottom), radius: upper)
        path.addArc(tangent1End: CGPoint(x: left, y: bottom), tangent2End: CGPoint(x: right, y: bottom), radius: lower)
        path.addArc(tangent1End: CGPoint(x: right, y: bottom), tangent2End: CGPoint(x: right, y: top), radius: lower)
        path.addArc(tangent1End: CGPoint(x: right, y: top), tangent2End: CGPoint(x: rect.maxX, y: top), radius: upper)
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
        GeometryReader { geometry in
            // Reserve the floating dock's space gradually as the window opens and closes.
            let expansion = min(1, max(0, geometry.size.height - model.topInset) / max(1, model.expandedSize.height - model.topInset))
            let surfaceHeight = max(0, geometry.size.height - (model.layout == .floating ? 60 * expansion : 0))
            let radius = min(38, 8 + max(0, surfaceHeight - model.topInset) / 5)
            let outline = NotchOutline(bottomRadius: radius)
            ZStack(alignment: .top) {
                outline.fill(.black)
                    .glassRim(outline, tint: .white, intensity: model.expanded ? 0.65 : 0.23)
                    .frame(height: surfaceHeight)
                ZStack {
                    if model.expanded {
                        expanded
                            .frame(width: model.expandedSize.width, height: model.expandedSize.height)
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
        }
        .environment(\.colorScheme, .dark)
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
                    FigCraftIcon(name: "check", size: 10)
                } else if feature == .music, let track = music.playingTrack {
                    TrackArtwork(track: track, size: 16, radius: 4)
                } else {
                    FigCraftIcon(name: feature.figCraftIcon, size: 11)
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
                        FigCraftIcon(name: "check", size: 12).foregroundStyle(doneTint)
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
                FigCraftIcon(name: completed ? "check" : "ai", size: 12)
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
                            compactCountdown(clock.remaining(at: $0.date), icon: feature.figCraftIcon)
                        }
                    }
                }
            case .pomodoro:
                if let reading = model.pomodoro.reading {
                    if reading.pausedSeconds != nil {
                        compactCountdown(reading.remaining(at: .now), icon: "pause")
                    } else {
                        TimelineView(.periodic(from: .now, by: 1)) {
                            compactCountdown(reading.remaining(at: $0.date), icon: feature.figCraftIcon)
                        }
                    }
                }
            case .ai:
                FigCraftIcon(name: "ai", size: 15).foregroundStyle(aiIsFinished ? doneTint : agentTint)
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
            FigCraftIcon(name: icon, size: 10)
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

            tabButtons.padding(.top, model.layout == .floating ? 14 : 12)
        }
        .padding(.top, model.topInset + 6)
        .padding(.horizontal, model.layout == .floating ? 18 : 22)
        .padding(.bottom, model.layout == .floating ? 5 : 11)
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
            FigCraftIcon(name: icon, size: 15)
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
        HStack(spacing: 8) {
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
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .modifier(DockMaterial())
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
                            .textFieldStyle(.roundedBorder).frame(width: 76).monospacedDigit()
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
        .panelCard(tint: timerTint)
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
        .panelCard(tint: agentTint)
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
                        FigCraftIcon(name: activity.phase == .completed ? "check" : "ai", size: 13)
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
                .panelCard(tint: music.provider.accent)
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
                            FigCraftIcon(name: feature.figCraftIcon, size: 13).foregroundStyle(feature.accent)
                        }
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
                            FigCraftIcon(name: feature.figCraftIcon, size: 13).foregroundStyle(feature.accent)
                        }
                }
                .disabled(model.dashboardWidgets.count >= 4 && !model.dashboardWidgets.contains(feature))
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
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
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
                            }
                            .frame(height: compact ? 9 : 21).padding(.horizontal, 6)
                        }
                    }
                    .padding(.vertical, 5)
                }
            }
            .frame(height: compact ? 54 : 123)
            .accessibilityHidden(true)
            Text(layout == .floating ? "Clipboard and To-do float below" : "All widgets stay in the notch")
                .font(editorialFont(11, relativeTo: .caption)).foregroundStyle(.secondary)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(selected ? Color(red: 0.075, green: 0.114, blue: 0.145) : Color(white: 0.067), in: shape)
        .glassRim(shape, tint: tint, intensity: selected ? 1.85 : 0.85)
        .contentShape(shape)
    }
}

private struct DockMaterial: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *), !reduceTransparency {
            content.glassEffect(.regular, in: .capsule)
                .glassRim(Capsule(), tint: .white)
        } else {
            content.background(Color(white: 0.10), in: Capsule()).glassRim(Capsule(), tint: .white)
        }
    }
}

private struct DockIcon: View {
    let feature: NotchFeature
    let selected: Bool
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        FigCraftIcon(name: feature.figCraftIcon, size: selected ? 16 : 14)
            .foregroundStyle(feature.accent)
            .frame(width: 35, height: 35)
            .glassControl(tint: selected ? feature.accent : .white, prominent: selected || hovering)
            .contentShape(Circle())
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
                    FigCraftIcon(name: finished ? "check" : feature.figCraftIcon, size: 12)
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
    func glassRim<S: InsettableShape>(_ shape: S, tint: Color, intensity: Double = 1) -> some View {
        overlay {
            shape.strokeBorder(
                LinearGradient(stops: [
                    .init(color: .white.opacity(0.33 * intensity), location: 0),
                    .init(color: tint.opacity(0.16 * intensity), location: 0.34),
                    .init(color: .white.opacity(0.07 * intensity), location: 0.65),
                    .init(color: tint.opacity(0.29 * intensity), location: 1),
                ], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 0.8
            )
            .allowsHitTesting(false)
        }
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
        .glassRim(Capsule(), tint: tint, intensity: prominent ? 1.4 : 0.95)
    }

    func panelCard(tint: Color = .white, padding: CGFloat = 14) -> some View {
        let shape = RoundedRectangle(cornerRadius: 19)
        return frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(padding)
            .background {
                shape.fill(LinearGradient(colors: [Color(red: 0.064, green: 0.073, blue: 0.083),
                                                    Color(red: 0.044, green: 0.050, blue: 0.058)],
                                          startPoint: .top, endPoint: .bottom))
            }
            .glassRim(shape, tint: tint, intensity: 0.78)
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
    @State private var copiedItem: UUID?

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
                    nowPlaying(artworkSize: 50).panelCard(tint: musicProvider.accent, padding: 10)
                        .frame(height: 72)
                    CalendarAgenda(calendar: calendar, compact: true)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                CalendarMonthGrid(calendar: calendar, compact: true)
                    .panelCard(tint: calendarTint, padding: 11)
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
                    FigCraftIcon(name: "music", size: 15).foregroundStyle(musicProvider.accent)
                    Text("Now Playing").font(editorialFont(13, relativeTo: .headline))
                }
                nowPlaying(artworkSize: min(artworkSize, compact ? 42 : 140))
            }
            .panelCard(tint: musicProvider.accent, padding: 12)
        case .calendar:
            VStack(alignment: .leading, spacing: 8) {
                CalendarMonthGrid(calendar: calendar, compact: true)
                Divider()
                CalendarAgenda(calendar: calendar, compact: true)
            }
            .panelCard(tint: calendarTint, padding: 12)
        case .clipboard:
            section(feature, title: feature.title, tint: clipboardTint) { clipboard }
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
                FigCraftIcon(name: feature.figCraftIcon, size: 14).foregroundStyle(tint)
                Text(title).font(editorialFont(13, relativeTo: .headline)).lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button {
                    if feature == .todo { newTodo() }
                    else { choose(feature) }
                } label: {
                    FigCraftIcon(name: feature == .todo ? "plus" : "open", size: 12).frame(width: 23, height: 23)
                        .glassControl(tint: tint, prominent: false)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help(feature == .todo ? "New task" : "Open " + feature.title)
                .accessibilityLabel(feature == .todo ? "New task" : "Open " + feature.title)
            }
            content()
        }
        .panelCard(tint: tint, padding: 10)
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
            FigCraftIcon(name: icon, size: 13).foregroundStyle(tint)
                .frame(width: 32, height: 32).glassControl(tint: tint, prominent: false)
        }
        .buttonStyle(.plain).accessibilityLabel(label).help(label)
    }

    private var clipboard: some View {
        VStack(alignment: .leading, spacing: 5) {
            if !history.enabled {
                description("Keep recent text, links, and screenshots here.")
                Button("Enable History") { history.setEnabled(true) }
                    .controlSize(.small)
            }
            if let error = history.error { description(error) }
            if history.items.isEmpty, history.enabled {
                description("Copy text, a link, or a screenshot.")
            }
            ForEach(history.orderedItems.prefix(4)) { item in
                Button {
                    history.copy(item)
                    copiedItem = item.id
                } label: {
                    HStack(spacing: 6) {
                        if let thumbnail = history.thumbnail(item) {
                            Image(nsImage: thumbnail).resizable().scaledToFit().frame(width: 17, height: 15)
                        } else {
                            FigCraftIcon(name: item.figCraftIcon, size: 12).frame(width: 17)
                        }
                        Text(item.text ?? "Screenshot").lineLimit(1)
                        Spacer(minLength: 0)
                        if copiedItem == item.id {
                            Image(systemName: "checkmark").foregroundStyle(doneTint)
                        } else if item.pinned == true {
                            Image(systemName: "pin.fill").foregroundStyle(panelTint)
                                .accessibilityLabel("Pinned")
                        }
                    }
                    .font(editorialFont(11, relativeTo: .caption)).padding(.vertical, 3).padding(.horizontal, 4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(copiedItem == item.id ? .white.opacity(0.08) : .clear,
                                in: RoundedRectangle(cornerRadius: 6))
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
    let compact: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 13) {
            if compact {
                CalendarAgenda(calendar: calendar, compact: true).panelCard(tint: calendarTint, padding: 12)
            }
            CalendarMonthGrid(calendar: calendar, compact: compact)
                .panelCard(tint: calendarTint, padding: 12)
            if !compact { CalendarAgenda(calendar: calendar).panelCard(tint: calendarTint) }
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
            FigCraftIcon(name: symbol, size: 9).foregroundStyle(calendarTint).frame(width: 20, height: 20)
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

    private var filteredItems: [ClipboardHistory.Item] {
        history.orderedItems.filter { item in
            filter.matches(item) && (history.query.isEmpty ||
                (item.text ?? "Screenshot").localizedCaseInsensitiveContains(history.query))
        }
    }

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
                HStack(spacing: 10) {
                    HStack(spacing: 6) {
                        FigCraftIcon(name: "search", size: 13).foregroundStyle(.secondary)
                        TextField("Search clipboard", text: $history.query).textFieldStyle(.plain)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .glassControl(tint: clipboardTint, prominent: false)
                    ForEach(Filter.allCases, id: \.self) { option in
                        Button(option.rawValue) { filter = option }
                            .buttonStyle(GlassAction(tint: filter == option ? .white : clipboardTint, prominent: filter == option))
                            .accessibilityAddTraits(filter == option ? .isSelected : [])
                    }
                }
            }
            if let error = history.error {
                Text(error).font(.caption).foregroundStyle(panelTint)
            }
            if history.items.isEmpty {
                Text(history.enabled ? "Copy text, a link, or a screenshot to see it here." : "Turn on history to keep up to 50 items for 24 hours.")
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                let items = filteredItems
                if items.isEmpty {
                    Text(filter == .pinned && history.query.isEmpty ? "Pinned items stay here." : "No matching items.")
                        .font(.callout).foregroundStyle(.secondary)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 5) {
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
        .panelCard(tint: clipboardTint)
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
                        FigCraftIcon(name: item.figCraftIcon, size: 13).foregroundStyle(clipboardTint).frame(width: 24)
                    }
                    Text(item.text ?? "Screenshot").font(editorialFont(12, relativeTo: .callout)).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).help("Copy to clipboard")
            Button { history.togglePin(item.id) } label: {
                Image(systemName: pinned ? "pin.fill" : "pin")
                    .foregroundStyle(pinned ? panelTint : .secondary)
                    .frame(width: 24, height: 24).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityLabel(pinLabel).help(pinLabel)
            Button { history.remove(item.id) } label: {
                Image(systemName: "xmark").frame(width: 24, height: 24).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityLabel("Remove clipboard item").help("Remove")
        }
        .font(.callout).padding(6)
        .background(.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 8))
    }
}

private extension ClipboardHistory.Item {
    var figCraftIcon: String {
        switch kind {
        case .link: "link"
        case .image: "file"
        case .text: pinned == true ? "pin" : "clip"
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
            HStack(spacing: 16) {
                if widgets.contains(.todo) {
                    VStack(alignment: .leading, spacing: 9) {
                        HStack {
                            VStack(alignment: .leading, spacing: 1) {
                                Text("To-do").font(editorialFont(19, relativeTo: .title3))
                                Text("Today").font(.caption).foregroundStyle(todoTint)
                            }
                            Spacer()
                            Button(action: model.composeTodo) {
                                FigCraftIcon(name: "plus", size: 14).foregroundStyle(todoTint)
                                    .frame(width: 32, height: 32).glassControl(tint: todoTint, prominent: false)
                            }
                            .buttonStyle(.plain).accessibilityLabel("New task")
                        }
                        TodoPreview(store: model.todos, spacious: true)
                    }
                    .panelCard(tint: todoTint, padding: 15)
                    .frame(width: widgets.contains(.clipboard) ? geometry.size.width * 0.24 : geometry.size.width)
                }
                if widgets.contains(.clipboard) {
                    FloatingClipboard(history: model.clipboard) { model.choose(.clipboard) }
                }
            }
        }
        .environment(\.colorScheme, .dark)
    }
}

private struct FloatingClipboard: View {
    @ObservedObject var history: ClipboardHistory
    let open: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 9) {
                Text("Clipboard").font(editorialFont(19, relativeTo: .title3))
                Text("Recent").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button(action: open) {
                    FigCraftIcon(name: "search", size: 13).frame(width: 32, height: 29)
                        .glassControl(tint: .white, prominent: false)
                }
                .buttonStyle(.plain).accessibilityLabel("Open clipboard search")
            }
            if !history.enabled {
                Button("Enable History") { history.setEnabled(true) }.buttonStyle(GlassAction())
            } else if history.items.isEmpty {
                Text("Copy text, a link, or a screenshot.").font(.callout).foregroundStyle(.secondary)
            }
            HStack(spacing: 9) {
                ForEach(history.orderedItems.prefix(4)) { item in
                    Button { history.copy(item) } label: { preview(item) }
                        .buttonStyle(.plain).help("Copy to clipboard")
                }
            }
        }
        .panelCard(tint: clipboardTint, padding: 13)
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
                    FigCraftIcon(name: "link", size: 16).foregroundStyle(fileTint)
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
                if item.pinned == true { FigCraftIcon(name: "pin", size: 10).foregroundStyle(panelTint) }
            }
        }
        .padding(9)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(white: 0.095), in: shape)
        .glassRim(shape, tint: .white, intensity: 0.65)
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
            RoundedRectangle(cornerRadius: 4)
                .fill(item.done ? todoTint : .clear)
                .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(todoTint, lineWidth: 1) }
                .overlay { if item.done { FigCraftIcon(name: "check", size: 10).foregroundStyle(.black) } }
                .frame(width: 14, height: 14)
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
                Button { edit(nil) } label: {
                    FigCraftIcon(name: "plus", size: 15).foregroundStyle(todoTint)
                        .frame(width: 31, height: 31).glassControl(tint: todoTint, prominent: true)
                }
                .buttonStyle(.plain).accessibilityLabel("New task").help("New task")
            }
            if adding {
                HStack {
                    TextField("Task title", text: $title).textFieldStyle(.roundedBorder).onSubmit(save)
                    Toggle("Due date", isOn: $dated).fixedSize()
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
                    Button("Retry", action: store.load).controlSize(.small)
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
                                Button { store.remove(item.id) } label: { Image(systemName: "xmark") }
                                    .buttonStyle(.plain).accessibilityLabel("Remove \(item.title)")
                            }
                            .padding(.vertical, 5).padding(.horizontal, 3)
                        }
                    }
                }
            }
        }
        .panelCard(tint: todoTint)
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
    }

    private func save() {
        guard store.save(id: editing?.id, title: title, due: dated ? date : nil) else { return }
        if filter == .completed, editing == nil { filter = .all }
        adding = false
    }
}

private struct ShelfPane: View {
    @ObservedObject var shelf: FileShelf
    let hovering: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                FigCraftIcon(name: "files", size: 17).foregroundStyle(fileTint)
                Text("Drop files here").font(editorialFont(15, relativeTo: .headline)).foregroundStyle(fileTint)
                Spacer()
                if !shelf.items.isEmpty { Text("Drag tiles out to copy files").font(.caption).foregroundStyle(.secondary) }
            }
            if shelf.items.isEmpty || hovering {
                VStack(spacing: 9) {
                    FigCraftIcon(name: "files", size: 27).foregroundStyle(fileTint)
                    Text(hovering ? "Release to add to the tray" : "Drag files into the tray")
                        .font(editorialFont(13, relativeTo: .callout)).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(hovering ? fileTint.opacity(0.11) : .white.opacity(0.025), in: RoundedRectangle(cornerRadius: 14))
                .overlay {
                    RoundedRectangle(cornerRadius: 14).strokeBorder(fileTint.opacity(hovering ? 0.65 : 0.2),
                        style: StrokeStyle(lineWidth: 1, dash: [4, 4])).allowsHitTesting(false)
                }
            }
            if let error = shelf.error { Text(error).font(.caption).foregroundStyle(panelTint) }
            if !shelf.items.isEmpty, !hovering {
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 9) {
                        ForEach(shelf.items) { item in
                            fileTile(item)
                        }
                    }
                }
            }
        }
        .panelCard(tint: fileTint)
    }

    private func fileTile(_ item: FileShelf.Item) -> some View {
        let url = shelf.url(for: item)
        let name = url.lastPathComponent
        return VStack(spacing: 4) {
            VStack(spacing: 6) {
                FigCraftIcon(name: url.hasDirectoryPath ? "files" : "file", size: 24).foregroundStyle(fileTint)
                Text(name).font(editorialFont(12, relativeTo: .caption)).lineLimit(1).truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, minHeight: 54)
            .contentShape(Rectangle())
            .overlay { FileDragHandle(url: url) }
            .help(name)

            HStack(spacing: 9) {
                Button { shelf.reveal(item) } label: {
                    FigCraftIcon(name: "files", size: 13).frame(width: 25, height: 23).contentShape(Rectangle())
                }
                .accessibilityLabel("Reveal \(name) in Finder").help("Reveal in Finder")
                ShareLink(item: url) {
                    Image(systemName: "square.and.arrow.up").frame(width: 25, height: 23).contentShape(Rectangle())
                }
                .accessibilityLabel("Share \(name)").help("Share file")
                Button { shelf.remove(item) } label: {
                    Image(systemName: "xmark").frame(width: 25, height: 23).contentShape(Rectangle())
                }
                .accessibilityLabel("Remove \(name) from tray").help("Remove from tray")
            }
            .buttonStyle(.plain).font(.caption).foregroundStyle(.secondary)
        }
        .padding(8)
        .background(Color(white: 0.09), in: RoundedRectangle(cornerRadius: 14))
        .glassRim(RoundedRectangle(cornerRadius: 14), tint: fileTint, intensity: 0.7)
    }
}

private struct NotesPane: View {
    @ObservedObject var store: LocalNotes
    @AppStorage("selectedSelaNote") private var selected = ""
    @State private var search = ""
    @State private var confirmDelete = false
    @FocusState private var editing: Bool

    private var current: LocalNotes.Note? {
        store.notes.first(where: { $0.id.uuidString == selected }) ?? store.notes.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Menu {
                    let matches = store.notes.filter { search.isEmpty || $0.text.localizedCaseInsensitiveContains(search) }
                    ForEach(matches) { note in
                        Button(note.title) { selected = note.id.uuidString }
                    }
                    if matches.isEmpty { Text("No matching notes") }
                } label: {
                    Text(current?.title ?? "Notes").font(editorialFont(16, relativeTo: .headline))
                        .lineLimit(1).foregroundStyle(noteTint)
                }
                .menuStyle(.borderlessButton)
                .tint(noteTint)
                .accessibilityLabel("Choose note")
                Spacer(minLength: 5)
                HStack(spacing: 5) {
                    FigCraftIcon(name: "search", size: 11).foregroundStyle(.secondary)
                    TextField("Search notes", text: $search).textFieldStyle(.plain).frame(width: 107)
                }
                .padding(.horizontal, 8).padding(.vertical, 6).glassControl(tint: .white, prominent: false)
                Button {
                    guard let id = store.create() else { return }
                    search = ""
                    selected = id.uuidString
                    editing = true
                } label: {
                    FigCraftIcon(name: "plus", size: 13).foregroundStyle(noteTint)
                        .frame(width: 27, height: 27).glassControl(tint: noteTint, prominent: false)
                }
                .buttonStyle(.plain).accessibilityLabel("New note").help("New note")
                if current != nil {
                    Button { confirmDelete = true } label: {
                        Image(systemName: "trash").font(.caption).frame(width: 27, height: 27)
                            .glassControl(tint: .white, prominent: false)
                    }
                    .buttonStyle(.plain).accessibilityLabel("Delete Note").help("Delete note")
                }
            }
            Divider()
            if let error = store.error {
                HStack {
                    Text(error).font(.caption).foregroundStyle(.secondary)
                    Button("Retry") {
                        store.load()
                        store.save()
                    }.buttonStyle(GlassAction())
                }
            }
            if let note = current {
                TextEditor(text: Binding(
                    get: { store.notes.first(where: { $0.id == note.id })?.text ?? "" },
                    set: { store.update(note.id, text: $0) }
                ))
                .font(editorialFont(13, relativeTo: .body))
                .scrollContentBackground(.hidden)
                .accessibilityLabel("Note text")
                .focused($editing)
                .id(note.id)
            } else {
                Text("Create a note to start writing.")
                    .font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
        }
        .confirmationDialog("Delete this note?", isPresented: $confirmDelete, presenting: current) { note in
            Button("Delete Note", role: .destructive) { store.remove(note.id) }
        }
        .onAppear(perform: store.load)
        .onDisappear(perform: store.save)
        .panelCard(tint: noteTint)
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
                        TextField("\(mode.defaultMinutes)", text: $minutes).textFieldStyle(.roundedBorder)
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
        .panelCard(tint: focusTint)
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
            Image(systemName: "music.note").font(.system(size: min(size * 0.48, 18))).foregroundStyle(panelTint)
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
                    Label("Spotify Likes connected", systemImage: "checkmark.circle").foregroundStyle(spotifyTint)
                    Button("Disconnect", action: likes.disconnect)
                }
            } else {
                Text("Add this redirect URL to your Spotify developer app, then enter its Client ID.")
                    .font(.caption).foregroundStyle(.secondary)
                Text(SpotifyLikes.callback).font(.caption.monospaced()).textSelection(.enabled)
                HStack {
                    TextField("Spotify Client ID", text: $clientID).textFieldStyle(.roundedBorder)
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
                Group {
                    if liked == true { Image(systemName: "heart.fill") }
                    else { FigCraftIcon(name: "heart", size: 14) }
                }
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
                player.panelCard(tint: accent, padding: compact ? 11 : 14)
                    .frame(width: (geometry.size.width - 13) * 0.47)
                lyricsCard.panelCard(tint: accent, padding: compact ? 11 : 14)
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
                    FigCraftIcon(name: "notes", size: compact ? 18 : 24).foregroundStyle(.secondary)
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
                    Button(action: openSetup) { FigCraftIcon(name: "settings", size: 13) }
                        .buttonStyle(GlassAction())
                        .accessibilityLabel("Music settings")
                }
                VStack(spacing: 8) {
                    FigCraftIcon(name: "music", size: 24).foregroundStyle(accent)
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
                Image(systemName: favorite ? "star.fill" : "star")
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
            FigCraftIcon(name: icon, size: compact ? 12 : 15)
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
