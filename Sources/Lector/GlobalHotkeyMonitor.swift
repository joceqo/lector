import AppKit
import CoreGraphics

class GlobalHotkeyMonitor {

    // MARK: - Properties

    var onHotkeyPressed: (() -> Void)?
    private(set) var eventTapCreated = false
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var nsEventMonitor: Any?

    // MARK: - Start / Stop

    func start() {
        // Try CGEvent tap first (needs Accessibility permission)
        startCGEventTap()

        // Fallback: NSEvent global monitor (works without Accessibility for key combos)
        if !eventTapCreated {
            startNSEventMonitor()
        }
    }

    private func startCGEventTap() {
        let eventMask = (1 << CGEventType.keyDown.rawValue)

        eventTap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: CGEventMask(eventMask),
            callback: { _, type, event, refcon -> Unmanaged<CGEvent>? in
                guard let refcon = refcon else {
                    return Unmanaged.passUnretained(event)
                }
                let monitor = Unmanaged<GlobalHotkeyMonitor>.fromOpaque(refcon).takeUnretainedValue()

                if type == .keyDown {
                    let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
                    let flags = event.flags
                    // R = keycode 15, Cmd+Option
                    if keyCode == 15,
                       flags.contains(.maskCommand),
                       flags.contains(.maskAlternate) {
                        DispatchQueue.main.async {
                            monitor.onHotkeyPressed?()
                        }
                    }
                }

                return Unmanaged.passUnretained(event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        )

        guard let eventTap = eventTap else {
            eventTapCreated = false
            return
        }
        eventTapCreated = true
        runLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, eventTap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        CGEvent.tapEnable(tap: eventTap, enable: true)
    }

    private func startNSEventMonitor() {
        nsEventMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            // R = keycode 15, Cmd+Option
            if event.keyCode == 15,
               event.modifierFlags.contains(.command),
               event.modifierFlags.contains(.option) {
                self?.onHotkeyPressed?()
            }
        }
    }

    func stop() {
        if let eventTap = eventTap {
            CGEvent.tapEnable(tap: eventTap, enable: false)
            if let source = runLoopSource {
                CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            }
        }
        eventTap = nil
        runLoopSource = nil

        if let monitor = nsEventMonitor {
            NSEvent.removeMonitor(monitor)
            nsEventMonitor = nil
        }
    }

    deinit {
        stop()
    }
}
