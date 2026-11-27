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
    @Published var shortcuts: Bool { didSet { d.set(shortcuts, forKey: "shortcuts"); Task { @MainActor in Shortcuts.sync() } } }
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
        shortcuts = d.bool(forKey: "shortcuts")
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

extension Notification.Name {
    static let gobbleMenuBarChanged = Notification.Name("gobbleMenuBarChanged")
}

enum Sound {
    static func play(_ name: String) {
        guard Prefs.shared.playSounds else { return }
        NSSound(named: NSSound.Name(name))?.play()
    }
}
