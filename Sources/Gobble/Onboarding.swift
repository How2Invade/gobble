import SwiftUI
import AppKit

/// First run: say hi, get the permissions, practice calling him, show the dial, done.
enum OnboardStep: Int, CaseIterable {
    case hello, permissions, call, dial, done
}

extension Notification.Name {
    static let gobbleTourTap = Notification.Name("gobbleTourTap") // double tap while onboarding is open
    static let gobbleTourKey = Notification.Name("gobbleTourKey") // a shortcut while onboarding is open
}

struct OnboardingView: View {
    let done: () -> Void
    @State var step: OnboardStep
    @StateObject private var face = MascotModel()
    @State private var forward = true
    @State private var burst = 0
    @Environment(\.accessibilityReduceMotion) private var still

    init(start: OnboardStep = .hello, done: @escaping () -> Void) {
        self.done = done
        _step = State(initialValue: start)
    }

    var body: some View {
        ZStack {
            PaperBackground().ignoresSafeArea()
            VStack(spacing: 0) {
                topBar
                ZStack {
                    page.id(step)
                        .transition(.asymmetric(insertion: .move(edge: forward ? .trailing : .leading).combined(with: .opacity),
                                                removal: .move(edge: forward ? .leading : .trailing).combined(with: .opacity)))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
            }
            Sprinkles(trigger: burst).allowsHitTesting(false)
        }
        .frame(width: 540, height: 690)
        .onAppear { face.shown = true }
        .onReceive(Timer.publish(every: 3.2, on: .main, in: .common).autoconnect()) { _ in blink() }
    }

    // MARK: pieces

    private var topBar: some View {
        HStack {
            Button("← back") { go(-1) }
                .buttonStyle(.plain).font(Fonts.hand(13)).foregroundStyle(Ink.graphite)
                .opacity(step == .hello || step == .done ? 0 : 1)
            Spacer()
            HStack(spacing: 7) {
                ForEach(OnboardStep.allCases, id: \.self) { s in
                    Capsule()
                        .fill(s.rawValue <= step.rawValue ? Ink.pencil : Ink.wash)
                        .frame(width: s == step ? 22 : 8, height: 8)
                }
            }
            .animation(.spring(response: 0.35, dampingFraction: 0.7), value: step)
            .accessibilityLabel("step \(step.rawValue + 1) of \(OnboardStep.allCases.count)")
            Spacer()
            Button("skip tour") { finish() }
                .buttonStyle(.plain).font(Fonts.hand(13)).foregroundStyle(Ink.graphite)
                .opacity(step == .done ? 0 : 1)
        }
        .padding(.horizontal, 22).padding(.top, 34).padding(.bottom, 4)
    }

    @ViewBuilder private var page: some View {
        switch step {
        case .hello: HelloPage(face: face, next: { go(1) })
        case .permissions: PermissionsPage(face: face, cheer: cheer, next: { go(1) })
        case .call: CallPage(face: face, cheer: cheer, next: { go(1) })
        case .dial: DialPage(face: face, next: { go(1) })
        case .done: DonePage(face: face, cheer: cheer, finish: finish)
        }
    }

    // MARK: moving around

    private func go(_ d: Int) {
        guard let s = OnboardStep(rawValue: step.rawValue + d) else { return }
        forward = d > 0
        face.dialOpen = false
        face.mood = .idle
        withAnimation(still ? .none : .spring(response: 0.45, dampingFraction: 0.85)) { step = s }
        face.boing += 1
        UserDefaults.standard.set(s.rawValue, forKey: "onboardStep") // so a restart for permissions comes back here
    }

    private func cheer() {
        burst += 1
        face.boing += 1
        face.mood = .happy
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { if face.mood == .happy { face.mood = .idle } }
    }

    private func finish() {
        UserDefaults.standard.removeObject(forKey: "onboardStep")
        done()
    }

    private func blink() {
        guard face.mood == .idle else { return }
        face.mood = .blink
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) { if face.mood == .blink { face.mood = .idle } }
    }
}

// MARK: - 1. hello

