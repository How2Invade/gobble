import SwiftUI
import AppKit
import UniformTypeIdentifiers
import CoreServices

enum Mood: String { case idle, blink, munch, chomp, happy }

enum DialAction: String, CaseIterable, Identifiable {
    case shot, long, pages, belly, library, settings
    var id: String { rawValue }
    var label: String {
        switch self {
        case .shot: return "snap"
        case .long: return "long shot"
        case .pages: return "page shot"
        case .belly: return "my belly"
        case .library: return "sketchbook"
        case .settings: return "settings"
        }
    }
    /// where it sits around the face, degrees, 0 = right, going clockwise
    var angle: Double {
        switch self {
        case .shot: return -150
        case .long: return -90
        case .pages: return -30
        case .belly: return 30
        case .library: return 90
        case .settings: return 150
        }
    }
}

@MainActor
final class MascotModel: ObservableObject {
    @Published var mood: Mood = .idle
    @Published var shown = false
    @Published var dialOpen = false
    @Published var bubble: String?
    @Published var belly: [URL] = []
    @Published var dropTargeted = false { didSet { refreshMood() } }
    @Published var offer: [URL] = []      // finder selection waiting for a yes
    @Published var hovering = false
    @Published var pressed = false
    @Published var boing = 0              // bumps every click, drives the little bounce
    var busyEating = false
    var greeted = false
    var lastTouch = Date()

    func touch() { lastTouch = Date() }

    func refreshMood() {
        if busyEating { return }
        mood = dropTargeted ? .munch : .idle
    }

    func say(_ s: String, for seconds: Double = 2.4) {
        withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) { bubble = s }
        let current = s
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            if self?.bubble == current { withAnimation(.easeOut(duration: 0.2)) { self?.bubble = nil } }
        }
    }

    nonisolated static func edible(_ u: URL) -> Bool {
        guard let t = UTType(filenameExtension: u.pathExtension.lowercased()) else { return false }
        return t.conforms(to: .image) || t.conforms(to: .pdf)
    }
}

// MARK: - the face

struct MascotFace: View {
    @ObservedObject var model: MascotModel
    var size: CGFloat = 104
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.14)) { ctx in
            let tick = Int(ctx.date.timeIntervalSinceReferenceDate / 0.14)
            // tiny jitter so the drawing looks alive
            let wob = still ? (0.0, 1.0, 0.0) : [(-0.7, 1.0, 0.0), (0.5, 1.006, 0.4), (0.1, 0.996, -0.3)][tick % 3]
            let bob = still ? 0 : sin(ctx.date.timeIntervalSinceReferenceDate * 2.2) * 2.5
            Group {
                if let img = Art.mascot(model.mood.rawValue) {
                    Image(nsImage: img).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                } else {
                    Circle().fill(Ink.paper)
                }
            }
            .frame(width: size, height: size * 1.09)
            .rotationEffect(.degrees(wob.0 + (model.dropTargeted ? sin(Double(tick)) * 4 : 0)))
            .scaleEffect(wob.1 * (model.dropTargeted ? 1.12 : 1) * (model.hovering ? 1.04 : 1))
            .offset(x: wob.2, y: model.dialOpen ? 0 : bob)
            .shadow(color: .black.opacity(0.18), radius: 6, y: 4)
        }
        // squish while pressed, boing when let go
        .scaleEffect(x: model.pressed ? 1.08 : 1, y: model.pressed ? 0.88 : 1, anchor: .bottom)
        .keyframeAnimator(initialValue: 1.0, trigger: model.boing) { v, scale in v.scaleEffect(scale) } keyframes: { _ in
            SpringKeyframe(1.12, duration: 0.12)
            SpringKeyframe(0.96, duration: 0.12)
            SpringKeyframe(1.0, duration: 0.2)
        }
        .animation(.spring(response: 0.18, dampingFraction: 0.5), value: model.pressed)
    }
}

