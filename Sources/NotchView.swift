import AppKit
import SwiftUI

private let panelInk = Color(red: 0.075, green: 0.084, blue: 0.102)
private let panelTint = Color(red: 0.64, green: 0.9, blue: 0.81)
private let doneTint = Color(red: 0.68, green: 0.89, blue: 0.57)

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
            let radius = min(28, 8 + max(0, geometry.size.height - model.topInset) / 5)
            let outline = UnevenRoundedRectangle(topLeadingRadius: 0, bottomLeadingRadius: radius,
                                                 bottomTrailingRadius: radius, topTrailingRadius: 0)
            ZStack {
                Color.black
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
            .clipShape(outline)
            .contentShape(outline)
        }
        .environment(\.colorScheme, .dark)
        .tint(panelTint)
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
            case .pomodoro:
                if let reading = model.pomodoro.reading {
                    if reading.pausedSeconds != nil {
                        Label(reading.remaining(at: .now), systemImage: "pause.fill")
                    } else {
                        TimelineView(.periodic(from: .now, by: 1)) {
                            Label(reading.remaining(at: $0.date), systemImage: NotchFeature.pomodoro.symbol)
                                .monospacedDigit()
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
        VStack(spacing: 9) {
            HStack(spacing: 8) {
                Text(model.showSettings ? "Settings" : model.tab == .dashboard ? "Sela" : model.tab.title)
                    .font(.system(size: 17, weight: .semibold))
                    .tracking(-0.35)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 4)
                if let status = model.codexStatus {
                    codexBadge(status)
                }
                chromeButton("Settings", icon: "gearshape", selected: model.showSettings) {
                    model.showSettings.toggle()
                }
                chromeButton("Collapse", icon: "chevron.up") {
                    model.collapse()
                }
            }
            .padding(.horizontal, 3)

            Group {
                if model.showSettings {
                    settings
                } else {
                    switch model.tab {
                    case .dashboard:
                        DashboardPane(music: music, calendar: model.calendar, history: model.clipboard,
                                      notes: model.notes, timer: model.pomodoro, widgets: model.visibleWidgets,
                                      choose: model.choose, configure: { model.showSettings = true })
                    case .music: MusicPane(library: music)
                    case .calendar: CalendarPane(calendar: model.calendar)
                    case .clock: timer
                    case .ai: ai
                    case .clipboard: ClipboardPane(history: model.clipboard)
                    case .files: ShelfPane(shelf: model.shelf, hovering: model.draggingFiles)
                    case .notes: NotesPane(store: model.notes)
                    case .pomodoro: PomodoroPane(timer: model.pomodoro)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            tabButtons
        }
        .padding(.top, model.topInset + 6)
        .padding([.horizontal, .bottom], 14)
        .background {
            LinearGradient(colors: [.black, panelInk, Color(red: 0.025, green: 0.032, blue: 0.042)],
                           startPoint: .top, endPoint: .bottom)
        }
    }

    private func chromeButton(_ title: String, icon: String, selected: Bool = false,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 28, height: 28)
                .foregroundStyle(selected ? panelTint : .white.opacity(0.78))
                .background(selected ? panelTint.opacity(0.14) : .white.opacity(0.075), in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(title)
    }

    private var tabButtons: some View {
        HStack(spacing: 5) {
            ForEach(model.tabs, id: \.self) { feature in
                let selected = model.tab == feature && !model.showSettings
                Button {
                    model.showSettings = false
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
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 19))
        .overlay {
            RoundedRectangle(cornerRadius: 19).strokeBorder(.white.opacity(0.11))
                .allowsHitTesting(false)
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
                Text("Dock icons").font(.headline).accessibilityAddTraits(.isHeader)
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
                Divider()
                Text("Dashboard widgets").font(.headline).accessibilityAddTraits(.isHeader)
                Text("Choose up to three widgets. Show their icons in the dock to use them on the dashboard.")
                    .foregroundStyle(.secondary)
                ForEach(NotchModel.availableWidgets, id: \.self) { feature in
                    Toggle(isOn: Binding(get: { model.dashboardWidgets.contains(feature) },
                                         set: { model.setDashboardWidget(feature, enabled: $0) })) {
                        Label(feature.title, systemImage: feature.symbol)
                    }
                    .disabled(model.dashboardWidgets.count >= 3 && !model.dashboardWidgets.contains(feature))
                }
            }
            .font(.callout)
        }
        .panelCard()
    }
}

private struct DockIcon: View {
    let feature: NotchFeature
    let selected: Bool
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var tint: Color {
        switch feature {
        case .dashboard: panelTint
        case .music: Color(red: 1, green: 0.63, blue: 0.69)
        case .calendar: Color(red: 1, green: 0.79, blue: 0.56)
        case .clock: Color(red: 0.64, green: 0.86, blue: 1)
        case .ai: Color(red: 0.8, green: 0.72, blue: 1)
        case .clipboard: Color(red: 0.73, green: 0.78, blue: 1)
        case .files: Color(red: 0.56, green: 0.88, blue: 1)
        case .notes: Color(red: 1, green: 0.87, blue: 0.57)
        case .pomodoro: Color(red: 1, green: 0.71, blue: 0.54)
        }
    }

    var body: some View {
        let tile = RoundedRectangle(cornerRadius: 11)
        return VStack(spacing: 3) {
            Image(systemName: feature.symbol)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 36, height: 36)
                .background {
                    tile.fill(LinearGradient(colors: [tint.opacity(selected || hovering ? 0.29 : 0.17),
                                                       tint.opacity(0.065)], startPoint: .topLeading, endPoint: .bottomTrailing))
                }
                .overlay { tile.strokeBorder(tint.opacity(selected ? 0.64 : 0.15)) }
                .offset(y: !reduceMotion && (selected || hovering) ? -2 : 0)
            Capsule().fill(selected ? tint : .clear).frame(width: 10, height: 2)
        }
        .frame(width: 44, height: 45)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.13), value: hovering)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.13), value: selected)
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
    func panelCard(tint: Color = .white) -> some View {
        frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(12)
            .background(tint.opacity(0.055), in: RoundedRectangle(cornerRadius: 16))
            .overlay {
                RoundedRectangle(cornerRadius: 16).strokeBorder(tint.opacity(0.13))
                    .allowsHitTesting(false)
            }
    }
}

