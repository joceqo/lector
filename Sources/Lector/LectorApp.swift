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
    private let hotkeyMonitor = GlobalHotkeyMonitor()
    private let readingIndicator = ReadingIndicatorManager()

    private func log(_ msg: String) {
        let line = "[\(Date())] \(msg)\n"
        let path = "/tmp/lector.log"
        if let fh = FileHandle(forWritingAtPath: path) {
            fh.seekToEndOfFile()
            fh.write(line.data(using: .utf8)!)
            fh.closeFile()
        } else {
            FileManager.default.createFile(atPath: path, contents: line.data(using: .utf8))
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        log("applicationDidFinishLaunching")

        // Prompt Accessibility if not trusted — registers this binary with macOS
        if !AXIsProcessTrusted() {
            let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            AXIsProcessTrustedWithOptions(opts)
            log("AX not trusted — prompted system dialog")
        } else {
            log("AX trusted")
        }

        menuBarPanel = MenuBarPanelManager(
            permissionManager: permissionManager,
            readingSession: readingSession
        )
        menuBarPanel?.showPanelOnLaunch()

        readingIndicator.bind(to: readingSession)

        hotkeyMonitor.onHotkeyPressed = { [weak self] in
            Task { @MainActor in
                self?.log("hotkey pressed!")
                self?.readingSession.startReading()
            }
        }

        hotkeyMonitor.start()
        log("hotkeyMonitor.start() called, eventTap exists: \(hotkeyMonitor.eventTapCreated)")

        // Retry every 3s until AX is granted and event tap succeeds
        if !hotkeyMonitor.eventTapCreated {
            Task { @MainActor in
                for _ in 0..<60 { // try for 3 minutes
                    try? await Task.sleep(for: .seconds(3))
                    if self.hotkeyMonitor.eventTapCreated { break }
                    if AXIsProcessTrusted() {
                        self.hotkeyMonitor.stop()
                        self.hotkeyMonitor.start()
                        self.log("retried hotkey — eventTap: \(self.hotkeyMonitor.eventTapCreated)")
                        if self.hotkeyMonitor.eventTapCreated { break }
                    } else {
                        self.log("AX still not trusted, retrying...")
                    }
                }
            }
        }
    }
}