struct DialIcon: View {
    let action: DialAction
    var body: some View {
        Canvas { ctx, size in
            let w = size.width, h = size.height
            var p = Path()
            let ink = GraphicsContext.Shading.color(Ink.pencil)
            let style = StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round)
            switch action {
            case .shot:
                // corner brackets of a selection box
                let r = CGRect(x: w * 0.2, y: h * 0.25, width: w * 0.6, height: h * 0.5)
                let l: CGFloat = 6
                for (c, dx, dy) in [(CGPoint(x: r.minX, y: r.minY), 1.0, 1.0), (CGPoint(x: r.maxX, y: r.minY), -1.0, 1.0),
                                    (CGPoint(x: r.minX, y: r.maxY), 1.0, -1.0), (CGPoint(x: r.maxX, y: r.maxY), -1.0, -1.0)] {
                    p.move(to: CGPoint(x: c.x + l * dx, y: c.y)); p.addLine(to: c); p.addLine(to: CGPoint(x: c.x, y: c.y + l * dy))
                }
                p.addEllipse(in: CGRect(x: w / 2 - 3, y: h / 2 - 3, width: 6, height: 6))
            case .long:
                p.addRoundedRect(in: CGRect(x: w * 0.32, y: h * 0.14, width: w * 0.36, height: h * 0.72), cornerSize: CGSize(width: 3, height: 3))
                for y in [0.3, 0.42, 0.54] { p.move(to: CGPoint(x: w * 0.4, y: h * y)); p.addLine(to: CGPoint(x: w * 0.6, y: h * y)) }
                p.move(to: CGPoint(x: w * 0.5, y: h * 0.62)); p.addLine(to: CGPoint(x: w * 0.5, y: h * 0.78))
                p.move(to: CGPoint(x: w * 0.43, y: h * 0.71)); p.addLine(to: CGPoint(x: w * 0.5, y: h * 0.78)); p.addLine(to: CGPoint(x: w * 0.57, y: h * 0.71))
            case .pages:
                p.addRect(CGRect(x: w * 0.36, y: h * 0.18, width: w * 0.36, height: h * 0.48))
                p.move(to: CGPoint(x: w * 0.28, y: h * 0.3)); p.addLine(to: CGPoint(x: w * 0.28, y: h * 0.78))
                p.addLine(to: CGPoint(x: w * 0.62, y: h * 0.78)); p.addLine(to: CGPoint(x: w * 0.62, y: h * 0.7))
                for y in [0.3, 0.4, 0.5] { p.move(to: CGPoint(x: w * 0.43, y: h * y)); p.addLine(to: CGPoint(x: w * 0.64, y: h * y)) }
            case .belly:
                p.addEllipse(in: CGRect(x: w * 0.22, y: h * 0.3, width: w * 0.56, height: h * 0.5))
                p.move(to: CGPoint(x: w * 0.36, y: h * 0.3)); p.addQuadCurve(to: CGPoint(x: w * 0.64, y: h * 0.3), control: CGPoint(x: w * 0.5, y: h * 0.12))
                p.move(to: CGPoint(x: w * 0.4, y: h * 0.55)); p.addLine(to: CGPoint(x: w * 0.6, y: h * 0.55))
            case .library:
                p.addRoundedRect(in: CGRect(x: w * 0.24, y: h * 0.2, width: w * 0.52, height: h * 0.62), cornerSize: CGSize(width: 3, height: 3))
                p.move(to: CGPoint(x: w * 0.33, y: h * 0.2)); p.addLine(to: CGPoint(x: w * 0.33, y: h * 0.82))
                for y in [0.34, 0.46] { p.move(to: CGPoint(x: w * 0.42, y: h * y)); p.addLine(to: CGPoint(x: w * 0.66, y: h * y)) }
            case .settings:
                // a cog: 8 square teeth round a ring, hole in the middle
                let c = CGPoint(x: w / 2, y: h / 2), r = min(w, h)
                let outer = r * 0.34, inner = r * 0.25, teeth = 8
                for i in 0..<(teeth * 4) {
                    let a = Double(i) / Double(teeth * 4) * 2 * .pi - .pi / 2
                    let rad = (i % 4 == 1 || i % 4 == 2) ? outer : inner
                    let pt = CGPoint(x: c.x + cos(a) * rad, y: c.y + sin(a) * rad)
                    if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
                }
                p.closeSubpath()
                p.addEllipse(in: CGRect(x: c.x - r * 0.1, y: c.y - r * 0.1, width: r * 0.2, height: r * 0.2))
            }
            ctx.stroke(p, with: ink, style: style)
        }
    }
}

