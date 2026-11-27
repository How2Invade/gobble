import AppKit
import ApplicationServices
import Carbon.HIToolbox
import os

private let keyLog = Logger(subsystem: "me.meetmangaonkar.gobble", category: "keys")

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

/// ⌥⇧1 snap, ⌥⇧2 long shot, ⌥⇧3 page shot, from anywhere.
@MainActor
enum Shortcuts {
    private static let actions: [DialAction] = [.shot, .long, .pages]
    private static var refs: [EventHotKeyRef] = []
    private static var handler: EventHandlerRef?
    static var onPress: ((DialAction) -> Void)?

    static func sync() { Prefs.shared.shortcuts ? start() : stop() }

    // dispatcher target, not app target: the app target only fires while Gobble is in front
    static func start() {
        guard refs.isEmpty else { return }
        if handler == nil {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetEventDispatcherTarget(), { _, event, _ in
                var id = EventHotKeyID()
                GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
                let i = Int(id.id)
                DispatchQueue.main.async { MainActor.assumeIsolated { if i < Shortcuts.actions.count { Shortcuts.onPress?(Shortcuts.actions[i]) } } }
                return noErr
            }, 1, &spec, nil, &handler)
        }
        for (i, key) in [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3].enumerated() {
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: OSType(0x47424C45), id: UInt32(i)) // 'GBLE'
            let err = RegisterEventHotKey(UInt32(key), UInt32(optionKey | shiftKey), id, GetEventDispatcherTarget(), 0, &ref)
            if err != noErr { keyLog.error("couldn't grab ⌥⇧\(i + 1, privacy: .public): \(err, privacy: .public)") }
            if err == noErr, let ref { refs.append(ref) }
        }
    }

    static func stop() {
        refs.forEach { UnregisterEventHotKey($0) }
        refs.removeAll()
    }
}
