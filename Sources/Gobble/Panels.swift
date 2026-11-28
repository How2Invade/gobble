import SwiftUI
import Combine
import AppKit

// MARK: - settings

struct SettingsView: View {
    @ObservedObject var p = Prefs.shared

    var body: some View {
        ZStack {
            PaperBackground().ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(spacing: 12) {
                        if let f = Art.mascot("blink") { Image(nsImage: f).resizable().aspectRatio(contentMode: .fit).frame(width: 46).rotationEffect(.degrees(5)) }
                        Text("settings").font(Fonts.script(24))
                    }

                    section("call me with") {
                        Text("double tap this key").font(Fonts.hand(12)).foregroundStyle(Ink.graphite)
                        ChipPicker(options: TriggerKey.allCases.map { ($0, $0.label) }, selection: $p.trigger)
                    }
                    section("pages") {
                        Text("how PDFs and docs get cut up").font(Fonts.hand(12)).foregroundStyle(Ink.graphite)
                        ChipPicker(options: PageStyle.allCases.map { ($0, $0.label) }, selection: $p.pageStyle)
                        Text("when combining shots").font(Fonts.hand(12)).foregroundStyle(Ink.graphite)
                        ChipPicker(options: PDFLayout.allCases.map { ($0, $0.label) }, selection: $p.layout)
                        HStack {
                            Text("margin").font(Fonts.hand(13))
                            Slider(value: $p.pageMargin, in: 0...60, step: 4).frame(width: 160).tint(Ink.pencil)
                            Text("\(Int(p.pageMargin)) pt").font(Fonts.hand(12)).foregroundStyle(Ink.graphite)
                        }
                    }
                    section("scrolling") {
                        HStack {
                            Text("wait between scrolls").font(Fonts.hand(13))
                            Slider(value: $p.scrollDelay, in: 0.15...1.2, step: 0.05).frame(width: 160).tint(Ink.pencil)
                            Text(String(format: "%.2fs", p.scrollDelay)).font(Fonts.hand(12)).foregroundStyle(Ink.graphite)
                        }
                        Text("slow sites that load stuff while you scroll like a longer wait").font(Fonts.hand(11)).foregroundStyle(Ink.graphite)
                    }
                    section("shortcuts") {
                        row("use shortcuts", $p.shortcuts)
                        if p.shortcuts {
                            ForEach(Shortcuts.actions) { a in
                                HStack { Text(a.label).font(Fonts.hand(14)); Spacer(); ShortcutField(action: a) }
                            }
                            Text("click one, then press the new keys. esc cancels, ⌫ clears").font(Fonts.hand(11)).foregroundStyle(Ink.graphite)
                        }
                    }
                    section("little things") {
                        row("copy shots to clipboard", $p.copyToClipboard)
                        row("tuck me away when idle", $p.autoTuck)
                        row("sounds", $p.playSounds)
                        row("show me in the menu bar", $p.showMenuBarIcon)
                        row("open at login", $p.launchAtLogin)
                    }
                    section("where shots go") {
                        HStack {
                            Text(p.saveFolder.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")).font(Fonts.hand(12)).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Button("change") { pickFolder() }.buttonStyle(SketchButtonStyle(seed: 14, size: 13))
                        }
                    }
                    section("permissions") {
                        PermissionRow(title: "see the screen", ok: Permissions.screen, action: Permissions.askScreen)
                        PermissionRow(title: "scroll + hear the hotkey", ok: Permissions.accessibility, action: Permissions.askAccessibility)
                        PermissionRow(title: "catch shortcuts", ok: Shortcuts.running, action: Permissions.askKeys)
                    }
                    Text("made by Meet Mangaonkar").font(Fonts.script(13)).foregroundStyle(Ink.graphite).frame(maxWidth: .infinity)
                }
                .padding(28)
            }
        }
        .frame(width: 460, height: 640)
    }

    private func section<C: View>(_ title: String, @ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(Fonts.hand(16)).foregroundStyle(Ink.pencil)
                .background(alignment: .bottom) { Rectangle().fill(Ink.highlighter.opacity(0.6)).frame(height: 8).offset(y: -3) }
            c()
        }
    }

    private func row(_ t: String, _ b: Binding<Bool>) -> some View {
        HStack { Text(t).font(Fonts.hand(14)); Spacer(); SketchToggle(isOn: b).accessibilityLabel(t) }
    }

    private func pickFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let u = panel.url {
            p.saveFolder = u
            Library.shared.load()
        }
    }
}