struct DialButton: View {
    let action: DialAction
    let number: Int
    let open: Bool
    let badge: Int
    let tap: () -> Void
    @State private var hover = false
    @Environment(\.accessibilityReduceMotion) private var still
    let radius: CGFloat = 120

    var body: some View {
        let a = action.angle * .pi / 180
        Button(action: tap) {
            VStack(spacing: 3) {
                ZStack {
                    SketchCircle(seed: Int(action.angle) + 200).fill(hover ? Ink.highlighter : Ink.paper)
                    SketchCircle(seed: Int(action.angle) + 203).stroke(Ink.pencil, style: .init(lineWidth: 1.9, lineCap: .round))
                    DialIcon(action: action).frame(width: 36, height: 36)
                    if badge > 0 {
                        Text("\(badge)").font(Fonts.hand(12)).foregroundStyle(.white)
                            .frame(width: 22, height: 22)
                            .background(SketchCircle(seed: 2).fill(Ink.redPencil))
                            .offset(x: 21, y: -21)
                    }
                }
                .frame(width: 56, height: 56)
                Text("\(number) · \(action.label)")
                    .font(Fonts.hand(12))
                    .foregroundStyle(Ink.pencil)
                    .fixedSize()
                    .padding(.horizontal, 7).padding(.vertical, 1)
                    .background(Ink.paper.opacity(0.95), in: Capsule())
                    .overlay(Capsule().stroke(Ink.pencil.opacity(hover ? 0.6 : 0.2), lineWidth: 1))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(action.label)
        .accessibilityHint("shortcut \(number)")
        .onHover { hover = $0 }
        .allowsHitTesting(open)
        .scaleEffect(open ? (hover ? 1.1 : 1) : 0.2)
        .opacity(open ? 1 : 0)
        .offset(x: open ? cos(a) * radius : 0, y: open ? sin(a) * radius + 10 : 0)
        .animation(still ? .none : .spring(response: 0.38, dampingFraction: 0.62).delay(open ? Double(number - 1) * 0.03 : 0), value: open)
        .animation(.spring(response: 0.2), value: hover)
    }
}

struct Bubble: View {
    let text: String
    var body: some View {
        Text(text)
            .font(Fonts.hand(13))
            .foregroundStyle(Ink.pencil)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 240)
            .padding(.horizontal, 12).padding(.vertical, 6)
            .sketched(radius: 14, fill: Ink.paper, width: 1.6, seed: text.count)
            .fixedSize()
    }
}

struct MascotView: View {
    @ObservedObject var model: MascotModel
    let act: (DialAction) -> Void
    let acceptOffer: (Bool) -> Void
    var face: FaceHandlers = FaceHandlers()

