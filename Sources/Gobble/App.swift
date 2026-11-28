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
    private var markupWindow: NSWindow?

    private var session: ScrollSession?
    private var hud: FloatingPanel?
    private var ribbon: FloatingPanel?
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
        Updates.start()

        hotkey.onDoubleTap = { [weak self] in
            guard let self, !self.busy else { return }
            if self.touring { NotificationCenter.default.post(name: .gobbleTourTap, object: nil); return }
            self.mascot.toggle()
        }
        hotkey.onEscape = { [weak self] in
            guard let self else { return }
            if AreaSelector.cancel() { return }
            if let s = self.session { s.stop() } else { self.mascot.escape() }
        }
        hotkey.start()
        Shortcuts.onPress = { [weak self] a in
            guard let self, !self.busy else { return }
            if self.touring { NotificationCenter.default.post(name: .gobbleTourKey, object: a.rawValue); return }
            self.mascot.hide()
            self.perform(a)
        }
        Shortcuts.sync()

        mascot.onAction = { [weak self] a in self?.perform(a) }
        buildMainMenu()

        updateStatusItem()
        NotificationCenter.default.addObserver(forName: .gobbleMenuBarChanged, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.updateStatusItem() }
        }

        if !UserDefaults.standard.bool(forKey: "welcomed") {
            showOnboarding(from: OnboardStep(rawValue: UserDefaults.standard.integer(forKey: "onboardStep")) ?? .hello)
        } else if !Permissions.screen || !Permissions.accessibility {
            showOnboarding(from: .permissions)
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self.mascot.show(at: self.screenCenter) }
        }
    }

    /// opening the app again (from Finder, Spotlight) brings the little guy back
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // dock icon opens the sketchbook, otherwise call the mascot
        if NSApp.activationPolicy() == .regular { showLibrary() } else { mascot.show(at: screenCenter) }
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
            if Updates.enabled {
                let u = NSMenuItem(title: "Check for Updates…", action: #selector(checkUpdates), keyEquivalent: "")
                u.target = self
                m.addItem(u)
            }
            m.addItem(.separator())
            let q = NSMenuItem(title: "Quit Gobble", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
            m.addItem(q)
            m.delegate = self
            item.menu = m
            statusItem = item
        } else if let s = statusItem {
            NSStatusBar.system.removeStatusItem(s)
            statusItem = nil
        }
    }

    @objc private func summon() { mascot.show(at: screenCenter) }
    @objc private func checkUpdates() { Updates.check() }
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
        showOnboarding(from: .permissions)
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
        defer { busy = false; session = nil; ([hud, ribbon, outline] as [NSPanel?]).forEach { $0?.orderOut(nil) }; hud = nil; ribbon = nil; outline = nil }
        mascot.hide()
        ResultCard.dismiss()
        let hint = pages ? "pick the part that scrolls · I'll turn it into pages" : "pick the part that scrolls · I'll stitch it into one long shot"
        guard let rect = await AreaSelector.pick(hint: hint, smart: true) else { return }

        let s = ScrollSession(rect: rect)
        session = s
        let hm = CaptureHUDModel()
        hm.pages = pages
        hm.frameHeight = Int(rect.height * ScreenCapturer.shared.scale(for: rect))
        showHUD(hm, near: rect, stop: { s.stop() }, cancel: { s.cancel() })
        showRibbon(hm, near: rect)
        outline = FrameOutline(around: rect)
        outline?.orderFrontRegardless()
        s.onProgress = { f, h in hm.frames = f; hm.height = h }
        s.onStrip = { hm.add($0) }

        do {
            guard let result = try await s.run() else { return }
            guard result.scrolled else {
                mascot.show(at: CGPoint(x: rect.midX, y: rect.midY))
                mascot.model.say("this one won't scroll for me. try dragging a box over just the scrolling part", for: 5)
                return
            }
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

    /// the "captured so far" ribbon goes beside the area, wherever there's room
    private func showRibbon(_ m: CaptureHUDModel, near r: CGRect) {
        let screen = Geo.screen(for: r)?.visibleFrame ?? r
        let maxH = min(r.height, screen.height * 0.7) - 60
        let size = CGSize(width: 150, height: maxH + 70)
        let p = FloatingPanel(size: size)
        p.level = .statusBar
        p.ignoresMouseEvents = true
        let host = NSHostingView(rootView: RibbonView(model: m, maxHeight: maxH))
        host.frame.size = size
        p.contentView = host
        var x = r.maxX + 12
        if x + size.width > screen.maxX { x = r.minX - size.width - 12 }
        if x < screen.minX { x = r.maxX - size.width - 12 } // no room outside: sit inside the right edge (it's left out of the capture)
        let y = min(max(r.maxY - size.height, screen.minY), screen.maxY - size.height)
        p.setFrameOrigin(CGPoint(x: x, y: y))
        p.orderFrontRegardless()
        ribbon = p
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

    private func makeWindow<V: View>(_ title: String, _ view: V, size: CGSize, resizable: Bool, custom: NSWindow? = nil) -> NSWindow {
        var style: NSWindow.StyleMask = [.titled, .closable, .fullSizeContentView, .miniaturizable]
        if resizable { style.insert(.resizable) }
        let w = custom ?? NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: style, backing: .buffered, defer: false)
        w.styleMask = style
        w.setContentSize(size)
        w.title = title
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.isReleasedWhenClosed = false
        w.appearance = NSAppearance(named: .aqua)
        w.collectionBehavior.insert(.moveToActiveSpace) // open on the desktop you're on
        w.contentView = NSHostingView(rootView: view)
        w.center()
        w.setFrameAutosaveName(title)
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.windowClosed() }
        }
        return w
    }

    // MARK: dock

    /// Dock icon and menu bar only while a window is open.
    /// With none open it goes back to living quietly in the background.
    private func becomeRegularApp() {
        if NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
    }

    private func windowClosed() {
        DispatchQueue.main.async {
            let open = [self.libraryWindow, self.settingsWindow, self.onboardingWindow, self.markupWindow].contains { $0?.isVisible == true }
            if !open { NSApp.setActivationPolicy(.accessory) }
        }
    }

    private func buildMainMenu() {
        let main = NSMenu()
        func menu(_ title: String, _ items: [NSMenuItem]) {
            let holder = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            let m = NSMenu(title: title)
            items.forEach { m.addItem($0) }
            m.delegate = self
            holder.submenu = m
            main.addItem(holder)
        }
        func item(_ t: String, _ sel: Selector?, _ key: String = "", _ mods: NSEvent.ModifierFlags = .command, target: AnyObject? = nil) -> NSMenuItem {
            let i = NSMenuItem(title: t, action: sel, keyEquivalent: key)
            i.keyEquivalentModifierMask = mods
            i.target = target
            return i
        }
        func pick(_ t: String, _ a: DialAction, _ key: String = "", _ mods: NSEvent.ModifierFlags = .command) -> NSMenuItem {
            let i = item(t, #selector(menuPick(_:)), key, mods, target: self)
            i.representedObject = a.rawValue
            return i
        }
        menu("Gobble", [
            item("About Gobble", #selector(NSApplication.orderFrontStandardAboutPanel(_:))),
            .separator(),
            pick("Settings…", .settings, ","),
            item("Check for Updates…", #selector(checkUpdates), target: self),
            .separator(),
            item("Hide Gobble", #selector(NSApplication.hide(_:)), "h"),
            item("Quit Gobble", #selector(NSApplication.terminate(_:)), "q"),
        ])
        menu("File", [
            pick("Snap an Area", .shot),
            pick("Long Shot", .long),
            pick("Page Shot", .pages),
            .separator(),
            pick("Sketchbook", .library, "o"),
            item("Close Window", #selector(NSWindow.performClose(_:)), "w"),
        ])
        menu("Edit", [
            item("Undo", Selector(("undo:")), "z"),
            item("Redo", Selector(("redo:")), "z", [.command, .shift]),
            .separator(),
            item("Cut", #selector(NSText.cut(_:)), "x"),
            item("Copy", #selector(NSText.copy(_:)), "c"),
            item("Paste", #selector(NSText.paste(_:)), "v"),
            item("Select All", #selector(NSText.selectAll(_:)), "a"),
        ])
        menu("Window", [
            item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"),
            item("Zoom", #selector(NSWindow.performZoom(_:)), ""),
        ])
        NSApp.mainMenu = main
        NSApp.windowsMenu = main.items.last?.submenu
    }

    func showLibrary() {
        Library.shared.sync()
        if libraryWindow == nil { libraryWindow = makeWindow("Gobble", LibraryView(), size: CGSize(width: 980, height: 680), resizable: true, custom: LibraryWindow()) }
        present(libraryWindow)
    }

    func showSettings() {
        if settingsWindow == nil { settingsWindow = makeWindow("Gobble Settings", SettingsView(), size: CGSize(width: 460, height: 640), resizable: false) }
        present(settingsWindow)
    }

    func showMarkup(_ shot: Shot) {
        guard let img = Library.shared.fullImage(shot) else { NSSound.beep(); return }
        markupWindow?.close()
        // fit the shot on screen, toolbar on top
        let vf = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame
        let s = Exporter.imageScale(img)
        let iw = CGFloat(img.width) / s, ih = CGFloat(img.height) / s
        let k = min(1, (vf.width * 0.8 - 36) / iw, (vf.height * 0.85 - 110) / ih)
        let size = CGSize(width: max(720, iw * k + 36), height: max(420, ih * k + 110))
        let w = makeWindow("Mark up", MarkupView(shot: shot, image: img, close: { [weak self] in self?.markupWindow?.close() }),
                           size: size, resizable: true)
        w.setFrameAutosaveName("") // always fit the new shot
        w.center()
        markupWindow = w
        present(w)
    }

    func showOnboarding(from start: OnboardStep = .hello) {
        if onboardingWindow?.isVisible == true { present(onboardingWindow); return }
        let size = CGSize(width: 540, height: 690)
        let w = makeWindow("Welcome to Gobble", OnboardingView(start: start, done: { [weak self] in
            UserDefaults.standard.set(true, forKey: "welcomed")
            self?.onboardingWindow?.close()
            guard let self else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                self.mascot.show(at: self.screenCenter)
                self.mascot.model.say("hi \(Persona.firstName)! I'll be around")
            }
        }), size: size, resizable: false)
        w.setFrameAutosaveName("")
        w.setContentSize(size)
        w.center()
        onboardingWindow = w
        present(w)
    }

    /// while the tour is open, the hotkeys are for practice
    private var touring: Bool { onboardingWindow?.isVisible == true }

    private func present(_ w: NSWindow?) {
        becomeRegularApp()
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

extension AppController: NSMenuDelegate {
    // keeps the snap / long / page items showing whatever shortcut is set
    func menuNeedsUpdate(_ menu: NSMenu) {
        for i in menu.items {
            if let r = i.representedObject as? String, let a = DialAction(rawValue: r), Shortcuts.actions.contains(a) { Shortcuts.label(i, a) }
        }
    }
}
