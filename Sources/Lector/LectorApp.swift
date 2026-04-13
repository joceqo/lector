import AppKit
import SwiftUI

@main
struct LectorApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Settings {
            EmptyView()
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let permissionManager = PermissionManager()
    private let readingSession = ReadingSession()
    private var menuBarPanel: MenuBarPanelManager?

    func applicationDidFinishLaunching(_ notification: Notification) {
        menuBarPanel = MenuBarPanelManager(
            permissionManager: permissionManager,
            readingSession: readingSession
        )
        menuBarPanel?.showPanelOnLaunch()
    }
}