    var body: some View {
        ZStack {
            ForEach(Array(DialAction.allCases.enumerated()), id: \.element) { i, a in
                DialButton(action: a, number: i + 1, open: model.dialOpen, badge: a == .belly ? model.belly.count : 0) { act(a) }
            }

            MascotFace(model: model)
                .overlay(FaceControl(model: model, handlers: face))

            if let b = model.bubble {
                Bubble(text: b)
                    .offset(y: model.dialOpen ? -164 : -88)
                    .transition(.scale(scale: 0.4, anchor: .bottom).combined(with: .opacity))
                    .allowsHitTesting(false)
            }

            if !model.offer.isEmpty && !model.dialOpen {
                VStack(spacing: 6) {
                    Bubble(text: "eat \(model.offer.count == 1 ? "this file" : "these \(model.offer.count) files")?")
                    HStack(spacing: 8) {
                        Button("yum!") { acceptOffer(true) }.buttonStyle(SketchButtonStyle(fill: Ink.highlighter, seed: 4, size: 14))
                        Button("nah") { acceptOffer(false) }.buttonStyle(SketchButtonStyle(seed: 8, size: 14))
                    }
                }
                .offset(y: 104)
                .transition(.scale(scale: 0.5, anchor: .top).combined(with: .opacity))
            }
        }
        .frame(width: 380, height: 380)
        .scaleEffect(model.shown ? 1 : 0.05)
        .opacity(model.shown ? 1 : 0)
        .animation(.spring(response: 0.42, dampingFraction: 0.58), value: model.shown)
    }
}

/// What happens when you click, drag, right-click or drop files on the face.
struct FaceHandlers {
    var click: (Int) -> Void = { _ in }
    var move: (CGPoint) -> Void = { _ in }
    var moveEnded: () -> Void = {}
    var drop: ([URL]) -> Void = { _ in }
    var menu: () -> NSMenu? = { nil }
}

/// Clicks, drags and file drops on the face. AppKit, because SwiftUI gestures are flaky in a panel.
struct FaceControl: NSViewRepresentable {
    let model: MascotModel
    let handlers: FaceHandlers
    func makeNSView(context: Context) -> FaceView { let v = FaceView(); v.model = model; v.handlers = handlers; return v }
    func updateNSView(_ v: FaceView, context: Context) { v.model = model; v.handlers = handlers }
}

final class FaceView: NSView {
    var model: MascotModel?
    var handlers = FaceHandlers()
    private var last: CGPoint = .zero
    private var start: CGPoint = .zero
    private var dragging = false
    private var tracking: NSTrackingArea?

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL])
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("Gobble")
        setAccessibilityHelp("Click to open the menu. Drop pictures or PDFs to feed him.")
    }
    required init?(coder: NSCoder) { fatalError() }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

    override func updateTrackingAreas() {
        if let t = tracking { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(t)
        tracking = t
    }
    override func mouseEntered(with e: NSEvent) { Task { @MainActor in model?.hovering = true; model?.touch() } }
    override func mouseExited(with e: NSEvent) { Task { @MainActor in model?.hovering = false } }

    override func mouseDown(with e: NSEvent) {
        start = NSEvent.mouseLocation
        last = start
        dragging = false
        Task { @MainActor in model?.pressed = true }
    }
    override func mouseDragged(with e: NSEvent) {
        let m = NSEvent.mouseLocation
        if !dragging && hypot(m.x - start.x, m.y - start.y) > 3 { dragging = true }
        guard dragging else { return }
        handlers.move(CGPoint(x: m.x - last.x, y: m.y - last.y))
        last = m
    }
    override func mouseUp(with e: NSEvent) {
        Task { @MainActor in model?.pressed = false }
        if dragging { handlers.moveEnded() } else { handlers.click(e.clickCount) }
        dragging = false
    }
    override func rightMouseDown(with e: NSEvent) {
        if let m = handlers.menu() { NSMenu.popUpContextMenu(m, with: e, for: self) }
    }
    override func accessibilityPerformPress() -> Bool { handlers.click(1); return true }

    // files dragged onto the face
    private func urls(_ info: NSDraggingInfo) -> [URL] {
        info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    }
    override func draggingEntered(_ info: NSDraggingInfo) -> NSDragOperation {
        let ok = urls(info).contains(where: MascotModel.edible)
        Task { @MainActor in model?.dropTargeted = true; model?.touch() }
        return ok ? .copy : .generic
    }
    override func draggingUpdated(_ info: NSDraggingInfo) -> NSDragOperation { .copy }
    override func draggingExited(_ info: NSDraggingInfo?) { Task { @MainActor in model?.dropTargeted = false } }
    override func performDragOperation(_ info: NSDraggingInfo) -> Bool {
        let list = urls(info)
        Task { @MainActor in model?.dropTargeted = false }
        handlers.drop(list)
        return !list.isEmpty
    }
}

// MARK: - window

final class FloatingPanel: NSPanel {
    init(size: CGSize) {
        super.init(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .floating
        isFloatingPanel = true
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        isReleasedWhenClosed = false
    }
    override var canBecomeKey: Bool { true }
}

@MainActor
final class MascotController {
    let model = MascotModel()
    private var panel: FloatingPanel?
    private var bellyPanel: FloatingPanel?
    private var fly: FlyOverlay?
    private var timers: [Timer] = []
    var onAction: ((DialAction) -> Void)?

