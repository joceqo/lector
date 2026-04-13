import AppKit
import ApplicationServices
import CoreGraphics
import SwiftUI

@MainActor
final class PermissionManager: ObservableObject {
    @Published private(set) var hasAccessibilityPermission = false
    @Published private(set) var hasScreenRecordingPermission = false

    var allPermissionsGranted: Bool {
        hasAccessibilityPermission && hasScreenRecordingPermission
    }

    private var hasAttemptedAccessibilityPrompt = false
    private var hasAttemptedScreenRecordingPrompt = false

    private var pollTimer: Timer?

    private static let accessibilityGrantedKey = "hasConfirmedAccessibilityPermission"
    private static let screenRecordingGrantedKey = "hasConfirmedScreenRecordingPermission"

    func checkPermissions() {
        // Both APIs can return false after rebuild even when granted in System Settings
        // (ad-hoc signed binary hash changes). Persist a flag on first success
        // and trust it on future checks — same pattern as Clicky.
        let axLive = AXIsProcessTrusted()
        if axLive {
            UserDefaults.standard.set(true, forKey: Self.accessibilityGrantedKey)
        }
        hasAccessibilityPermission = axLive || UserDefaults.standard.bool(forKey: Self.accessibilityGrantedKey)

        let scrLive = CGPreflightScreenCaptureAccess()
        if scrLive {
            UserDefaults.standard.set(true, forKey: Self.screenRecordingGrantedKey)
        }
        hasScreenRecordingPermission = scrLive || UserDefaults.standard.bool(forKey: Self.screenRecordingGrantedKey)
    }

    func requestAccessibilityPermission() {
        if !hasAttemptedAccessibilityPrompt {
            hasAttemptedAccessibilityPrompt = true
            let options: NSDictionary = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as NSString: true]
            AXIsProcessTrustedWithOptions(options)
        } else if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
        checkPermissions()
    }

    func requestScreenRecordingPermission() {
        if !hasAttemptedScreenRecordingPrompt {
            hasAttemptedScreenRecordingPrompt = true
            _ = CGRequestScreenCaptureAccess()
        } else if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
        checkPermissions()
    }

    func startPolling() {
        stopPolling()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.checkPermissions()
            }
        }
        if let timer = pollTimer {
            RunLoop.main.add(timer, forMode: .common)
        }
    }

    func stopPolling() {
        pollTimer?.invalidate()
        pollTimer = nil
    }
}