private struct HelloPage: View {
    @ObservedObject var face: MascotModel
    let next: () -> Void
    @ObservedObject private var p = Prefs.shared
    @State private var shown = false
    @State private var wave = 0
    @State private var name = ""
    @FocusState private var typing: Bool

    private var clean: String { name.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        VStack(spacing: 16) {
            Spacer()
            MascotFace(model: face, size: 140)
                .keyframeAnimator(initialValue: 0.0, trigger: wave) { v, a in v.rotationEffect(.degrees(a), anchor: .bottom) } keyframes: { _ in
                    SpringKeyframe(-9, duration: 0.18); SpringKeyframe(8, duration: 0.18); SpringKeyframe(-5, duration: 0.16); SpringKeyframe(0, duration: 0.2)
                }
                .scaleEffect(shown ? 1 : 0.3)
                .opacity(shown ? 1 : 0)
                .onTapGesture { wave += 1; face.boing += 1 }
            TypeText(text: "hi, I'm Gobble", font: Fonts.script(30))
                .frame(height: 50)
            Text(clean.isEmpty ? "what should I call you?" : "hey \(clean)!")
                .font(Fonts.hand(17)).foregroundStyle(clean.isEmpty ? Ink.graphite : Ink.pencil)
                .contentTransition(.opacity)
                .animation(.easeOut(duration: 0.2), value: clean.isEmpty)
                .opacity(shown ? 1 : 0)
                .animation(.easeOut(duration: 0.4).delay(0.9), value: shown)
            TextField("", text: $name, prompt: Text("your name").foregroundStyle(Ink.graphite.opacity(0.6)))
                .textFieldStyle(.plain)
                .font(Fonts.hand(20)).multilineTextAlignment(.center).foregroundStyle(Ink.pencil)
                .focused($typing)
                .padding(.vertical, 10).frame(width: 260)
                .sketched(radius: 12, fill: .white.opacity(typing ? 0.8 : 0.5), width: typing ? 1.8 : 1.3, seed: 52)
                .onSubmit(go)
                .onChange(of: name) { _, n in if n.count > 24 { name = String(n.prefix(24)) } }
                .opacity(shown ? 1 : 0).offset(y: shown ? 0 : 10)
                .animation(.easeOut(duration: 0.4).delay(1.05), value: shown)
                .accessibilityLabel("your name")
            Text("heads up: next I'll ask for 3 Mac permissions.\nsay yes to all of them, I can't work without them.")
                .font(Fonts.hand(12)).foregroundStyle(Ink.graphite).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .opacity(shown ? 1 : 0)
                .animation(.easeOut(duration: 0.4).delay(1.3), value: shown)
            Spacer()
            Button("let's go →", action: go)
                .buttonStyle(SketchButtonStyle(fill: clean.isEmpty ? Ink.wash.opacity(0.55) : Ink.highlighter, seed: 3, size: 17))
                .keyboardShortcut(.defaultAction)
                .disabled(clean.isEmpty)
                .opacity(shown ? (clean.isEmpty ? 0.5 : 1) : 0)
                .animation(.easeOut(duration: 0.3), value: clean.isEmpty)
            Spacer().frame(height: 30)
        }
        .padding(.horizontal, 40)
        .onAppear {
            name = p.name
            withAnimation(.spring(response: 0.5, dampingFraction: 0.55)) { shown = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { wave += 1 }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { typing = true }
        }
        // he reacts a little while you type
        .onChange(of: clean.isEmpty) { _, empty in if !empty { face.boing += 1 } }
    }

    private func go() {
        guard !clean.isEmpty else { return }
        p.name = clean
        next()
    }
}

/// writes itself out a letter at a time
struct TypeText: View {
    let text: String
    let font: Font
    @State private var count = 0
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        Text(String(text.prefix(count)) + (count < text.count ? "|" : ""))
            .font(font).foregroundStyle(Ink.pencil)
            .accessibilityLabel(text)
            .task {
                if still { count = text.count; return }
                for i in 0...text.count {
                    count = i
                    try? await Task.sleep(nanoseconds: 55_000_000)
                }
            }
    }
}

// MARK: - 2. permissions