    private func makePanel() -> FloatingPanel {
        let p = FloatingPanel(size: CGSize(width: 380, height: 380))
        var face = FaceHandlers()
        face.click = { [weak self] n in self?.clicked(n) }
        face.move = { [weak self] d in self?.move(by: d) }
        face.moveEnded = { [weak self] in self?.positionBelly() }
        face.drop = { [weak self] urls in self?.eat(urls, from: nil) }
        face.menu = { [weak self] in self?.contextMenu() }
        let view = MascotView(model: model,
                              act: { [weak self] a in self?.handle(a) },
                              acceptOffer: { [weak self] yes in self?.answerOffer(yes) },
                              face: face)
        let host = NSHostingView(rootView: view)
        host.frame = CGRect(x: 0, y: 0, width: 380, height: 380)
        p.contentView = host
        p.becomesKeyOnlyIfNeeded = false // so number keys reach the dial
        return p
    }

    func toggle() { model.shown ? hide() : show() }

    func show(at point: CGPoint? = nil) {
        if panel == nil { panel = makePanel() }
        guard let panel else { return }
        let front = NSWorkspace.shared.frontmostApplication
        let mouse = point ?? NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main!
        var o = CGPoint(x: mouse.x - 190, y: mouse.y - 190)
        let vf = screen.visibleFrame
        // keep the whole dial on screen
        o.x = min(max(o.x, vf.minX - 10), vf.maxX - 370)
        o.y = min(max(o.y, vf.minY - 10), vf.maxY - 370)
        panel.setFrameOrigin(o)
        panel.orderFrontRegardless()
        model.dialOpen = false
        model.touch()
        model.greeted = false
        DispatchQueue.main.async { self.model.shown = true }
        Sound.play("Pop")
        startTimers()
        startKeys()
        if front?.bundleIdentifier == "com.apple.finder" { checkFinder() }
        if !model.belly.isEmpty {
            model.say("\(model.belly.count) in my belly")
        } else if !UserDefaults.standard.bool(forKey: "tappedFace") {
            model.say("tap me!", for: 4)
        }
    }

    // MARK: clicking the face

    private var pokes: [Date] = []

    private func clicked(_ count: Int) {
        model.touch()
        model.boing += 1
        UserDefaults.standard.set(true, forKey: "tappedFace")
        if count >= 2 {
            // double click: straight to the sketchbook
            hide()
            onAction?(.library)
            return
        }
        Sound.play("Tink")
        withAnimation { model.dialOpen.toggle() }
        if model.dialOpen { panel?.makeKey() }

        pokes = pokes.filter { Date().timeIntervalSince($0) < 2 } + [Date()]
        if pokes.count >= 3 {
            pokes.removeAll()
            model.say(["hey!", "that tickles", "boop", "ok ok I'm awake", "stop poking me", "I bite, you know"].randomElement()!)
        }
    }

    private func contextMenu() -> NSMenu {
        let m = NSMenu()
        for (i, a) in DialAction.allCases.enumerated() {
            let item = NSMenuItem(title: a.label, action: #selector(MenuTarget.fire(_:)), keyEquivalent: "\(i + 1)")
            item.keyEquivalentModifierMask = []
            item.target = MenuTarget.shared
            item.representedObject = { [weak self] in self?.handle(a) } as () -> Void
            m.addItem(item)
        }
        m.addItem(.separator())
        let finder = NSMenuItem(title: "eat what's picked in Finder", action: #selector(MenuTarget.fire(_:)), keyEquivalent: "")
        finder.target = MenuTarget.shared
        finder.representedObject = { [weak self] in self?.checkFinder(ask: true) } as () -> Void
        m.addItem(finder)
        let hide = NSMenuItem(title: "tuck away", action: #selector(MenuTarget.fire(_:)), keyEquivalent: "")
        hide.target = MenuTarget.shared
        hide.representedObject = { [weak self] in self?.hide() } as () -> Void
        m.addItem(hide)
        return m
    }

    // MARK: keys: 1-6 pick, space/return toggles the dial, esc tucks away

    private var keyMonitor: Any?

    private func startKeys() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self, self.model.shown, e.window === self.panel else { return e }
            if let c = e.charactersIgnoringModifiers, let n = Int(c), n >= 1, n <= DialAction.allCases.count {
                self.handle(DialAction.allCases[n - 1]); return nil
            }
            switch e.keyCode {
            case 49, 36: self.clicked(1); return nil   // space, return
            case 53: self.escape(); return nil         // esc
            default: return e
            }
        }
    }

    private func greetOnHover() {
        guard model.hovering, !model.greeted, model.bubble == nil, !model.busyEating, model.offer.isEmpty else { return }
        model.greeted = true
        model.say("hey \(Persona.firstName)!")
    }

    func hide() {
        model.shown = false
        model.dialOpen = false
        model.offer = []
        stopTimers()
        hideBelly()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            if self?.model.shown == false { self?.panel?.orderOut(nil) }
        }
    }

