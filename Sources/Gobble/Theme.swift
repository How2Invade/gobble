import SwiftUI
import AppKit
import CoreText

// Everything that makes Gobble look like it lives in a sketchbook.

enum Ink {
    static let pencil = Color(red: 0.16, green: 0.15, blue: 0.14)
    static let graphite = Color(red: 0.42, green: 0.40, blue: 0.38)
    static let wash = Color(red: 0.86, green: 0.85, blue: 0.82)
    static let paper = Color(red: 0.97, green: 0.95, blue: 0.92)
    static let highlighter = Color(red: 1.0, green: 0.89, blue: 0.36)
    static let redPencil = Color(red: 0.86, green: 0.33, blue: 0.29)
    static let bluePencil = Color(red: 0.29, green: 0.45, blue: 0.72)
    static let greenPencil = Color(red: 0.33, green: 0.6, blue: 0.4)

    static let nsPencil = NSColor(red: 0.16, green: 0.15, blue: 0.14, alpha: 1)
    static let nsPaper = NSColor(red: 0.97, green: 0.95, blue: 0.92, alpha: 1)
}

enum Fonts {
    static func register() {
        guard let dir = Bundle.main.resourceURL?.appendingPathComponent("Fonts"),
              let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        else { return }
        for f in files where f.pathExtension == "ttf" {
            CTFontManagerRegisterFontsForURL(f as CFURL, .process, nil)
        }
    }
    static func hand(_ size: CGFloat) -> Font { .custom("GloriaHallelujah", size: size) }
    static func script(_ size: CGFloat) -> Font { .custom("HomemadeApple-Regular", size: size) }
    static func nsHand(_ size: CGFloat) -> NSFont {
        NSFont(name: "GloriaHallelujah", size: size) ?? .systemFont(ofSize: size)
    }
}

enum Art {
    static func image(_ name: String) -> NSImage? {
        guard let url = Bundle.main.resourceURL?.appendingPathComponent(name) else { return nil }
        return NSImage(contentsOf: url)
    }
    static let paper: NSImage? = image("paper.png")
    static func mascot(_ mood: String) -> NSImage? { image("Mascot/mascot_\(mood).png") }
}

// MARK: - wobbly shapes

/// Tiny deterministic random so a shape wobbles the same way every frame.
struct Wobble {
    var state: UInt64
    init(_ seed: Int) { state = UInt64(truncatingIfNeeded: seed &* 2654435761 &+ 1013904223) | 1 }
    mutating func next() -> CGFloat {
        state ^= state << 13; state ^= state >> 7; state ^= state << 17
        return CGFloat(state % 10_000) / 10_000.0 * 2 - 1
    }
}

/// Rounded rectangle with slightly jittered edges.
struct SketchRect: Shape {
    var radius: CGFloat = 12
    var roughness: CGFloat = 1.4
    var seed: Int = 1

    func path(in rect: CGRect) -> Path {
        var rng = Wobble(seed)
        let r = min(radius, min(rect.width, rect.height) / 2)
        var pts: [CGPoint] = []
        func corner(_ c: CGPoint, _ start: CGFloat) {
            for i in 0...4 {
                let a = (start + CGFloat(i) * 22.5) * .pi / 180
                pts.append(CGPoint(x: c.x + cos(a) * r, y: c.y + sin(a) * r))
            }
        }
        func edge(_ a: CGPoint, _ b: CGPoint) {
            let len = hypot(b.x - a.x, b.y - a.y)
            let steps = max(1, Int(len / 28))
            for i in 1..<steps {
                let t = CGFloat(i) / CGFloat(steps)
                pts.append(CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t))
            }
        }
        let minX = rect.minX, maxX = rect.maxX, minY = rect.minY, maxY = rect.maxY
        corner(CGPoint(x: minX + r, y: minY + r), 180)
        edge(CGPoint(x: minX + r, y: minY), CGPoint(x: maxX - r, y: minY))
        corner(CGPoint(x: maxX - r, y: minY + r), 270)
        edge(CGPoint(x: maxX, y: minY + r), CGPoint(x: maxX, y: maxY - r))
        corner(CGPoint(x: maxX - r, y: maxY - r), 0)
        edge(CGPoint(x: maxX - r, y: maxY), CGPoint(x: minX + r, y: maxY))
        corner(CGPoint(x: minX + r, y: maxY - r), 90)
        edge(CGPoint(x: minX, y: maxY - r), CGPoint(x: minX, y: minY + r))