private struct PermissionsPage: View {
    @ObservedObject var face: MascotModel
    let cheer: () -> Void
    let next: () -> Void
    @State private var screen = Permissions.screen
    @State private var ax = Permissions.accessibility
    @State private var keys = Permissions.keys
    @State private var askedScreen = false
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var allGood: Bool { screen && ax && keys }

    var body: some View {
        VStack(spacing: 14) {
            MascotFace(model: face, size: 78).padding(.top, 8)
            Text(allGood ? "all good, thank you!" : "I need three things").font(Fonts.script(22))
                .contentTransition(.opacity)
                .animation(.easeOut, value: allGood)
            Text("each one opens System Settings. switch Gobble on there, then come back.")
                .font(Fonts.hand(12)).foregroundStyle(Ink.graphite).multilineTextAlignment(.center)

            VStack(spacing: 10) {
                PermissionCard(n: 1, title: "see your screen", why: "so I can take the shot. nothing ever leaves your Mac.",
                               ok: screen, delay: 0.05) { askedScreen = true; Permissions.askScreen() }
                PermissionCard(n: 2, title: "scroll for you", why: "accessibility lets me scroll long pages and find the scrolling part.",
                               ok: ax, delay: 0.15, ask: Permissions.askAccessibility)
                PermissionCard(n: 3, title: "hear your shortcuts", why: "input monitoring lets ⌥⇧1 and friends work from any app.",
                               ok: keys, delay: 0.25, ask: Permissions.askKeys)
            }
            .padding(.horizontal, 34)

            if askedScreen && !screen {
                HStack(spacing: 8) {
                    Text("switched on screen access? macOS wants me to restart").font(Fonts.hand(12)).foregroundStyle(Ink.graphite)
                    Button("restart me") { AppController.relaunch() }.buttonStyle(SketchButtonStyle(seed: 6, size: 12))
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            Spacer()
            Button(allGood ? "next →" : "skip for now", action: next)
                .buttonStyle(SketchButtonStyle(fill: allGood ? Ink.highlighter : Ink.wash.opacity(0.55), seed: 4, size: 16))
                .keyboardShortcut(.defaultAction)
            Spacer().frame(height: 30)
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.75), value: askedScreen)
        .onReceive(timer) { _ in check() }
    }

    private func check() {
        let s = Permissions.screen, a = Permissions.accessibility, k = Permissions.keys
        if a && !ax { AppController.shared.hotkey.start() } // global monitors need restarting once trusted
        if k && !keys { Shortcuts.sync() }
        let gained = (s && !screen) || (a && !ax) || (k && !keys)
        withAnimation(.spring(response: 0.4, dampingFraction: 0.6)) { screen = s; ax = a; keys = k }
        if gained { cheer() }
    }
}

private struct PermissionCard: View {
    let n: Int
    let title: String
    let why: String
    let ok: Bool
    let delay: Double
    let ask: () -> Void
    @State private var shown = false

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                SketchCircle(seed: n + 30).fill(ok ? Ink.highlighter : Ink.paper)
                SketchCircle(seed: n + 33).stroke(Ink.pencil, lineWidth: 1.4)
                if ok {
                    KnobMark(on: true).stroke(Ink.pencil, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                        .frame(width: 13, height: 13).modifier(Scribble())
                } else {
                    Text("\(n)").font(Fonts.hand(15)).foregroundStyle(Ink.pencil)
                }
            }
            .frame(width: 34, height: 34)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(Fonts.hand(15)).foregroundStyle(Ink.pencil)
                Text(why).font(Fonts.hand(11)).foregroundStyle(Ink.graphite).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if ok {
                Text("done").font(Fonts.hand(13)).foregroundStyle(Ink.greenPencil).transition(.scale.combined(with: .opacity))
            } else {
                Button("allow", action: ask).buttonStyle(SketchButtonStyle(fill: Ink.highlighter, seed: n + 7, size: 13))
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .sketched(radius: 12, fill: ok ? Ink.highlighter.opacity(0.18) : .white.opacity(0.5), seed: n + 40)
        .offset(x: shown ? 0 : 40)
        .opacity(shown ? 1 : 0)
        .onAppear { withAnimation(.spring(response: 0.45, dampingFraction: 0.75).delay(delay)) { shown = true } }
        .accessibilityElement(children: .combine)
        .accessibilityValue(ok ? "allowed" : "not allowed yet")
    }
}

// MARK: - 3. calling him

private struct CallPage: View {
    @ObservedObject var face: MascotModel
    let cheer: () -> Void
    let next: () -> Void
    @ObservedObject private var p = Prefs.shared
    @State private var got = false
    @State private var press = 0