    func escape() {
        guard model.shown else { return }
        if bellyPanel?.isVisible == true { hideBelly() }
        else if model.dialOpen { withAnimation { model.dialOpen = false } }
        else { hide() }
    }

    private func move(by d: CGPoint) {
        guard let panel else { return }
        panel.setFrameOrigin(CGPoint(x: panel.frame.minX + d.x, y: panel.frame.minY + d.y))
        if bellyPanel?.isVisible == true { positionBelly() }
        model.touch()
    }

    private func handle(_ a: DialAction) {
        model.touch()
        switch a {
        case .belly:
            if bellyPanel?.isVisible == true { hideBelly() } else { showBelly() }
        default:
            hide()
            onAction?(a)
        }
    }

    // MARK: idle life

    private func startTimers() {
        stopTimers()
        let blink = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.greetOnHover()
                guard self.model.mood == .idle, Double.random(in: 0...1) < 0.12 else { return }
                self.model.mood = .blink
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.13) { if self.model.mood == .blink { self.model.mood = .idle } }
            }
        }
        let tuck = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, Prefs.shared.autoTuck, self.model.shown, !self.model.hovering, !self.model.busyEating,
                      self.bellyPanel?.isVisible != true, self.model.offer.isEmpty,
                      Date().timeIntervalSince(self.model.lastTouch) > (self.model.dialOpen ? 14 : 8) else { return }
                self.hide()
            }
        }
        timers = [blink, tuck]
    }
    private func stopTimers() { timers.forEach { $0.invalidate() }; timers = [] }

    // MARK: eating

    private var mouthPoint: CGPoint {
        guard let f = panel?.frame else { return NSEvent.mouseLocation }
        return CGPoint(x: f.midX + 2, y: f.midY - 30)
    }

    func eat(_ urls: [URL], from origin: CGRect?) {
        model.touch()
        let food = urls.filter(MascotModel.edible)
        if food.isEmpty {
            if !urls.isEmpty { model.say("bleh. I only eat pictures and PDFs") }
            model.dropTargeted = false
            return
        }
        model.busyEating = true
        let start = origin ?? CGRect(origin: CGPoint(x: mouthPoint.x - 40, y: mouthPoint.y + 120), size: CGSize(width: 80, height: 40))
        if fly == nil { fly = FlyOverlay() }
        model.mood = .munch
        fly?.launch(food, from: start, to: mouthPoint) { [weak self] in
            guard let self else { return }
            self.chomp(times: min(food.count, 3)) {
                self.model.belly += food.filter { !self.model.belly.contains($0) }
                self.model.mood = .happy
                Sound.play("Purr")
                self.model.say(["nom nom!", "yum. \(self.model.belly.count) in my belly", "tasty!", "more please"].randomElement()!)
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.1) {
                    self.model.busyEating = false
                    self.model.refreshMood()
                }
                if self.bellyPanel?.isVisible == true { self.showBelly() }
            }
        }
    }

    private func chomp(times: Int, done: @escaping () -> Void) {
        guard times > 0 else { done(); return }
        model.mood = .chomp
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            self.model.mood = .munch
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { self.chomp(times: times - 1, done: done) }
        }
    }

    // MARK: finder

    private var offerOrigin: CGRect?

    /// Asks Finder for its selection in a separate process, so it can never freeze Gobble.
    /// Without `ask` it only runs if access was already granted.
    private func checkFinder(ask: Bool = false) {
        guard ask || FinderAccess.allowed else { return }
        let script = """
        tell application "Finder"
            set out to ""
            repeat with i in (get selection)
                set out to out & POSIX path of (i as alias) & linefeed
            end repeat
            try
                set b to bounds of front window
                set out to out & "@@" & (item 1 of b) & "," & (item 2 of b) & "," & (item 3 of b) & "," & (item 4 of b)
            end try
            return out
        end tell
        """
        DispatchQueue.global(qos: .userInitiated).async {
            let p = Process()
            let pipe = Pipe()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            p.arguments = ["-e", script]
            p.standardOutput = pipe
            p.standardError = FileHandle.nullDevice
            guard (try? p.run()) != nil else { return }
            let res = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            p.waitUntilExit()
            let parts = res.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: "@@")
            let urls = parts[0].split(separator: "\n").map { URL(fileURLWithPath: String($0)) }.filter(MascotModel.edible)
            var origin: CGRect?
            if parts.count > 1 {
                let n = parts[1].split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
                if n.count == 4 { origin = Geo.toCocoa(CGRect(x: n[0], y: n[1], width: n[2] - n[0], height: n[3] - n[1])) }
            }
            DispatchQueue.main.async {
                guard self.model.shown else { return }
                if urls.isEmpty { if ask { self.model.say("nothing picked in Finder") }; return }
                self.offerOrigin = origin
                withAnimation(.spring(response: 0.35, dampingFraction: 0.6)) { self.model.offer = urls }
            }
        }
    }

    private func answerOffer(_ yes: Bool) {
        let urls = model.offer
        withAnimation { model.offer = [] }
        if yes { eat(urls, from: offerOrigin) } else { model.say("ok, maybe later") }
    }

    // MARK: belly panel

    private func showBelly() {
        if bellyPanel == nil {
            let p = FloatingPanel(size: CGSize(width: 300, height: 480))
            p.hasShadow = true
            let host = NSHostingView(rootView: BellyView(model: model, close: { [weak self] in self?.hideBelly() }))
            p.contentView = host
            bellyPanel = p
        }
        positionBelly()
        bellyPanel?.orderFrontRegardless()
        bellyPanel?.makeKey()
    }

    private func positionBelly() {
        guard let b = bellyPanel, let f = panel?.frame else { return }
        let screen = NSScreen.screens.first { $0.frame.intersects(f) } ?? NSScreen.main!
        var x = f.maxX - 50
        if x + b.frame.width > screen.visibleFrame.maxX { x = f.minX + 50 - b.frame.width }
        let y = min(max(f.midY - b.frame.height / 2, screen.visibleFrame.minY), screen.visibleFrame.maxY - b.frame.height)
        b.setFrameOrigin(CGPoint(x: x, y: y))
    }

    private func hideBelly() { bellyPanel?.orderOut(nil) }
}

