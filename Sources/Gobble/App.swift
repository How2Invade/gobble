import AppKit
import SwiftUI

@main
enum Main {
    @MainActor static func main() {
        let app = NSApplication.shared
        let delegate = AppController.shared
        app.delegate = delegate
        app.setActivationPolicy(.accessory) // no dock icon, lives in the background
        app.run()
    }
}

@MainActor
final class AppController: NSObject, NSApplicationDelegate {
    static let shared = AppController()

    let hotkey = DoubleTapMonitor()
    let mascot = MascotController()
    private var statusItem: NSStatusItem?
    private var libraryWindow: NSWindow?
    private var settingsWindow: NSWindow?
    private var onboardingWindow: NSWindow?

    private var session: ScrollSession?
    private var hud: FloatingPanel?
    private var outline: FrameOutline?
    private var busy = false

    func applicationDidFinishLaunching(_ n: Notification) {
        Fonts.register()
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--selftest"), i + 1 < args.count {
            SelfTest.run(out: URL(fileURLWithPath: args[i + 1]))
            exit(0)
        }
        _ = Library.shared

        hotkey.onDoubleTap = { [weak self] in
            guard let self, !self.busy else { return }
            self.mascot.toggle()
        }
        hotkey.onEscape = { [weak self] in
            guard let self else { return }
            if let s = self.session { s.stop() } else { self.mascot.escape() }
        }
        hotkey.start()

        mascot.onAction = { [weak self] a in self?.perform(a) }