private struct DashboardPane: View {
    @ObservedObject var music: MusicLibrary
    @ObservedObject var calendar: NotchCalendar
    @ObservedObject var history: ClipboardHistory
    @ObservedObject var notes: LocalNotes
    @ObservedObject var timer: PomodoroTimer
    let widgets: [NotchFeature]
    let choose: (NotchFeature) -> Void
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
        } else {
            GeometryReader { shelf in
                let spacing: CGFloat = 8
                let width = max(0, shelf.size.width - spacing * CGFloat(widgets.count - 1))
                let total = CGFloat(widgets.count) + (widgets.contains(.music) ? 0.12 : 0)
                HStack(alignment: .top, spacing: spacing) {
                    ForEach(widgets, id: \.self) { feature in
                        widget(feature)
                            .frame(width: width * (feature == .music ? 1.12 : 1) / total)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func widget(_ feature: NotchFeature) -> some View {
        switch feature {
        case .music:
            section(feature, title: "Now Playing", tint: panelTint) { nowPlaying }
        case .calendar:
            section(feature, title: feature.title, tint: Color(red: 1, green: 0.79, blue: 0.56)) {
                CalendarMonthGrid(calendar: calendar, compact: true)
                Divider()
                CalendarAgenda(calendar: calendar, compact: true)
            }
        case .clipboard:
            section(feature, title: feature.title, tint: Color(red: 0.73, green: 0.78, blue: 1)) { clipboard }
        case .notes:
            section(feature, title: feature.title, tint: Color(red: 1, green: 0.87, blue: 0.57)) {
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
            section(feature, title: feature.title, tint: Color(red: 1, green: 0.71, blue: 0.54)) {
                if let reading = timer.reading, let session = timer.session {
                    Text(session.mode.rawValue).font(.callout).foregroundStyle(.secondary)
                    PomodoroCountdown(reading: reading).font(.system(size: 35, weight: .medium, design: .rounded))
                    Button(session.pausedSeconds == nil ? "Pause" : "Resume", action: timer.togglePause)
                } else {
                    description(timer.finished.map { "\($0.rawValue) session complete." } ?? "No active session.")
                    Button("Start 25 min") { timer.start(.focus, minutes: 25) }
                }
            }
        default:
            EmptyView()
        }
    }

    private var musicProvider: MusicProvider { music.playingProvider ?? music.provider }

    private func section<Content: View>(_ feature: NotchFeature, title: String, tint: Color,
                                        @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                Image(systemName: feature.symbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 24, height: 24)
                    .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 8))
                    .accessibilityHidden(true)
                Text(title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button {
                    if feature == .music, music.provider != musicProvider { music.select(musicProvider) }
                    choose(feature)
                } label: {
                    Image(systemName: "arrow.up.right").font(.caption2.weight(.semibold))
                        .frame(width: 23, height: 23)
                        .background(.white.opacity(0.075), in: Circle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("Open " + feature.title)
                .accessibilityLabel("Open " + feature.title)
            }
            content()
        }
        .panelCard(tint: tint)
    }

    private var nowPlaying: some View {
        let provider = musicProvider
        let canControl = provider == .youtube || music.connected.contains(provider)
        return VStack(alignment: .leading, spacing: 9) {
            if let track = music.tracks[provider] {
                HStack(spacing: 10) {
                    TrackArtwork(track: track, size: 49, radius: 10)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(track.title).font(.system(size: 14, weight: .semibold)).lineLimit(2)
                        if !track.artist.isEmpty {
                            Text(track.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Text(provider.title).font(.caption2).foregroundStyle(panelTint)
                    }
                }
                .help([track.title, track.artist].filter { !$0.isEmpty }.joined(separator: " • "))

                if track.duration > 0 {
                    if track.playing {
                        TimelineView(.periodic(from: .now, by: 1)) { playbackProgress(track, at: $0.date) }
                    } else {
                        playbackProgress(track, at: .now)
                    }
                }
                if canControl {
                    HStack(spacing: 12) {
                        playbackButton(.previous, icon: "backward.fill", label: "Previous track", provider: provider)
                        let command: MusicCommand = provider == .apple ? (track.playing ? .pause : .play) : .toggle
                        playbackButton(command, icon: track.playing ? "pause.fill" : "play.fill",
                                       label: track.playing ? "Pause" : "Play", provider: provider, prominent: true)
                        playbackButton(.next, icon: "forward.fill", label: "Next track", provider: provider)
                    }
                    .frame(maxWidth: .infinity)
                }
            } else {
                VStack(alignment: .leading, spacing: 3) {
                    Text(provider.title).font(.callout.weight(.semibold))
                    description(music.loading.contains(provider) ? "Reading playback…" : "No track playing")
                }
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

    private func playbackProgress(_ track: Track, at date: Date) -> some View {
        let elapsed = track.position(at: date)
        return VStack(spacing: 4) {
            ProgressView(value: elapsed, total: track.duration).tint(panelTint).controlSize(.mini)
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

    private func playbackTime(_ duration: Double) -> String {
        let seconds = max(0, Int(duration))
        return "\(seconds / 60):" + String(format: "%02d", seconds % 60)
    }

    private func playbackButton(_ command: MusicCommand, icon: String, label: String,
                                provider: MusicProvider, prominent: Bool = false) -> some View {
        Button {
            music.run(command, provider: provider, userInitiated: true)
        } label: {
            Image(systemName: icon).font(.system(size: 12, weight: .semibold))
                .frame(width: prominent ? 34 : 28, height: prominent ? 34 : 28)
                .foregroundStyle(prominent ? panelInk : .white)
                .background(prominent ? panelTint : .white.opacity(0.08), in: Circle())
        }
        .buttonStyle(.plain)
        .disabled(music.controlling.contains(provider))
        .accessibilityLabel(label)
        .help(label)
    }

    private var clipboard: some View {
        VStack(alignment: .leading, spacing: 7) {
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
                            Image(systemName: item.symbol).frame(width: 17)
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
                    .font(.caption).padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.white.opacity(0.075), in: RoundedRectangle(cornerRadius: 8))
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
                                Circle().fill(hasEvents ? (selected ? .black : panelTint) : .clear)
                                    .frame(width: 3, height: 3)
                            }
                            .frame(maxWidth: .infinity).frame(height: dayHeight)
                            .background(selected ? panelTint : .clear, in: RoundedRectangle(cornerRadius: 6))
                            .foregroundStyle(selected ? panelInk : today ? panelTint : .white)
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
                    TextField("Search clipboard", text: $history.query).textFieldStyle(.roundedBorder)
                    Picker("Filter clipboard", selection: $filter) {
                        ForEach(Filter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .labelsHidden().pickerStyle(.segmented).fixedSize()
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
        .panelCard()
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
                        Image(systemName: item.symbol).imageScale(.small).frame(width: 34)
                    }
                    Text(item.text ?? "Screenshot").lineLimit(1)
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
        .background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 8))
    }
}

private extension ClipboardHistory.Item {
    var symbol: String {
        switch kind {
        case .link: "link"
        case .image: "photo"
        case .text: "text.alignleft"
        }
    }
}

private struct ShelfPane: View {
    @ObservedObject var shelf: FileShelf
    let hovering: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(spacing: 6) {
                Image(systemName: "tray.and.arrow.down").font(.system(size: 18, weight: .medium))
                    .foregroundStyle(panelTint)
                    .accessibilityHidden(true)
                Text("Drop files here").font(.callout.weight(.semibold))
                Text("Drag tiles out to copy files").font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 76)
            .background(hovering ? panelTint.opacity(0.13) : .white.opacity(0.035), in: RoundedRectangle(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(hovering ? panelTint : .white.opacity(0.24),
                                  style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    .allowsHitTesting(false)
            }
            if let error = shelf.error { Text(error).font(.caption).foregroundStyle(panelTint) }
            if !shelf.items.isEmpty {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 122), spacing: 8)], spacing: 8) {
                        ForEach(shelf.items) { item in
                            fileTile(item)
                        }
                    }
                }
            }
        }
        .panelCard()
    }

    private func fileTile(_ item: FileShelf.Item) -> some View {
        let url = shelf.url(for: item)
        let name = url.lastPathComponent
        return VStack(spacing: 4) {
            VStack(spacing: 6) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                    .resizable().scaledToFit().frame(width: 33, height: 33)
                    .accessibilityHidden(true)
                Text(name).font(.caption.weight(.medium)).lineLimit(1).truncationMode(.middle)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .overlay { FileDragHandle(url: url) }
            .help(name)

            HStack(spacing: 9) {
                Button { shelf.reveal(item) } label: {
                    Image(systemName: "folder").frame(width: 25, height: 23).contentShape(Rectangle())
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
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 11))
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
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    TextField("Search notes", text: $search).textFieldStyle(.roundedBorder)
                    Button {
                        guard let id = store.create() else { return }
                        search = ""
                        selected = id.uuidString
                        editing = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("New note").help("New note")
                }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(store.notes.filter { search.isEmpty || $0.text.localizedCaseInsensitiveContains(search) }) { note in
                            Button {
                                selected = note.id.uuidString
                            } label: {
                                Text(note.title).font(.callout.weight(.medium)).lineLimit(1)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(8)
                                    .background(current?.id == note.id ? panelTint.opacity(0.15) : .white.opacity(0.045),
                                                in: RoundedRectangle(cornerRadius: 7))
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(current?.id == note.id ? .isSelected : [])
                        }
                    }
                }
                if let error = store.error {
                    Text(error).font(.caption).foregroundStyle(.secondary)
                    Button("Retry") {
                        store.load()
                        store.save()
                    }
                }
                if current != nil {
                    Button { confirmDelete = true } label: {
                        Label("Delete Note", systemImage: "trash")
                    }
                }
            }
            .frame(width: 184)
            Divider()
            if let note = current {
                TextEditor(text: Binding(
                    get: { store.notes.first(where: { $0.id == note.id })?.text ?? "" },
                    set: { store.update(note.id, text: $0) }
                ))
                .font(.body)
                .scrollContentBackground(.hidden)
                .padding(6)
                .background(.black.opacity(0.25), in: RoundedRectangle(cornerRadius: 9))
                .accessibilityLabel("Note text")
                .focused($editing)
                .id(note.id)
            } else {
                Text("Create a note to start writing.")
                    .font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .confirmationDialog("Delete this note?", isPresented: $confirmDelete, presenting: current) { note in
            Button("Delete Note", role: .destructive) { store.remove(note.id) }
        }
        .onAppear(perform: store.load)
        .onDisappear(perform: store.save)
        .panelCard()
    }
}

private struct PomodoroPane: View {
    @ObservedObject var timer: PomodoroTimer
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
                Label(activeMode.rawValue, systemImage: "hourglass")
                    .font(.callout.weight(.semibold)).foregroundStyle(panelTint)
                Group {
                    if let reading = timer.reading {
                        PomodoroCountdown(reading: reading)
                    } else {
                        Text("\(duration ?? mode.defaultMinutes):00")
                    }
                }
                .font(.system(size: 52, weight: .medium, design: .rounded)).monospacedDigit()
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
                        Button("Stop", action: timer.stop)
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
                        Button("Start", action: start).disabled(duration == nil)
                    }
                    Text("1–480 minutes").font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(width: 210, alignment: .leading)
        }
        .padding(14)
        .frame(maxHeight: .infinity)
        .panelCard(tint: panelTint)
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