/// Runs the closure stored in a menu item.
final class MenuTarget: NSObject {
    static let shared = MenuTarget()
    @objc func fire(_ sender: NSMenuItem) { (sender.representedObject as? () -> Void)?() }
}

/// Whether Finder access was already granted. Never shows a prompt.
enum FinderAccess {
    static var allowed: Bool {
        var addr = AEAddressDesc()
        let id = "com.apple.finder"
        let made = id.withCString { AECreateDesc(DescType(typeApplicationBundleID), $0, strlen($0), &addr) }
        guard made == noErr else { return false }
        defer { AEDisposeDesc(&addr) }
        return AEDeterminePermissionToAutomateTarget(&addr, AEEventClass(typeWildCard), AEEventID(typeWildCard), false) == noErr
    }
}

enum Persona {
    /// the name picked in the welcome tour, else the Mac owner's first name
    static var firstName: String {
        let typed = Prefs.shared.name.trimmingCharacters(in: .whitespaces)
        return typed.isEmpty ? (NSFullUserName().split(separator: " ").first.map(String.init) ?? "there") : typed
    }
}

// MARK: - files flying into the mouth

@MainActor
final class FlyOverlay {
    private var panel: NSPanel?
    private let state = FlyState()

    func launch(_ urls: [URL], from: CGRect, to: CGPoint, done: @escaping () -> Void) {
        let union = NSScreen.screens.reduce(CGRect.null) { $0.union($1.frame) }
        if panel == nil {
            let p = NSPanel(contentRect: union, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = false
            p.level = .statusBar; p.ignoresMouseEvents = true
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            p.contentView = NSHostingView(rootView: FlyView(state: state))
            panel = p
        }
        panel?.setFrame(union, display: false)
        panel?.orderFrontRegardless()
        // convert to the overlay's flipped SwiftUI space
        func local(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x - union.minX, y: union.maxY - p.y) }
        let shown = Array(urls.prefix(12))
        func finish(after t: Double) {
            DispatchQueue.main.asyncAfter(deadline: .now() + t) {
                self.state.items = []
                self.panel?.orderOut(nil)
                done()
            }
        }
        // reduce motion: skip the flying, just eat
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { finish(after: 0.05); return }
        // big files take a moment, so make thumbnails off the main thread
        DispatchQueue.global(qos: .userInitiated).async {
            let icons = shown.map { Thumbs.icon($0, size: 160) }
            DispatchQueue.main.async {
                self.state.items = icons.enumerated().map { i, icon in
                    let sx = from.minX + CGFloat.random(in: 0.2...0.8) * from.width
                    let sy = from.minY + CGFloat.random(in: 0.2...0.8) * from.height
                    return FlyItem(id: i, icon: icon, start: local(CGPoint(x: sx, y: sy)), end: local(to), delay: Double(i) * 0.07)
                }
                finish(after: 0.62 + Double(shown.count) * 0.07)
            }
        }
    }
}