struct PermissionRow: View {
    let title: String
    let ok: Bool
    let action: () -> Void
    var body: some View {
        HStack {
            Text(ok ? "✓" : "✗").font(Fonts.hand(16)).foregroundStyle(ok ? Ink.greenPencil : Ink.redPencil).frame(width: 22)
            Text(title).font(Fonts.hand(13))
            Spacer()
            if !ok { Button("allow") { action() }.buttonStyle(SketchButtonStyle(fill: Ink.highlighter, seed: title.count, size: 13)) }
        }
    }
}

// MARK: - first run

struct OnboardingView: View {
    @ObservedObject var p = Prefs.shared
    @State private var screen = Permissions.screen
    @State private var ax = Permissions.accessibility
    let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
    let done: () -> Void

    var body: some View {
        ZStack {
            PaperBackground().ignoresSafeArea()
            VStack(spacing: 18) {
                if let f = Art.mascot("happy") {
                    Image(nsImage: f).resizable().aspectRatio(contentMode: .fit).frame(width: 120).rotationEffect(.degrees(-4))
                }
                Text("hi, I'm Gobble").font(Fonts.script(26))
                Text("I take screenshots, scroll through long pages for you,\nand eat files to turn them into PDFs.")
                    .font(Fonts.hand(14)).multilineTextAlignment(.center).foregroundStyle(Ink.graphite)

                VStack(alignment: .leading, spacing: 12) {
                    PermissionRow(title: "let me see the screen", ok: screen, action: Permissions.askScreen)
                    PermissionRow(title: "let me scroll + hear the hotkey", ok: ax, action: Permissions.askAccessibility)
                }
                .padding(16)
                .sketched(radius: 14, fill: .white.opacity(0.45), seed: 18)

                if screen && ax {
                    Text("all set! double tap \(p.trigger.label) anywhere").font(Fonts.hand(15))
                        .padding(.horizontal, 8).background(Ink.highlighter.opacity(0.6))
                    Button("let's go") { done() }.buttonStyle(SketchButtonStyle(fill: Ink.highlighter, seed: 3, size: 16))
                } else {
                    Text("after allowing screen access macOS may want me to restart").font(Fonts.hand(11)).foregroundStyle(Ink.graphite)
                    HStack {
                        Button("restart Gobble") { AppController.relaunch() }.buttonStyle(SketchButtonStyle(seed: 6, size: 13))
                        Button("later") { done() }.buttonStyle(SketchButtonStyle(seed: 11, size: 13))
                    }
                }
            }
            .padding(34)
        }
        .frame(width: 460, height: 560)
        .onReceive(timer) { _ in
            screen = Permissions.screen
            let nowAx = Permissions.accessibility
            if nowAx && !ax { AppController.shared.hotkey.start() } // monitors need restarting once trusted
            ax = nowAx
        }
    }
}

// MARK: - the polaroid that pops up after a capture

struct ResultCardView: View {
    let shot: Shot
    let url: URL
    let preview: () -> Void
    let keep: () -> Void
    let toss: () -> Void
    @State private var hover = false

