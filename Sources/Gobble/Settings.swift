import SwiftUI
import ServiceManagement

enum TriggerKey: String, CaseIterable, Identifiable {
    case option, control, command, shift
    var id: String { rawValue }
    var label: String {
        switch self {
        case .option: return "⌥ option"
        case .control: return "⌃ control"
        case .command: return "⌘ command"
        case .shift: return "⇧ shift"
        }
    }
    var flag: NSEvent.ModifierFlags {
        switch self {
        case .option: return .option
        case .control: return .control
        case .command: return .command
        case .shift: return .shift
        }
    }
}

enum PageStyle: String, CaseIterable, Identifiable {
    case a4, letter, screen
    var id: String { rawValue }
    var label: String {
        switch self {
        case .a4: return "A4"
        case .letter: return "Letter"
        case .screen: return "Screen size"
        }
    }
    /// page size in PDF points, nil means "use the image size"
    var size: CGSize? {
        switch self {
        case .a4: return CGSize(width: 595.28, height: 841.89)
        case .letter: return CGSize(width: 612, height: 792)
        case .screen: return nil
        }
    }
}

enum PDFLayout: String, CaseIterable, Identifiable {
    case flow, single
    var id: String { rawValue }
    var label: String { self == .flow ? "flowing" : "one per page" }
}

final class Prefs: ObservableObject {
    static let shared = Prefs()
    private let d = UserDefaults.standard

    @Published var trigger: TriggerKey { didSet { d.set(trigger.rawValue, forKey: "trigger") } }
    @Published var pageStyle: PageStyle { didSet { d.set(pageStyle.rawValue, forKey: "pageStyle") } }
    @Published var layout: PDFLayout { didSet { d.set(layout.rawValue, forKey: "layout") } }
    @Published var copyToClipboard: Bool { didSet { d.set(copyToClipboard, forKey: "copy") } }
    @Published var showMenuBarIcon: Bool { didSet { d.set(showMenuBarIcon, forKey: "menubar"); NotificationCenter.default.post(name: .gobbleMenuBarChanged, object: nil) } }
    @Published var playSounds: Bool { didSet { d.set(playSounds, forKey: "sounds") } }
    @Published var autoTuck: Bool { didSet { d.set(autoTuck, forKey: "autoTuck") } }
    @Published var name: String { didSet { d.set(name, forKey: "name") } } // what he calls you
    @Published var shortcuts: Bool { didSet { d.set(shortcuts, forKey: "shortcuts"); Task { @MainActor in Shortcuts.sync() } } }
    @Published var keys: [String: KeyCombo] { didSet { d.set(try? JSONEncoder().encode(keys), forKey: "keys") } } // dial action -> combo
    @Published var pageMargin: Double { didSet { d.set(pageMargin, forKey: "margin") } }
    @Published var scrollDelay: Double { didSet { d.set(scrollDelay, forKey: "scrollDelay") } }
    @Published var saveFolder: URL { didSet { d.set(saveFolder.path, forKey: "folder") } }
    @Published var launchAtLogin: Bool {
        didSet {
            do {
                if launchAtLogin { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch { NSLog("login item: \(error)") }
        }
    }

    private init() {
        d.register(defaults: ["trigger": "option", "pageStyle": "a4", "copy": true, "menubar": true,
                              "sounds": true, "autoTuck": true, "shortcuts": true, "margin": 24.0, "scrollDelay": 0.35])
        trigger = TriggerKey(rawValue: d.string(forKey: "trigger") ?? "") ?? .option
        pageStyle = PageStyle(rawValue: d.string(forKey: "pageStyle") ?? "") ?? .a4
        layout = PDFLayout(rawValue: d.string(forKey: "layout") ?? "") ?? .flow
        copyToClipboard = d.bool(forKey: "copy")
        showMenuBarIcon = d.bool(forKey: "menubar")
        playSounds = d.bool(forKey: "sounds")
        autoTuck = d.bool(forKey: "autoTuck")
        name = d.string(forKey: "name") ?? ""
        shortcuts = d.bool(forKey: "shortcuts")
        keys = d.data(forKey: "keys").flatMap { try? JSONDecoder().decode([String: KeyCombo].self, from: $0) } ?? KeyCombo.defaults
        pageMargin = d.double(forKey: "margin")
        scrollDelay = d.double(forKey: "scrollDelay")
        if let p = d.string(forKey: "folder") {
            saveFolder = URL(fileURLWithPath: p)
        } else {
            let pics = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first!
            saveFolder = pics.appendingPathComponent("Gobble")
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }
}

/// A shortcut: one key plus at least ⌘, ⌥ or ⌃.
struct KeyCombo: Codable, Equatable {
    var code: UInt16
    var mods: UInt   // NSEvent.ModifierFlags bits, same bits CGEventFlags uses
    var char: String // what the key types on its own, for labels and menus

    static let mask: NSEvent.ModifierFlags = [.command, .option, .control, .shift]
    static let defaults: [String: KeyCombo] = [
        DialAction.shot.rawValue: KeyCombo(code: 18, mods: NSEvent.ModifierFlags([.option, .shift]).rawValue, char: "1"),
        DialAction.long.rawValue: KeyCombo(code: 19, mods: NSEvent.ModifierFlags([.option, .shift]).rawValue, char: "2"),
        DialAction.pages.rawValue: KeyCombo(code: 20, mods: NSEvent.ModifierFlags([.option, .shift]).rawValue, char: "3"),
    ]
    private static let names: [UInt16: String] = [49: "space", 36: "↩", 48: "⇥", 51: "⌫", 117: "⌦", 123: "←", 124: "→", 125: "↓", 126: "↑",
                                                  122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8"]

    init(code: UInt16, mods: UInt, char: String) { self.code = code; self.mods = mods; self.char = char }

    /// nil if there's no ⌘ ⌥ or ⌃, plain keys would get in the way of typing
    init?(_ e: NSEvent) {
        let m = e.modifierFlags.intersection(Self.mask)
        guard !m.intersection([.command, .option, .control]).isEmpty else { return nil }
        code = e.keyCode
        mods = m.rawValue
        char = (e.characters(byApplyingModifiers: []) ?? "").lowercased()
    }

    var flags: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: mods) }

    var label: String {
        let f = flags
        let m = (f.contains(.control) ? "⌃" : "") + (f.contains(.option) ? "⌥" : "") + (f.contains(.shift) ? "⇧" : "") + (f.contains(.command) ? "⌘" : "")
        return m + (Self.names[code] ?? char.uppercased())
    }

    func matches(code c: Int64, flags f: CGEventFlags) -> Bool {
        UInt16(c) == code && UInt(f.rawValue) & Self.mask.rawValue == mods
    }
}

extension Notification.Name {
    static let gobbleMenuBarChanged = Notification.Name("gobbleMenuBarChanged")
}

enum Sound {
    static func play(_ name: String) {
        guard Prefs.shared.playSounds else { return }
        NSSound(named: NSSound.Name(name))?.play()
    }
}