struct FlyItem: Identifiable {
    let id: Int
    let icon: NSImage
    let start: CGPoint
    let end: CGPoint
    let delay: Double
}

final class FlyState: ObservableObject { @Published var items: [FlyItem] = [] }

struct FlyView: View {
    @ObservedObject var state: FlyState
    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(state.items) { FlyingThing(item: $0) }
        }
        .ignoresSafeArea()
    }
}

struct FlyingThing: View {
    let item: FlyItem
    @State private var go = false
    var body: some View {
        // a little arc: up first, then a swoop down into the mouth
        let p = go ? item.end : item.start
        Image(nsImage: item.icon)
            .resizable().aspectRatio(contentMode: .fit)
            .frame(width: 64, height: 64)
            .padding(4)
            .background(Color.white)
            .overlay(Rectangle().stroke(Ink.pencil, lineWidth: 1.5))
            .rotationEffect(.degrees(go ? 220 : Double.random(in: -12...12)))
            .scaleEffect(go ? 0.12 : 1)
            .opacity(go ? 0.2 : 1)
            .position(p)
            .onAppear {
                withAnimation(.timingCurve(0.55, -0.35, 0.75, 0.9, duration: 0.55).delay(item.delay)) { go = true }
            }
    }
}

enum Thumbs {
    private static let cache = NSCache<NSString, NSImage>()

    static func icon(_ u: URL, size: Int = 220) -> NSImage {
        let mod = (try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate?.timeIntervalSince1970) ?? 0
        let key = "\(u.path)|\(size)|\(mod)" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        let img = make(u, size: size)
        cache.setObject(img, forKey: key)
        return img
    }

    private static func make(_ u: URL, size: Int) -> NSImage {
        if let src = CGImageSourceCreateWithURL(u as CFURL, nil),
           let t = CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                               kCGImageSourceThumbnailMaxPixelSize: size,
                                                               kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary) {
            return NSImage(cgImage: t, size: .zero)
        }
        if u.pathExtension.lowercased() == "pdf", let doc = CGPDFDocument(u as CFURL), let p = doc.page(at: 1), let img = Exporter.render(p, scale: 0.5) {
            return NSImage(cgImage: img, size: .zero)
        }
        return NSWorkspace.shared.icon(forFile: u.path)
    }
}
