import SwiftUI
import AppKit

/// Doodle on a shot: arrows, boxes and highlighter. Saves a marked copy, the original stays as is.
enum MarkTool: String, CaseIterable {
    case arrow, box, highlight
    var label: String { self == .highlight ? "highlighter" : rawValue }
}

struct Mark {
    var tool: MarkTool
    var color: CGColor
    var points: [CGPoint] // image pixels, y down. arrow and box use the first and last
}

enum MarkDrawer {
    /// draws in a context where y goes down, sized to an image `width` px wide
    static func draw(_ marks: [Mark], in ctx: CGContext, width: CGFloat) {
        let pen = max(3, width / 320) // pen gets thicker on bigger shots
        for (i, m) in marks.enumerated() {
            guard let a = m.points.first, let b = m.points.last else { continue }
            var rng = Wobble(i + 7)
            ctx.saveGState()
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            switch m.tool {
            case .highlight:
                ctx.setBlendMode(.multiply)
                ctx.setStrokeColor(NSColor(Ink.highlighter).withAlphaComponent(0.8).cgColor)
                ctx.setLineWidth(pen * 6)
                ctx.addLines(between: m.points)
            case .box:
                let r = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
                ctx.setStrokeColor(m.color)
                ctx.setLineWidth(pen)
                ctx.addPath(SketchRect(radius: pen * 2, roughness: pen * 0.5, seed: i + 3).path(in: r).cgPath)
            case .arrow:
                let len = hypot(b.x - a.x, b.y - a.y)
                // a slightly bent shaft, like a quick pen stroke
                let bend = len * 0.05 * rng.next()
                let c = CGPoint(x: (a.x + b.x) / 2 - (b.y - a.y) / len * bend, y: (a.y + b.y) / 2 + (b.x - a.x) / len * bend)
                ctx.setStrokeColor(m.color)
                ctx.setLineWidth(pen)
                ctx.move(to: a)
                ctx.addQuadCurve(to: b, control: c)
                let ang = atan2(b.y - c.y, b.x - c.x)
                let head = min(len * 0.4, pen * 8)
                for side in [-1.0, 1.0] {
                    let t = ang + side * (0.5 + 0.06 * rng.next())
                    ctx.move(to: b)
                    ctx.addLine(to: CGPoint(x: b.x - head * cos(t), y: b.y - head * sin(t)))
                }
            }
            ctx.strokePath()
            ctx.restoreGState()
        }
    }

    /// the shot with the marks baked in
    static func render(_ img: CGImage, _ marks: [Mark]) -> CGImage? {
        guard let ctx = CGContext(data: nil, width: img.width, height: img.height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        let h = CGFloat(img.height)
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: CGFloat(img.width), height: h))
        ctx.translateBy(x: 0, y: h)
        ctx.scaleBy(x: 1, y: -1)
        draw(marks, in: ctx, width: CGFloat(img.width))
        return ctx.makeImage()
    }
}

struct MarkupView: View {
    let shot: Shot
    let image: CGImage
    let close: () -> Void

    @State private var tool: MarkTool = .arrow
    @State private var color = 0
    @State private var marks: [Mark] = []
    @State private var drawing: Mark?
    @State private var saved = false

    private static let colors: [Color] = [Ink.redPencil, Ink.bluePencil, Ink.pencil]

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Rectangle().fill(Ink.pencil.opacity(0.15)).frame(height: 1)
            canvas.padding(18)
        }
        .background(PaperBackground().ignoresSafeArea())
    }

    private var toolbar: some View {
        HStack(spacing: 14) {
            ChipPicker(options: MarkTool.allCases.map { ($0, $0.label) }, selection: $tool)
            if tool != .highlight {
                HStack(spacing: 8) {
                    ForEach(Self.colors.indices, id: \.self) { i in
                        Button { withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) { color = i } } label: {
                            SketchCircle(seed: i + 2).fill(Self.colors[i])
                                .overlay(SketchCircle(seed: i + 5).stroke(Ink.pencil, lineWidth: color == i ? 2 : 0.8))
                                .frame(width: 22, height: 22)
                                .scaleEffect(color == i ? 1.2 : 1)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(["red", "blue", "black"][i])
                    }
                }
                .transition(.scale.combined(with: .opacity))
            }
            Spacer(minLength: 10)
            Button("undo") { withAnimation(.easeOut(duration: 0.15)) { _ = marks.popLast() } }
                .buttonStyle(SketchButtonStyle(seed: 8, size: 14))
                .keyboardShortcut("z", modifiers: .command)
                .disabled(marks.isEmpty)
                .opacity(marks.isEmpty ? 0.45 : 1)
            Button("cancel", action: close)
                .buttonStyle(SketchButtonStyle(seed: 9, size: 14))
                .keyboardShortcut(.cancelAction)
            Button(saved ? "✓ saved" : "save a copy") { save() }
                .buttonStyle(SketchButtonStyle(fill: Ink.highlighter, seed: 10, size: 14))
                .keyboardShortcut(.defaultAction)
                .disabled(marks.isEmpty || saved)
                .opacity(marks.isEmpty ? 0.45 : 1)
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.75), value: tool)
        .padding(.horizontal, 18).padding(.top, 30).padding(.bottom, 10)
    }

    private var canvas: some View {
        GeometryReader { geo in
            let iw = CGFloat(image.width), ih = CGFloat(image.height)
            let k = min(geo.size.width / iw, geo.size.height / ih)
            let fit = CGRect(x: (geo.size.width - iw * k) / 2, y: (geo.size.height - ih * k) / 2, width: iw * k, height: ih * k)
            let toImage = { (p: CGPoint) in
                CGPoint(x: min(max((p.x - fit.minX) / k, 0), iw), y: min(max((p.y - fit.minY) / k, 0), ih))
            }
            ZStack(alignment: .topLeading) {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .frame(width: fit.width, height: fit.height)
                    .overlay(Rectangle().stroke(Ink.pencil.opacity(0.25), lineWidth: 1))
                    .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
                    .offset(x: fit.minX, y: fit.minY)
                Canvas { ctx, _ in
                    ctx.withCGContext { cg in
                        cg.translateBy(x: fit.minX, y: fit.minY)
                        cg.scaleBy(x: k, y: k)
                        MarkDrawer.draw(marks + (drawing.map { [$0] } ?? []), in: cg, width: iw)
                    }
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        let p = toImage(v.location)
                        if drawing == nil {
                            drawing = Mark(tool: tool, color: NSColor(Self.colors[color]).cgColor, points: [p])
                        } else if tool == .highlight {
                            drawing?.points.append(p)
                        } else {
                            drawing?.points = [drawing!.points[0], p]
                        }
                    }
                    .onEnded { v in
                        // a click without a drag isn't a mark
                        if let d = drawing, hypot(v.translation.width, v.translation.height) > 4 { marks.append(d) }
                        drawing = nil
                    }
            )
            .onHover { inside in if inside { NSCursor.crosshair.push() } else { NSCursor.pop() } }
        }
    }

    private func save() {
        guard let out = MarkDrawer.render(image, marks),
              (try? Library.shared.addImage(out, kind: shot.kind == .shot ? .shot : .long, title: "\(shot.title) marked")) != nil
        else { NSSound.beep(); return }
        withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) { saved = true }
        Sound.play("Pop")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: close)
    }
}
