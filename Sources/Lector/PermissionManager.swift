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

    func checkPermissions() {
        hasAccessibilityPermission = AXIsProcessTrusted()
        hasScreenRecordingPermission = CGPreflightScreenCaptureAccess()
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