    var body: some View {
        VStack(spacing: 8) {
            ThumbView(url: url)
                .frame(maxWidth: 220, maxHeight: 160)
                .background(Color.white)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Ink.pencil.opacity(0.2), lineWidth: 1))
                .overlay(alignment: .bottom) {
                    if hover {
                        Text("click to preview").font(Fonts.hand(11)).padding(.horizontal, 8).padding(.vertical, 2)
                            .background(Ink.paper.opacity(0.95), in: Capsule()).padding(6)
                            .transition(.opacity)
                    }
                }
                .onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider() }
                .onTapGesture { preview() }
            Text(shot.pages > 1 ? "\(shot.kind.label) · \(shot.pages) pages" : shot.kind.label).font(Fonts.hand(12)).foregroundStyle(Ink.graphite)
            HStack(spacing: 6) {
                Button("preview") { preview() }.buttonStyle(SketchButtonStyle(seed: 31, size: 12))
                Button("yeah") { keep() }.buttonStyle(SketchButtonStyle(fill: Ink.highlighter, seed: 32, size: 12))
                Button("nah") { toss() }.buttonStyle(SketchButtonStyle(fill: Ink.redPencil.opacity(0.25), seed: 33, size: 12))
                    .help("throw it away")
            }
            DownloadBar(st: LibraryState.shared, list: [shot], size: 12)
        }
        .padding(14)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Ink.pencil.opacity(hover ? 0.4 : 0.18), lineWidth: 1))
        .shadow(color: .black.opacity(0.22), radius: 12, y: 5)
        .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h }; ResultCard.hovering = h }
        .animation(.spring(response: 0.3), value: hover)
        .padding(20)
    }
}

/// The card in the corner after a capture: preview it, then keep it (yeah) or throw it away (nah).
@MainActor
enum ResultCard {
    static var panel: FloatingPanel?
    static var hovering = false
    private static var token = 0

    static func show(_ shot: Shot) {
        panel?.orderOut(nil)
        let url = Library.shared.url(shot)
        let p = FloatingPanel(size: CGSize(width: 300, height: 320))
        let keep = { ShotPreview.close(); dismiss() }
        let toss = {
            ShotPreview.close()
            Library.shared.trash([shot])
            Sound.play("Pop")
            dismiss()
        }
        let view = ResultCardView(shot: shot, url: url,
                                  preview: { ShotPreview.show(shot, keep: keep, toss: toss) },
                                  keep: keep, toss: toss)
        let host = NSHostingView(rootView: view)
        host.frame.size = host.fittingSize
        p.setContentSize(host.fittingSize)
        p.contentView = host
        let vf = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame
        let size = host.fittingSize
        p.setFrameOrigin(CGPoint(x: vf.maxX - size.width - 10, y: vf.minY + 10))
        p.alphaValue = 0
        p.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.25; p.animator().alphaValue = 1 }
        panel = p
        token += 1
        let mine = token
        func autoClose() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) {
                guard mine == token else { return }
                if hovering || ShotPreview.isOpen { autoClose() } else { dismiss() }
            }
        }
        autoClose()
    }

    static func dismiss() {
        guard let p = panel else { return }
        panel = nil
        hovering = false
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.2; p.animator().alphaValue = 0 }, completionHandler: { p.orderOut(nil) })
    }
}

/// A floating preview on whatever desktop you're on, not inside the sketchbook.
@MainActor
enum ShotPreview {
    private static var panel: PreviewPanel?
    static var isOpen: Bool { panel?.isVisible == true }

    static func show(_ shot: Shot, keep: @escaping () -> Void, toss: @escaping () -> Void) {
        close()
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main ?? NSScreen.screens[0]
        let vf = screen.visibleFrame
        let size = CGSize(width: min(vf.width * 0.62, 1100), height: vf.height * 0.84)
        let p = PreviewPanel(contentRect: CGRect(origin: .zero, size: size),
                             styleMask: [.titled, .closable, .resizable, .fullSizeContentView, .nonactivatingPanel], backing: .buffered, defer: false)
        p.titlebarAppearsTransparent = true
        p.titleVisibility = .hidden
        p.level = .floating
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        p.contentView = NSHostingView(rootView: ShotPreviewView(shot: shot, keep: keep, toss: toss, close: close))
        p.setFrameOrigin(CGPoint(x: vf.midX - size.width / 2, y: vf.midY - size.height / 2))
        p.makeKeyAndOrderFront(nil)
        panel = p
    }

    static func close() {
        panel?.orderOut(nil)
        panel = nil
    }
}

