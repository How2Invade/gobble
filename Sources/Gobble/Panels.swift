import SwiftUI
import Combine
import AppKit
import UniformTypeIdentifiers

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
            .contentShape(Rectangle())
            .onTapGesture { withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) { b.wrappedValue.toggle() } }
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
    let close: () -> Void
    let save: (ExportFormat) -> Void
    let feed: () -> Void
    let open: () -> Void
    @State private var hover = false

    var body: some View {
        VStack(spacing: 8) {
            Image(nsImage: Thumbs.cover(url))
                .resizable().aspectRatio(contentMode: .fit)
                .frame(maxWidth: 220, maxHeight: 160)
                .background(Color.white)
                .overlay(Rectangle().stroke(Ink.pencil.opacity(0.3), lineWidth: 1))
                .onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider() }
                .onTapGesture { open() }
            Text(shot.pages > 1 ? "\(shot.kind.label) · \(shot.pages) pages" : shot.kind.label).font(Fonts.hand(12)).foregroundStyle(Ink.graphite)
            HStack(spacing: 6) {
                ForEach(ExportFormat.allCases) { f in
                    Button(f.label) { save(f) }.buttonStyle(SketchButtonStyle(fill: f == .pdf ? Ink.highlighter : Ink.wash.opacity(0.5), seed: f.label.count + 2, size: 12))
                }
            }
            HStack(spacing: 6) {
                Button("feed me") { feed() }.buttonStyle(SketchButtonStyle(seed: 31, size: 12))
                Button("close") { close() }.buttonStyle(SketchButtonStyle(seed: 32, size: 12))
            }
        }
        .padding(14)
        .background(Color.white)
        .overlay(alignment: .top) { Tape(angle: 3).offset(y: -8) }
        .shadow(color: .black.opacity(0.25), radius: 10, y: 5)
        .rotationEffect(.degrees(hover ? 0 : -2))
        .onHover { hover = $0; ResultCard.hovering = $0 }
        .animation(.spring(response: 0.3), value: hover)
        .padding(20)
    }
}

@MainActor
enum ResultCard {
    static var panel: FloatingPanel?
    static var hovering = false
    private static var token = 0

    static func show(_ shot: Shot) {
        panel?.orderOut(nil)
        let url = Library.shared.url(shot)
        let p = FloatingPanel(size: CGSize(width: 300, height: 320))
        let view = ResultCardView(
            shot: shot, url: url,
            close: { dismiss() },
            save: { f in saveAs(shot, f) },
            feed: { dismiss(); AppController.shared.mascot.show(); AppController.shared.mascot.eat([url], from: p.frame) },
            open: { dismiss(); AppController.shared.showLibrary() })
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
            DispatchQueue.main.asyncAfter(deadline: .now() + 7) {
                guard mine == token else { return }
                if hovering { autoClose() } else { dismiss() }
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

    static func saveAs(_ s: Shot, _ f: ExportFormat) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [f == .pdf ? .pdf : f == .png ? .png : UTType(filenameExtension: "docx") ?? .data]
        panel.nameFieldStringValue = s.title + "." + f.ext
        panel.directoryURL = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
        NSApp.activate(ignoringOtherApps: true)
        hovering = true
        defer { hovering = false }
        guard panel.runModal() == .OK, let dest = panel.url else { return }
        do {
            try Library.shared.export([s], as: f, to: dest)
            Sound.play("Glass")
            NSWorkspace.shared.activateFileViewerSelecting([dest])
            dismiss()
        } catch { NSLog("export: \(error)") }
    }
}

// MARK: - while scrolling

final class CaptureHUDModel: ObservableObject {
    @Published var frames = 1
    @Published var height = 0
    @Published var pages = false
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
                Text("\(model.frames) bites · \(model.height) px · esc to finish").font(Fonts.hand(11)).foregroundStyle(Ink.graphite)
            }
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

/// draws a pencil box around the area being captured. click-through, and left out of the capture.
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