    var body: some View {
        VStack(spacing: 16) {
            Text("calling me").font(Fonts.script(24)).padding(.top, 10)
            Text("wherever you are, double tap \(p.trigger.label) quickly, like a double click.\ngive it a go right now.")
                .font(Fonts.hand(14)).foregroundStyle(Ink.graphite).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            ZStack {
                // peeks over the key, pops right up once you get it
                MascotFace(model: face, size: 96)
                    .offset(y: got ? -100 : -64)
                    .scaleEffect(got ? 1 : 0.72)
                KeyCap(label: p.trigger.label, wide: true, lit: got)
                    .keyframeAnimator(initialValue: 1.0, trigger: press) { v, y in v.scaleEffect(x: 1, y: y, anchor: .bottom) } keyframes: { _ in
                        // a little demo: tap, tap
                        CubicKeyframe(0.82, duration: 0.08); CubicKeyframe(1, duration: 0.1)
                        CubicKeyframe(0.82, duration: 0.08); CubicKeyframe(1, duration: 0.12)
                    }
            }
            .frame(height: 230, alignment: .bottom)
            .animation(.spring(response: 0.45, dampingFraction: 0.55), value: got)

            Text(got ? "there I am!" : "waiting for your double tap…")
                .font(Fonts.hand(15)).foregroundStyle(got ? Ink.pencil : Ink.graphite)
                .padding(.horizontal, 8)
                .background(got ? Ink.highlighter.opacity(0.6) : .clear)
                .contentTransition(.opacity)
                .animation(.easeOut, value: got)

            VStack(spacing: 6) {
                Text("rather use another key?").font(Fonts.hand(12)).foregroundStyle(Ink.graphite)
                ChipPicker(options: TriggerKey.allCases.map { ($0, $0.label) }, selection: $p.trigger)
            }
            Spacer()
            Button(got ? "next →" : "skip", action: next)
                .buttonStyle(SketchButtonStyle(fill: got ? Ink.highlighter : Ink.wash.opacity(0.55), seed: 5, size: 16))
                .keyboardShortcut(.defaultAction)
            Spacer().frame(height: 30)
        }
        .padding(.horizontal, 30)
        .onReceive(NotificationCenter.default.publisher(for: .gobbleTourTap)) { _ in
            if !got { got = true; cheer() } else { face.boing += 1 }
        }
        .onReceive(Timer.publish(every: 2.4, on: .main, in: .common).autoconnect()) { _ in if !got { press += 1 } }
        .onChange(of: p.trigger) { got = false }
    }
}

/// a hand drawn keyboard key
struct KeyCap: View {
    let label: String
    var wide = false
    var lit = false
    var body: some View {
        Text(label)
            .font(Fonts.hand(wide ? 22 : 16)).foregroundStyle(Ink.pencil)
            .frame(minWidth: wide ? 150 : 44, minHeight: wide ? 70 : 40)
            .padding(.horizontal, 6)
            .background(alignment: .bottom) {
                // the side of the key, so it looks pressable
                SketchRect(radius: 10, seed: label.count + 2).fill(Ink.wash).offset(y: 5)
            }
            .sketched(radius: 10, fill: lit ? Ink.highlighter : Ink.paper, width: 1.7, seed: label.count + 5)
            .animation(.spring(response: 0.3, dampingFraction: 0.6), value: lit)
    }
}

// MARK: - 4. the dial

private struct DialPage: View {
    @ObservedObject var face: MascotModel
    let next: () -> Void
    @State private var picked: DialAction?
    @State private var seen: Set<DialAction> = []
    @State private var nudge = 0