        updateStatusItem()
        NotificationCenter.default.addObserver(forName: .gobbleMenuBarChanged, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.updateStatusItem() }
        }

        if !Permissions.screen || !Permissions.accessibility || !UserDefaults.standard.bool(forKey: "welcomed") {
            showOnboarding()
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self.mascot.show(at: self.screenCenter) }
        }
    }

    /// opening the app again (from Finder, Spotlight) brings the little guy back
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        mascot.show(at: screenCenter)
        return false
    }

    private var screenCenter: CGPoint {
        let f = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame
        return CGPoint(x: f.midX, y: f.midY)
    }

    // MARK: menu bar

    private func updateStatusItem() {
        if Prefs.shared.showMenuBarIcon {
            guard statusItem == nil else { return }
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            if let img = Art.mascot("idle") {
                let small = NSImage(size: CGSize(width: 18, height: 19.6), flipped: false) { r in img.draw(in: r); return true }
                item.button?.image = small
            }
            let m = NSMenu()
            func add(_ t: String, _ key: String, _ a: DialAction?) {
                let i = NSMenuItem(title: t, action: #selector(menuPick(_:)), keyEquivalent: key)
                i.target = self
                i.representedObject = a?.rawValue
                m.addItem(i)
            }
            let summon = NSMenuItem(title: "Call Gobble  (double tap \(Prefs.shared.trigger.label))", action: #selector(summon), keyEquivalent: "")
            summon.target = self
            m.addItem(summon)
            m.addItem(.separator())
            add("Snap an Area", "", .shot)
            add("Long Shot", "", .long)
            add("Page Shot (PDF)", "", .pages)
            m.addItem(.separator())
            add("Sketchbook", "", .library)
            add("Settings…", ",", .settings)
            m.addItem(.separator())
            let q = NSMenuItem(title: "Quit Gobble", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
            m.addItem(q)
            item.menu = m
            statusItem = item
        } else if let s = statusItem {
            NSStatusBar.system.removeStatusItem(s)
            statusItem = nil
        }
    }

    @objc private func summon() { mascot.show(at: screenCenter) }
    @objc private func menuPick(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String, let a = DialAction(rawValue: raw) { perform(a) }
    }

    // MARK: actions

    func perform(_ a: DialAction) {
        switch a {
        case .shot: Task { await snap() }
        case .long: Task { await scrolling(pages: false) }
        case .pages: Task { await scrolling(pages: true) }
        case .library: showLibrary()
        case .settings: showSettings()
        case .belly: mascot.show()
        }
    }

    private func needScreen() -> Bool {
        if Permissions.screen { return true }
        Permissions.askScreen()
        showOnboarding()
        return false
    }

    func snap() async {
        guard !busy, needScreen() else { return }
        busy = true
        defer { busy = false }
        mascot.hide()
        ResultCard.dismiss()
        guard let rect = await AreaSelector.pick(hint: "drag to snap · click a window · space for full screen · esc to bail") else { return }
        do {
            try await ScreenCapturer.shared.refresh()
            let img = try await ScreenCapturer.shared.capture(rect)
            Sound.play("Tink")
            let shot = try Library.shared.addImage(img, kind: .shot)
            if Prefs.shared.copyToClipboard { copy(img) }
            ResultCard.show(shot)
        } catch {
            alert("couldn't take that one", error.localizedDescription)
        }
    }

    func scrolling(pages: Bool) async {
        guard !busy, needScreen() else { return }
        if !Permissions.accessibility {
            Permissions.askAccessibility()
            alert("one more permission", "To scroll pages for you, Gobble needs Accessibility access. Turn it on in System Settings, then try again.")
            return
        }
        busy = true
        defer { busy = false; session = nil; hud?.orderOut(nil); hud = nil; outline?.orderOut(nil); outline = nil }
        mascot.hide()
        ResultCard.dismiss()
        let hint = pages ? "pick the part that scrolls · I'll turn it into pages" : "pick the part that scrolls · I'll stitch it into one long shot"
        guard let rect = await AreaSelector.pick(hint: hint) else { return }

        let s = ScrollSession(rect: rect)
        session = s
        let hm = CaptureHUDModel()
        hm.pages = pages
        showHUD(hm, near: rect, stop: { s.stop() }, cancel: { s.cancel() })
        outline = FrameOutline(around: rect)
        outline?.orderFrontRegardless()
        s.onProgress = { f, h in hm.frames = f; hm.height = h }

        do {
            guard let result = try await s.run() else { return }
            Sound.play("Glass")
            let shot: Shot
            if pages {
                shot = try Library.shared.addPages(tall: result.image, frameHeight: result.frameHeight, scale: result.scale)
            } else {
                shot = try Library.shared.addImage(result.image, kind: .long)
                if Prefs.shared.copyToClipboard { copy(result.image) }
            }
            ResultCard.show(shot)
        } catch {
            alert("that scroll went sideways", error.localizedDescription)
        }
    }

    private func showHUD(_ m: CaptureHUDModel, near r: CGRect, stop: @escaping () -> Void, cancel: @escaping () -> Void) {
        let p = FloatingPanel(size: CGSize(width: 420, height: 90))
        p.level = .statusBar
        let host = NSHostingView(rootView: CaptureHUDView(model: m, stop: stop, cancel: cancel))
        let size = host.fittingSize
        host.frame.size = size
        p.setContentSize(size)
        p.contentView = host
        let screen = Geo.screen(for: r)?.visibleFrame ?? r
        // under the area if there's room, otherwise on top of it
        var y = r.minY - size.height - 6
        if y < screen.minY { y = r.maxY + 6 }
        if y + size.height > screen.maxY { y = screen.minY + 12 }
        let x = min(max(r.midX - size.width / 2, screen.minX + 8), screen.maxX - size.width - 8)
        p.setFrameOrigin(CGPoint(x: x, y: y))
        p.orderFrontRegardless()
        hud = p
    }

    private func copy(_ img: CGImage) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects([NSImage(cgImage: img, size: .zero)])
    }

    private func alert(_ title: String, _ msg: String) {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = title
        a.informativeText = msg
        a.runModal()
    }

    // MARK: windows

    private func makeWindow<V: View>(_ title: String, _ view: V, size: CGSize, resizable: Bool) -> NSWindow {
        var style: NSWindow.StyleMask = [.titled, .closable, .fullSizeContentView, .miniaturizable]
        if resizable { style.insert(.resizable) }
        let w = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: style, backing: .buffered, defer: false)
        w.title = title
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.isReleasedWhenClosed = false
        w.appearance = NSAppearance(named: .aqua)
        w.contentView = NSHostingView(rootView: view)
        w.center()
        return w
    }

    func showLibrary() {
        Library.shared.sync()
        if libraryWindow == nil { libraryWindow = makeWindow("Gobble", LibraryView(), size: CGSize(width: 980, height: 680), resizable: true) }
        present(libraryWindow)
    }

    func showSettings() {
        if settingsWindow == nil { settingsWindow = makeWindow("Gobble Settings", SettingsView(), size: CGSize(width: 460, height: 640), resizable: false) }
        present(settingsWindow)
    }

    func showOnboarding() {
        if onboardingWindow == nil {
            onboardingWindow = makeWindow("Welcome to Gobble", OnboardingView(done: { [weak self] in
                UserDefaults.standard.set(true, forKey: "welcomed")
                self?.onboardingWindow?.close()
                if let c = self?.screenCenter { self?.mascot.show(at: c) }
            }), size: CGSize(width: 460, height: 560), resizable: false)
        }
        present(onboardingWindow)
    }

    private func present(_ w: NSWindow?) {
        NSApp.activate(ignoringOtherApps: true)
        w?.makeKeyAndOrderFront(nil)
    }

    static func relaunch() {
        let path = Bundle.main.bundlePath
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", "sleep 0.6; open \"\(path)\""]
        try? task.run()
        NSApp.terminate(nil)
    }
}