final class PreviewPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { MainActor.assumeIsolated { ShotPreview.close() } } // esc
}

struct ShotPreviewView: View {
    let shot: Shot
    let keep: () -> Void
    let toss: () -> Void
    let close: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                KindGlyph(kind: shot.kind)
                VStack(alignment: .leading, spacing: 0) {
                    Text(shot.title).font(Fonts.hand(15)).foregroundStyle(Ink.pencil).lineLimit(1).truncationMode(.middle)
                    Text(shot.meta).font(Fonts.hand(11)).foregroundStyle(Ink.graphite)
                }
                Spacer(minLength: 12)
                CopyTextButton(shots: [shot])
                Button("mark up") { keep(); close(); AppController.shared.showMarkup(shot) }.buttonStyle(SketchButtonStyle(seed: 2, size: 14))
                Button("pin") { Pins.pin([shot]) }.buttonStyle(SketchButtonStyle(seed: 4, size: 14))
                Button("yeah, keep it") { keep() }.buttonStyle(SketchButtonStyle(fill: Ink.highlighter, seed: 5, size: 14))
                Button("nah, toss it") { toss() }.buttonStyle(SketchButtonStyle(fill: Ink.redPencil.opacity(0.25), seed: 6, size: 14))
            }
            .padding(.horizontal, 16).padding(.top, 30).padding(.bottom, 10)

            Rectangle().fill(Ink.pencil.opacity(0.15)).frame(height: 1)
            PeekContent(url: Library.shared.url(shot))
            Rectangle().fill(Ink.pencil.opacity(0.15)).frame(height: 1)

            Text("scroll to look around · pinch to zoom · esc to close").font(Fonts.hand(12)).foregroundStyle(Ink.graphite)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16).padding(.vertical, 6)
        }
        .background(PaperBackground())
    }
}

// MARK: - while scrolling

final class CaptureHUDModel: ObservableObject {
    @Published var frames = 1
    @Published var height = 0
    @Published var pages = false
    @Published var ribbon: NSImage?
    var frameHeight = 1
    private var smalls: [CGImage] = []

    var screens: String { String(format: "%.1f", Double(height) / Double(max(frameHeight, 1))) }

    /// a narrow copy of every captured piece, stacked, so the ribbon stays cheap
    func add(_ strip: CGImage) {
        let w = 160, h = max(1, strip.height * w / max(strip.width, 1))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return }
        ctx.interpolationQuality = .medium
        ctx.draw(strip, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let small = ctx.makeImage() else { return }
        smalls.append(small)
        if let all = Pixels.stack(smalls) { ribbon = NSImage(cgImage: all, size: .zero) }
    }
}

struct CaptureHUDView: View {
    @ObservedObject var model: CaptureHUDModel
    let stop: () -> Void
    let cancel: () -> Void
    var body: some View {
        HStack(spacing: 12) {
            if let f = Art.mascot(model.frames % 2 == 0 ? "munch" : "chomp") {
                Image(nsImage: f).resizable().aspectRatio(contentMode: .fit).frame(width: 44)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(model.pages ? "flipping pages…" : "scrolling…").font(Fonts.hand(14))
                Text("\(model.screens) screens · any key, click or scroll stops").font(Fonts.hand(11)).foregroundStyle(Ink.graphite)
            }
            .frame(width: 230, alignment: .leading)
            .lineLimit(1)
            Button("done") { stop() }.buttonStyle(SketchButtonStyle(fill: Ink.highlighter, seed: 2, size: 13))
            Button("nah") { cancel() }.buttonStyle(SketchButtonStyle(seed: 7, size: 13))
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(PaperBackground())
        .clipShape(SketchRect(radius: 14, seed: 4))
        .overlay(SketchRect(radius: 14, seed: 5).stroke(Ink.pencil, lineWidth: 1.8))
        .padding(8)
    }
}

/// Everything captured so far, growing next to the area as it scrolls.
struct RibbonView: View {
    @ObservedObject var model: CaptureHUDModel
    let maxHeight: CGFloat