    var body: some View {
        VStack(spacing: 8) {
            Text("my dial").font(Fonts.script(24)).padding(.top, 10)
            Text(face.dialOpen ? "click a button to see what it does" : "click my face")
                .font(Fonts.hand(14)).foregroundStyle(Ink.graphite)
                .contentTransition(.opacity)
                .animation(.easeOut, value: face.dialOpen)

            ZStack {
                ForEach(Array(DialAction.allCases.enumerated()), id: \.element) { i, a in
                    DialButton(action: a, number: i + 1, open: face.dialOpen, badge: 0) {
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.7)) { picked = a; seen.insert(a) }
                        face.boing += 1
                    }
                }
                MascotFace(model: face)
                    .keyframeAnimator(initialValue: 0.0, trigger: nudge) { v, y in v.offset(y: y) } keyframes: { _ in
                        SpringKeyframe(-10, duration: 0.15); SpringKeyframe(0, duration: 0.3)
                    }
                    .onTapGesture {
                        withAnimation { face.dialOpen.toggle() }
                        face.boing += 1
                    }
                    .accessibilityAddTraits(.isButton)
                    .accessibilityLabel(face.dialOpen ? "close the dial" : "open the dial")
            }
            .frame(width: 380, height: 300)

            ZStack {
                if let a = picked {
                    VStack(spacing: 2) {
                        Text(a.label).font(Fonts.hand(16)).foregroundStyle(Ink.pencil)
                        Text(Self.about[a] ?? "").font(Fonts.hand(13)).foregroundStyle(Ink.graphite).multilineTextAlignment(.center)
                    }
                    .padding(.horizontal, 16).padding(.vertical, 8)
                    .sketched(radius: 12, fill: .white.opacity(0.55), seed: 21)
                    .id(a)
                    .transition(.scale(scale: 0.9).combined(with: .opacity))
                }
            }
            .frame(height: 64)
            .padding(.horizontal, 40)

            Text("tip: when I'm open, press 1 to 6 instead of clicking. double click my face for the sketchbook.")
                .font(Fonts.hand(11)).foregroundStyle(Ink.graphite).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 50)
            Spacer()
            Button(seen.count >= 2 ? "next →" : "next", action: next)
                .buttonStyle(SketchButtonStyle(fill: seen.count >= 2 ? Ink.highlighter : Ink.wash.opacity(0.55), seed: 6, size: 16))
                .keyboardShortcut(.defaultAction)
            Spacer().frame(height: 26)
        }
        .onReceive(Timer.publish(every: 2.5, on: .main, in: .common).autoconnect()) { _ in if !face.dialOpen { nudge += 1 } }
    }

    static let about: [DialAction: String] = [
        .shot: "drag over anything, or click a window to grab just that.",
        .long: "pick the part that scrolls. I scroll and stitch it into one tall picture.",
        .pages: "same as long shot, but cut into neat PDF pages.",
        .belly: "drop files on my face and I mix them into one PDF, PNG or Word doc.",
        .library: "everything you've taken. search even finds words inside shots.",
        .settings: "keys, page sizes, shortcuts, where shots get saved.",
    ]
}

// MARK: - 5. done

private struct DonePage: View {
    @ObservedObject var face: MascotModel
    let cheer: () -> Void
    let finish: () -> Void
    @ObservedObject private var p = Prefs.shared
    @State private var lit: DialAction?
    @State private var ready = false
    @State private var monitor: Any?