        pts = pts.map { CGPoint(x: $0.x + rng.next() * roughness, y: $0.y + rng.next() * roughness) }
        var p = Path()
        guard pts.count > 2 else { return p }
        // smooth curve through the jittered points
        p.move(to: mid(pts[pts.count - 1], pts[0]))
        for i in 0..<pts.count {
            let next = pts[(i + 1) % pts.count]
            p.addQuadCurve(to: mid(pts[i], next), control: pts[i])
        }
        p.closeSubpath()
        return p
    }
    private func mid(_ a: CGPoint, _ b: CGPoint) -> CGPoint { CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2) }
}

/// A circle that does not quite close, like a pen doodle.
struct SketchCircle: Shape {
    var seed: Int = 3
    var roughness: CGFloat = 1.5
    func path(in rect: CGRect) -> Path {
        var rng = Wobble(seed)
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let rx = rect.width / 2, ry = rect.height / 2
        var p = Path()
        let n = 28
        let overshoot = 0.12 + Double(abs(rng.next())) * 0.1
        let start = Double(rng.next()) * .pi
        for i in 0...n + Int(Double(n) * overshoot) {
            let a = start + Double(i) / Double(n) * 2 * .pi
            let wob = 1 + rng.next() * roughness / max(rx, 1)
            let pt = CGPoint(x: c.x + CGFloat(cos(a)) * rx * wob, y: c.y + CGFloat(sin(a)) * ry * wob)
            if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
        }
        return p
    }
}

// MARK: - view helpers

struct PaperBackground: View {
    var body: some View {
        if let img = Art.paper {
            Image(nsImage: img).resizable(resizingMode: .tile)
        } else {
            Ink.paper
        }
    }
}

/// Double pencil outline.
struct Sketched: ViewModifier {
    var radius: CGFloat = 12
    var fill: Color = .clear
    var line: Color = Ink.pencil
    var width: CGFloat = 1.8
    var seed: Int = 1
    func body(content: Content) -> some View {
        content
            .background(SketchRect(radius: radius, roughness: 0.8, seed: seed + 7).fill(fill))
            .overlay(SketchRect(radius: radius, roughness: 1.3, seed: seed).stroke(line, style: .init(lineWidth: width, lineCap: .round, lineJoin: .round)))
            .overlay(SketchRect(radius: radius, roughness: 1.6, seed: seed + 31).stroke(line.opacity(0.45), style: .init(lineWidth: width * 0.6, lineCap: .round)))
    }
}

extension View {
    func sketched(radius: CGFloat = 12, fill: Color = .clear, line: Color = Ink.pencil, width: CGFloat = 1.8, seed: Int = 1) -> some View {
        modifier(Sketched(radius: radius, fill: fill, line: line, width: width, seed: seed))
    }
}

struct SketchButtonStyle: ButtonStyle {
    var fill: Color = Ink.wash.opacity(0.55)
    var seed: Int = 5
    var size: CGFloat = 15
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Fonts.hand(size))
            .foregroundStyle(Ink.pencil)
            .padding(.horizontal, 14).padding(.vertical, 5)
            .frame(minHeight: 32)
            .sketched(radius: 9, fill: configuration.isPressed ? Ink.highlighter.opacity(0.7) : fill, seed: seed)
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .rotationEffect(.degrees(configuration.isPressed ? -1.2 : 0))
            .animation(.spring(response: 0.25, dampingFraction: 0.5), value: configuration.isPressed)
            .contentShape(Rectangle())
    }
}

