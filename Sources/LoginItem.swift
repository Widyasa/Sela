import AppKit
import Combine
import ServiceManagement

@MainActor
final class LoginItem: ObservableObject {
    private static let configuredKey = "didConfigureOpenAtLogin"
    private let service = SMAppService.mainApp
    @Published private(set) var status = SMAppService.mainApp.status
    @Published private(set) var message: String?

    var requested: Bool { status == .enabled || status == .requiresApproval }
    var requiresApproval: Bool { status == .requiresApproval }

    func configureOnLaunch() {
        refresh()
        guard Self.isInApplications(Bundle.main.bundleURL), status != .notFound,
              !UserDefaults.standard.bool(forKey: Self.configuredKey) else { return }
        if status == .notRegistered {
            setEnabled(true)
        } else {
            UserDefaults.standard.set(true, forKey: Self.configuredKey)
        }
    }

    func refresh() {
        let current = service.status
        if status != current {
            status = current
            message = nil
        }
    }

    func setEnabled(_ enabled: Bool) {
        refresh()
        message = nil
        guard !enabled || Self.isInApplications(Bundle.main.bundleURL) else {
            message = "Move Sela to Applications, then open it from there to enable Open at Login."
            return
        }
        UserDefaults.standard.set(true, forKey: Self.configuredKey)
        guard enabled != requested else { return }
        do {
            if enabled {
                try service.register()
            } else {
                try service.unregister()
            }
            refresh()
        } catch {
            refresh()
            if enabled != requested {
                message = enabled ? "Couldn’t add Sela to Login Items." : "Couldn’t remove Sela from Login Items."
            }
        }
    }

    func openSystemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    static func isInApplications(_ app: URL, userHome: URL = .homeDirectory) -> Bool {
        let parent = app.resolvingSymlinksInPath().deletingLastPathComponent()
        let folders = [URL(filePath: "/Applications"), userHome.appending(path: "Applications")]
        return folders.contains { $0.resolvingSymlinksInPath().path == parent.path }
    }
}
