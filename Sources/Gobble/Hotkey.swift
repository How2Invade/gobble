import AppKit
import ApplicationServices

enum Permissions {
    static var screen: Bool { CGPreflightScreenCaptureAccess() }
    // scrolling for you needs both: reading the UI and posting scroll events
    static var accessibility: Bool { AXIsProcessTrusted() && CGPreflightPostEventAccess() }

    static func askScreen() {
        if !CGRequestScreenCaptureAccess() {
            open("x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
        }
    }
    static func askAccessibility() {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        let trusted = AXIsProcessTrustedWithOptions(opts)
        if trusted && !CGPreflightPostEventAccess() { CGRequestPostEventAccess() }
        if !trusted {
            open("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
        }
    }
    // ⌥⇧ shortcuts: macOS hides key presses from us without input monitoring
    static var keys: Bool { CGPreflightListenEventAccess() }
    static func askKeys() {
        if !CGRequestListenEventAccess() {
            open("x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")
        }
    }
    private static func open(_ s: String) {
        if let u = URL(string: s) { NSWorkspace.shared.open(u) }
    }
}

/// Watches for a quick double tap of a modifier key (option by default).
/// A tap counts only if nothing else was pressed with it.
final class DoubleTapMonitor {
    var onDoubleTap: (() -> Void)?
    var onEscape: (() -> Void)?

    private var monitors: [Any] = []
    private var downAt: TimeInterval = 0
    private var lastTapAt: TimeInterval = 0
    private var dirty = false
    private var isDown = false

    private let tapMax: TimeInterval = 0.28
    private let gapMax: TimeInterval = 0.38

    func start() {
        stop()
        let flags: (NSEvent) -> Void = { [weak self] e in self?.handleFlags(e) }
        let keys: (NSEvent) -> Void = { [weak self] e in
            self?.dirty = true
            self?.lastTapAt = 0
            if e.keyCode == 53 { self?.onEscape?() }
        }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: flags) { monitors.append(m) }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: keys) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged, handler: { flags($0); return $0 }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { keys($0); return $0 }) { monitors.append(m) }
        // option-click is not a tap
        if let m = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] _ in
            if self?.isDown == true { self?.dirty = true }
        }) { monitors.append(m) }
    }

    func stop() {
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors.removeAll()
    }

    private func handleFlags(_ e: NSEvent) {
        let want = Prefs.shared.trigger.flag
        let mods = e.modifierFlags.intersection([.shift, .control, .option, .command])
        let now = ProcessInfo.processInfo.systemUptime

        if mods == want && !isDown {
            isDown = true
            dirty = false
            downAt = now
        } else if mods.isEmpty && isDown {
            isDown = false
            let wasQuick = now - downAt < tapMax
            if wasQuick && !dirty {
                if lastTapAt > 0 && now - lastTapAt < gapMax {
                    lastTapAt = 0
                    DispatchQueue.main.async { self.onDoubleTap?() }
                } else {
                    lastTapAt = now
                }
            } else {
                lastTapAt = 0
            }
        } else if isDown && mods != want {
            // another modifier joined in, so this is a shortcut, not a tap
            dirty = true
        }
    }
}

/// Snap, long shot and page shot keys (⌥⇧1/2/3 unless changed in settings), from anywhere.
/// macOS 15 refuses ⌥ hotkeys the normal way, so we catch the keys with an event tap (needs accessibility + input monitoring).
@MainActor
enum Shortcuts {
    static let actions: [DialAction] = [.shot, .long, .pages]
    static var paused = false // while settings is recording a new combo
    private static var tap: CFMachPort?
    private static var retry: Timer?
    static var onPress: ((DialAction) -> Void)?
    static var running: Bool { tap != nil }

    static func sync() { Prefs.shared.shortcuts ? start() : stop() }

    static func start() {
        guard tap == nil else { return }
        if retry == nil && !Permissions.keys { CGRequestListenEventAccess() } // asks once
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        // runs on the main run loop, so main actor is safe in here
        guard Permissions.keys, let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                                          eventsOfInterest: mask, callback: { _, type, event, _ in
            MainActor.assumeIsolated { Shortcuts.handle(type, event) ? nil : Unmanaged.passUnretained(event) }
        }, userInfo: nil) else {
            // no permission yet, try again in a bit
            retry = retry ?? Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { _ in MainActor.assumeIsolated { start() } }
            return
        }
        tap = t
        retry?.invalidate(); retry = nil
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, t, 0), .commonModes)
        CGEvent.tapEnable(tap: t, enable: true)
    }

    /// shows the current combo on a menu item
    static func label(_ item: NSMenuItem, _ a: DialAction) {
        let k = Prefs.shared.shortcuts ? Prefs.shared.keys[a.rawValue] : nil
        item.keyEquivalent = k?.char ?? ""
        item.keyEquivalentModifierMask = k?.flags ?? []
    }

    static func stop() {
        retry?.invalidate(); retry = nil
        if let tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
        tap = nil
    }

    /// true = we ate the key
    private static func handle(_ type: CGEventType, _ e: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        }
        let code = e.getIntegerValueField(.keyboardEventKeycode)
        let keys = Prefs.shared.keys
        guard type == .keyDown, !paused,
              let a = actions.first(where: { keys[$0.rawValue]?.matches(code: code, flags: e.flags) == true }) else { return false }
        if e.getIntegerValueField(.keyboardEventAutorepeat) == 0 { DispatchQueue.main.async { onPress?(a) } }
        return true
    }
}