/// ON / OFF switch in the doodle style.
struct SketchToggle: View {
    @Binding var isOn: Bool
    var body: some View {
        Button { withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) { isOn.toggle() } } label: {
            ZStack(alignment: isOn ? .trailing : .leading) {
                HStack(spacing: 0) {
                    Text("ON").font(Fonts.hand(10)).opacity(isOn ? 1 : 0.0).frame(maxWidth: .infinity)
                    Text("OFF").font(Fonts.hand(10)).opacity(isOn ? 0.0 : 1).frame(maxWidth: .infinity)
                }
                .foregroundStyle(Ink.graphite)
                KnobMark(on: isOn)
                    .stroke(Ink.pencil, style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
                    .frame(width: 10, height: 10)
                    .id(isOn) // redraw the mark each flip
                    .transition(.opacity)
                    .modifier(Scribble())
                    .frame(width: 26, height: 20)
                    .sketched(radius: 5, fill: isOn ? Ink.highlighter : Ink.wash, width: 1.4, seed: isOn ? 3 : 9)
                    .padding(2)
            }
            .frame(width: 72, height: 30)
            .sketched(radius: 7, fill: Ink.paper, width: 1.5, seed: 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(isOn ? "on" : "off")
        .accessibilityAddTraits(.isToggle)
    }
}

/// The doodle on the toggle knob: a tick when on, a little cross when off.
struct KnobMark: Shape {
    let on: Bool
    func path(in r: CGRect) -> Path {
        var p = Path()
        if on {
            p.move(to: CGPoint(x: r.minX, y: r.midY + 1))
            p.addLine(to: CGPoint(x: r.minX + r.width * 0.38, y: r.maxY))
            p.addQuadCurve(to: CGPoint(x: r.maxX + 1, y: r.minY - 1), control: CGPoint(x: r.midX + 1, y: r.midY - 1))
        } else {
            p.move(to: CGPoint(x: r.minX + 1, y: r.minY + 1)); p.addLine(to: CGPoint(x: r.maxX - 1, y: r.maxY - 1))
            p.move(to: CGPoint(x: r.maxX - 1, y: r.minY + 1)); p.addLine(to: CGPoint(x: r.minX + 1, y: r.maxY - 1))
        }
        return p
    }
}

/// Draws the knob mark in like a pen stroke.
private struct Scribble: ViewModifier {
    @State private var drawn = false
    @Environment(\.accessibilityReduceMotion) private var still
    func body(content: Content) -> some View {
        content
            .mask(alignment: .leading) { Rectangle().frame(width: drawn || still ? nil : 0) }
            .onAppear { withAnimation(.easeOut(duration: 0.25).delay(0.12)) { drawn = true } }
    }
}

/// Hand drawn row of chips, used for filters and pickers.
struct ChipPicker<T: Hashable>: View {
    let options: [(T, String)]
    @Binding var selection: T
    @Namespace private var ns
    var body: some View {
        HStack(spacing: 8) {
            ForEach(Array(options.enumerated()), id: \.offset) { i, opt in
                let on = opt.0 == selection
                Button { withAnimation(.spring(response: 0.35, dampingFraction: 0.7)) { selection = opt.0 } } label: {
                    Text(opt.1)
                        .font(Fonts.hand(14))
                        .foregroundStyle(Ink.pencil)
                        .padding(.horizontal, 12).padding(.vertical, 4)
                        .frame(minHeight: 32)
                        .background {
                            if on { SketchRect(radius: 10, roughness: 0.8, seed: 9).fill(Ink.highlighter.opacity(0.85)).matchedGeometryEffect(id: "on", in: ns) }
                        }
                        .sketched(radius: 10, fill: on ? .clear : Color.white.opacity(0.35), width: on ? 1.8 : 1.3, seed: i * 13 + 2)
                        .rotationEffect(.degrees(on ? -1.5 : 0))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}
