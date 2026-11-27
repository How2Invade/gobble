import SwiftUI
import AppKit

/// Shots pinned on top of everything, like sticky notes. Drag to move, pinch to resize, double click to close.
@MainActor
enum Pins {
    private static var panels: [PinPanel] = []

    static func pin(_ shots: [Shot]) {
        for (i, s) in shots.prefix(6).enumerated() {
            if let img = Library.shared.fullImage(s) { pin(img, nudge: CGFloat(i) * 28) }
        }
    }

    static func pin(_ img: CGImage, nudge: CGFloat = 0) {
        var mouse = NSEvent.mouseLocation
        mouse.x += nudge; mouse.y -= nudge
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main ?? NSScreen.screens[0]
        let vf = screen.visibleFrame
        let scale = Exporter.imageScale(img)
        var size = CGSize(width: CGFloat(img.width) / scale, height: CGFloat(img.height) / scale)
        let fit = min(vf.width * 0.45 / size.width, vf.height * 0.7 / size.height, 1)
        size = CGSize(width: size.width * fit, height: size.height * fit)

        let p = PinPanel(size: size, aspect: size.width / size.height)
        p.contentView = NSHostingView(rootView: PinView(image: NSImage(cgImage: img, size: .zero),
                                                        close: { [weak p] in if let p { close(p) } },
                                                        panel: p))
        let x = min(max(mouse.x - size.width / 2, vf.minX), vf.maxX - size.width)
        let y = min(max(mouse.y - size.height / 2, vf.minY), vf.maxY - size.height)
        p.setFrameOrigin(CGPoint(x: x, y: y))
        p.orderFrontRegardless()
        panels.append(p)
        Sound.play("Pop")
    }

    static func close(_ p: PinPanel) {
        panels.removeAll { $0 === p }
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.18; p.animator().alphaValue = 0 }, completionHandler: { p.orderOut(nil) })
    }
}

final class PinPanel: NSPanel {
    let aspect: CGFloat
    private var pinchStart: CGRect?

    init(size: CGSize, aspect: CGFloat) {
        self.aspect = aspect
        super.init(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .floating
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    }
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { Pins.close(self) } // esc

    func move(by d: CGPoint) { setFrameOrigin(CGPoint(x: frame.minX + d.x, y: frame.minY + d.y)) }

    /// resize around the center, keeping the picture's shape
    func pinch(_ m: CGFloat, ended: Bool) {
        let base = pinchStart ?? frame
        pinchStart = ended ? nil : base
        let w = min(max(base.width * m, 80), (screen?.visibleFrame.width ?? 2000))
        let h = w / aspect
        setFrame(CGRect(x: base.midX - w / 2, y: base.midY - h / 2, width: w, height: h), display: true)
    }
}

struct PinView: View {
    let image: NSImage
    let close: () -> Void
    weak var panel: PinPanel?
    @State private var hover = false
    @State private var shown = false
    @State private var dragFrom: CGPoint?
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        Image(nsImage: image)
            .resizable()
            .interpolation(.high)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Ink.pencil.opacity(hover ? 0.6 : 0.25), lineWidth: 1.5))
            .overlay(alignment: .topTrailing) {
                if hover {
                    Button(action: close) {
                        Text("×").font(Fonts.hand(18)).foregroundStyle(Ink.pencil)
                            .frame(width: 28, height: 28)
                            .background(Ink.paper, in: Circle())
                            .overlay(Circle().stroke(Ink.pencil, lineWidth: 1.2))
                    }
                    .buttonStyle(.plain)
                    .padding(6)
                    .transition(.scale(scale: 0.5).combined(with: .opacity))
                    .accessibilityLabel("unpin")
                }
            }
            .scaleEffect(shown || still ? 1 : 0.85)
            .opacity(shown || still ? 1 : 0)
            .onAppear { withAnimation(.spring(response: 0.35, dampingFraction: 0.6)) { shown = true } }
            .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h } }
            .onTapGesture(count: 2, perform: close)
            .gesture(
                DragGesture(minimumDistance: 2, coordinateSpace: .global)
                    .onChanged { _ in
                        let m = NSEvent.mouseLocation
                        if let f = dragFrom { panel?.move(by: CGPoint(x: m.x - f.x, y: m.y - f.y)) }
                        dragFrom = m
                    }
                    .onEnded { _ in dragFrom = nil }
            )
            .simultaneousGesture(
                MagnifyGesture()
                    .onChanged { panel?.pinch($0.magnification, ended: false) }
                    .onEnded { panel?.pinch($0.magnification, ended: true) }
            )
            .contextMenu {
                Button("copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.writeObjects([image])
                }
                Button("unpin", action: close)
            }
            .help("drag to move · pinch to resize · double click to close")
    }
}
