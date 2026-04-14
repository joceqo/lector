import AppKit
import SwiftUI

extension Notification.Name {
    static let lectorDismissPanel = Notification.Name("lectorDismissPanel")
}

final class KeyablePanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

@MainActor
final class MenuBarPanelManager: NSObject {
    private let permissionManager: PermissionManager
    private let readingSession: ReadingSession

    private var statusItem: NSStatusItem?
    private var panel: KeyablePanel?
    private var hostingView: NSHostingView<PanelView>?
    private var globalEventMonitor: Any?
    private var monitorInstallWorkItem: DispatchWorkItem?
    private var dismissObserver: NSObjectProtocol?

    init(permissionManager: PermissionManager, readingSession: ReadingSession) {
        self.permissionManager = permissionManager
        self.readingSession = readingSession
        super.init()
        dismissObserver = NotificationCenter.default.addObserver(
            forName: .lectorDismissPanel,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.hidePanel()
            }
        }
        setUpStatusItem()
        setUpPanel()
    }

    deinit {
        if let dismissObserver {
            NotificationCenter.default.removeObserver(dismissObserver)
        }
    }

    func showPanelOnLaunch() {
        permissionManager.checkPermissions()
        guard !permissionManager.allPermissionsGranted else { return }
        let work = DispatchWorkItem { [weak self] in
            self?.showPanel()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    private func setUpStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = NSImage(
            systemSymbolName: "speaker.wave.2",
            accessibilityDescription: "Lector"
        )
        item.button?.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 18, weight: .regular)
        item.button?.image?.isTemplate = true
        item.button?.target = self
        item.button?.action = #selector(togglePanel(_:))
        item.button?.sendAction(on: [.leftMouseUp])
        statusItem = item
    }

    private func setUpPanel() {
        let root = PanelView(
            readingSession: readingSession,
            speechEngine: readingSession.speechEngine,
            permissionManager: permissionManager
        )
        let host = NSHostingView(rootView: root)
        host.translatesAutoresizingMaskIntoConstraints = false

        let panel = KeyablePanel(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 400),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hasShadow = true
        panel.isMovableByWindowBackground = false
        panel.contentView = host

        NSLayoutConstraint.activate([
            host.leadingAnchor.constraint(equalTo: panel.contentView!.leadingAnchor),
            host.trailingAnchor.constraint(equalTo: panel.contentView!.trailingAnchor),
            host.topAnchor.constraint(equalTo: panel.contentView!.topAnchor),
            host.bottomAnchor.constraint(equalTo: panel.contentView!.bottomAnchor),
            host.widthAnchor.constraint(equalToConstant: 320),
        ])

        self.panel = panel
        hostingView = host
        resizePanelToFitContent()
    }

    private func resizePanelToFitContent() {
        guard let panel, let host = hostingView else { return }
        host.needsLayout = true
        host.layoutSubtreeIfNeeded()
        let h = max(host.fittingSize.height, 120)
        var frame = panel.frame
        frame.size.height = h
        frame.size.width = 320
        panel.setFrame(frame, display: false)
    }

    @objc private func togglePanel(_ sender: Any?) {
        guard let panel else { return }
        if panel.isVisible {
            hidePanel()
        } else {
            showPanel()
        }
    }

    func showPanel() {
        guard let panel, let button = statusItem?.button else { return }
        permissionManager.checkPermissions()
        resizePanelToFitContent()

        let buttonFrame = button.window?.convertToScreen(button.frame) ?? button.frame
        let panelSize = panel.frame.size
        let x = buttonFrame.midX - panelSize.width / 2
        let y = buttonFrame.minY - panelSize.height - 4
        panel.setFrameOrigin(NSPoint(x: x, y: y))

        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        permissionManager.startPolling()
        scheduleOutsideClickMonitor()
    }

    func hidePanel() {
        cancelOutsideClickMonitor()
        permissionManager.stopPolling()
        panel?.orderOut(nil)
    }

    private func scheduleOutsideClickMonitor() {
        cancelOutsideClickMonitor()
        let work = DispatchWorkItem { [weak self] in
            self?.installOutsideClickMonitor()
        }
        monitorInstallWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    private func cancelOutsideClickMonitor() {
        monitorInstallWorkItem?.cancel()
        monitorInstallWorkItem = nil
        if let globalEventMonitor {
            NSEvent.removeMonitor(globalEventMonitor)
            self.globalEventMonitor = nil
        }
    }

    private func installOutsideClickMonitor() {
        guard globalEventMonitor == nil else { return }
        globalEventMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in
                self?.handlePossibleOutsideClick()
            }
        }
    }

    private func handlePossibleOutsideClick() {
        guard let panel, panel.isVisible else { return }
        let mouse = NSEvent.mouseLocation
        if !panel.frame.contains(mouse) {
            hidePanel()
        }
    }
}