    var body: some View {
        VStack(spacing: 16) {
            Spacer()
            MascotFace(model: face, size: 140)
            Text(ready ? "all set, \(Persona.firstName)!" : "nom nom…").font(Fonts.script(30))
                .contentTransition(.opacity)
                .animation(.easeOut, value: ready)
            Text("double tap \(p.trigger.label) anywhere and I'll pop up.")
                .font(Fonts.hand(15)).foregroundStyle(Ink.graphite)

            if p.shortcuts {
                VStack(spacing: 8) {
                    Text("or skip me and go straight to it. try one:").font(Fonts.hand(12)).foregroundStyle(Ink.graphite)
                    HStack(spacing: 14) {
                        ForEach(Shortcuts.actions) { a in
                            VStack(spacing: 4) {
                                KeyCap(label: p.keys[a.rawValue]?.label ?? "none", lit: lit == a)
                                Text(a.label).font(Fonts.hand(12)).foregroundStyle(Ink.pencil)
                            }
                        }
                    }
                }
                .opacity(ready ? 1 : 0)
                .offset(y: ready ? 0 : 12)
            }
            Spacer()
            Button("start gobbling", action: finish)
                .buttonStyle(SketchButtonStyle(fill: Ink.highlighter, seed: 7, size: 17))
                .keyboardShortcut(.defaultAction)
                .opacity(ready ? 1 : 0)
            Spacer().frame(height: 30)
        }
        .animation(.spring(response: 0.45, dampingFraction: 0.7), value: ready)
        .task { await eat() }
        .onAppear {
            // shortcuts pressed in this window, for when the keyboard permission isn't on yet
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
                let code = Int64(e.keyCode), flags = CGEventFlags(rawValue: UInt64(e.modifierFlags.rawValue))
                guard let a = Shortcuts.actions.first(where: { p.keys[$0.rawValue]?.matches(code: code, flags: flags) == true }) else { return e }
                NotificationCenter.default.post(name: .gobbleTourKey, object: a.rawValue)
                return nil
            }
        }
        .onDisappear { if let m = monitor { NSEvent.removeMonitor(m) } }
        .onReceive(NotificationCenter.default.publisher(for: .gobbleTourKey)) { n in
            guard let raw = n.object as? String, let a = DialAction(rawValue: raw) else { return }
            lit = a
            cheer()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { if lit == a { lit = nil } }
        }
    }

    /// a few happy chomps on the way in
    private func eat() async {
        for i in 0..<6 {
            face.mood = i % 2 == 0 ? .chomp : .munch
            try? await Task.sleep(nanoseconds: 140_000_000)
        }
        face.mood = .idle
        ready = true
        cheer()
    }
}

// MARK: - confetti, but doodles

/// a little burst of pencil stars and squiggles, every time `trigger` changes
struct Sprinkles: View {
    let trigger: Int
    @State private var start: Date?
    @Environment(\.accessibilityReduceMotion) private var still
    private let life = 1.3
    private static let colors: [Color] = [Ink.redPencil, Ink.bluePencil, Ink.greenPencil, Ink.highlighter, Ink.pencil]

    var body: some View {
        TimelineView(.animation(paused: start == nil)) { tl in
            Canvas { ctx, size in
                guard let start else { return }
                let t = tl.date.timeIntervalSince(start)
                guard t < life else { return }
                var rng = Wobble(trigger * 31 + 5)
                let origin = CGPoint(x: size.width / 2, y: size.height * 0.36)
                for i in 0..<22 {
                    let ang = Double(rng.next()) * .pi - .pi / 2
                    let speed = 220 + Double(abs(rng.next())) * 260
                    let x = origin.x + cos(ang) * speed * t
                    let y = origin.y + sin(ang) * speed * t + 380 * t * t // a bit of gravity
                    let spin = Double(rng.next()) * 6 * t
                    var c = ctx
                    c.opacity = max(0, 1 - t / life)
                    c.translateBy(x: x, y: y)
                    c.rotate(by: .radians(spin))
                    let col = Self.colors[i % Self.colors.count]
                    var p = Path()
                    switch i % 3 {
                    case 0: // star
                        for k in 0..<4 { let a = Double(k) * .pi / 4; p.move(to: CGPoint(x: -5 * cos(a), y: -5 * sin(a))); p.addLine(to: CGPoint(x: 5 * cos(a), y: 5 * sin(a))) }
                    case 1: // squiggle
                        p.move(to: CGPoint(x: -7, y: 0)); p.addCurve(to: CGPoint(x: 7, y: 0), control1: CGPoint(x: -2, y: -7), control2: CGPoint(x: 2, y: 7))
                    default: // dot
                        p.addEllipse(in: CGRect(x: -3, y: -3, width: 6, height: 6))
                    }
                    c.stroke(p, with: .color(col), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                }
            }
        }
        .onChange(of: trigger) {
            guard !still else { return }
            start = Date()
            DispatchQueue.main.asyncAfter(deadline: .now() + life) { start = nil }
        }
    }
}