    var body: some View {
        VStack(spacing: 6) {
            Text("captured so far").font(Fonts.hand(12)).foregroundStyle(Ink.pencil)
            ZStack(alignment: .top) {
                if let r = model.ribbon {
                    Image(nsImage: r).resizable().interpolation(.medium).aspectRatio(contentMode: .fit)
                }
            }
            .frame(width: 120)
            .frame(maxHeight: maxHeight, alignment: .top)
            .background(Color.white)
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(Ink.pencil.opacity(0.3), lineWidth: 1))
            .animation(.easeOut(duration: 0.25), value: model.frames)
            Text("\(model.screens) screens").font(Fonts.hand(11)).foregroundStyle(Ink.graphite)
                .contentTransition(.numericText())
        }
        .padding(10)
        .background(PaperBackground())
        .clipShape(SketchRect(radius: 12, seed: 14))
        .overlay(SketchRect(radius: 12, seed: 15).stroke(Ink.pencil, lineWidth: 1.6))
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

/// Pencil box around the area being captured. Click-through.
final class FrameOutline: NSPanel {
    init(around r: CGRect) {
        let f = r.insetBy(dx: -8, dy: -8)
        super.init(contentRect: f, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false; backgroundColor = .clear; hasShadow = false
        level = .statusBar; ignoresMouseEvents = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let v = OutlineView(frame: CGRect(origin: .zero, size: f.size))
        contentView = v
    }
}

final class OutlineView: NSView {
    override func draw(_ dirty: NSRect) {
        let r = bounds.insetBy(dx: 4, dy: 4)
        Doodle.sketchRect(r, color: NSColor(red: 1, green: 0.89, blue: 0.36, alpha: 0.9), width: 4, seed: 8)
        Doodle.sketchRect(r, color: Ink.nsPencil, width: 1.6, seed: 2)
    }
}

/// Click, then press a combo. Esc cancels, delete clears.
struct ShortcutField: View {
    let action: DialAction
    @ObservedObject private var p = Prefs.shared
    @State private var listening = false
    @State private var monitor: Any?
    @State private var shake = 0

    var body: some View {
        Button { listening ? stop() : start() } label: {
            Text(listening ? "press keys…" : (p.keys[action.rawValue]?.label ?? "none"))
                .font(Fonts.hand(14))
                .foregroundStyle(listening || p.keys[action.rawValue] == nil ? Ink.graphite : Ink.pencil)
                .frame(minWidth: 92, minHeight: 30)
                .padding(.horizontal, 8)
                .sketched(radius: 7, fill: listening ? Ink.highlighter.opacity(0.6) : Ink.paper, width: 1.5, seed: 14)
                .contentShape(Rectangle())
                .modifier(Shake(amount: CGFloat(shake)))
                .animation(.spring(response: 0.3, dampingFraction: 0.6), value: listening)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(action.label) shortcut")
        .onDisappear(perform: stop)
    }

    private func start() {
        listening = true
        Shortcuts.paused = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            let plain = e.modifierFlags.intersection(KeyCombo.mask).isEmpty
            if e.keyCode == 53 { stop() }                                       // esc
            else if plain && (e.keyCode == 51 || e.keyCode == 117) { set(nil) } // delete clears
            else if let c = KeyCombo(e) { set(c) }
            else { withAnimation(.linear(duration: 0.3)) { shake += 1 } }      // needs ⌘ ⌥ or ⌃
            return nil
        }
    }

    private func set(_ c: KeyCombo?) {
        var k = p.keys
        if let c { for (a, old) in k where old == c { k[a] = nil } } // one combo, one job
        k[action.rawValue] = c
        p.keys = k
        stop()
    }

    private func stop() {
        if let m = monitor { NSEvent.removeMonitor(m) }
        monitor = nil
        listening = false
        Shortcuts.paused = false
    }
}

/// little side to side wiggle for "nope"
private struct Shake: GeometryEffect {
    var amount: CGFloat
    var animatableData: CGFloat { get { amount } set { amount = newValue } }
    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: 5 * sin(amount * .pi * 4), y: 0))
    }
}
