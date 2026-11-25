import SwiftUI
import AppKit
import PDFKit

/// Gobble's own preview, inside the sketchbook window. Space opens it, arrows flip, esc closes.
struct PeekView: View {
    let shot: Shot
    @ObservedObject var st: LibraryState

    var body: some View {
        let list = st.shown
        let i = list.firstIndex { $0.id == shot.id } ?? 0
        ZStack {
            Color.black.opacity(0.3).ignoresSafeArea()
                .onTapGesture { st.togglePeek() }

            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    KindGlyph(kind: shot.kind)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(shot.title).font(Fonts.hand(15)).foregroundStyle(Ink.pencil).lineLimit(1).truncationMode(.middle)
                        Text("\(i + 1) of \(list.count) · \(shot.meta)").font(Fonts.hand(11)).foregroundStyle(Ink.graphite)
                    }
                    Spacer(minLength: 12)
                    Button("open") { st.open(shot) }.buttonStyle(SketchButtonStyle(seed: 3, size: 13))
                    ForEach(ExportFormat.allCases) { f in
                        Button(f == .docx ? "Word" : f.label) { st.export([shot], f) }
                            .buttonStyle(SketchButtonStyle(fill: f == .pdf ? Ink.highlighter : Ink.wash.opacity(0.5), seed: f.label.count * 5, size: 13))
                    }
                    Button { st.togglePeek() } label: {
                        Text("×").font(Fonts.hand(22)).frame(width: 34, height: 34).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).foregroundStyle(Ink.graphite)
                    .accessibilityLabel("close preview")
                }
                .padding(.horizontal, 16).padding(.vertical, 10)

                Rectangle().fill(Ink.pencil.opacity(0.15)).frame(height: 1)

                PeekContent(url: Library.shared.url(shot))
                    .id(shot.id)
                    .transition(.opacity)

                Rectangle().fill(Ink.pencil.opacity(0.15)).frame(height: 1)

                HStack(spacing: 10) {
                    arrow("‹", enabled: i > 0) { st.move(-1, 0, extend: false) }
                    arrow("›", enabled: i < list.count - 1) { st.move(1, 0, extend: false) }
                    Text("← → to flip · pinch to zoom · space to close").font(Fonts.hand(12)).foregroundStyle(Ink.graphite)
                    Spacer()
                }
                .padding(.horizontal, 12).padding(.vertical, 6)
            }
            .background(Ink.paper)
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(Ink.pencil.opacity(0.3), lineWidth: 1))
            .shadow(color: .black.opacity(0.25), radius: 24, y: 10)
            .padding(.horizontal, 36).padding(.vertical, 26)
        }
    }

    private func arrow(_ t: String, enabled: Bool, _ a: @escaping () -> Void) -> some View {
        Button(action: a) {
            Text(t).font(Fonts.hand(22)).frame(width: 34, height: 30).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(enabled ? Ink.pencil : Ink.graphite.opacity(0.3))
        .disabled(!enabled)
        .accessibilityLabel(t == "‹" ? "previous" : "next")
    }
}

/// PDFs get a real PDF viewer, pictures a zoomable, scrollable view.
struct PeekContent: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> NSView {
        if url.pathExtension.lowercased() == "pdf" {
            let v = PDFView()
            v.autoScales = true
            v.displayMode = .singlePageContinuous
            v.backgroundColor = NSColor(red: 0.9, green: 0.89, blue: 0.86, alpha: 1)
            v.document = PDFDocument(url: url)
            return v
        }
        let v = ZoomImage()
        v.load(url)
        return v
    }

    func updateNSView(_ v: NSView, context: Context) {}
}

final class ZoomImage: NSScrollView {
    private let holder = FlippedView()
    private let imageView = NSImageView()
    private var natural = CGSize.zero
    private var fitted = false

    init() {
        super.init(frame: .zero)
        contentView = CenteringClipView()
        hasVerticalScroller = true
        hasHorizontalScroller = true
        autohidesScrollers = true
        allowsMagnification = true
        minMagnification = 0.05
        maxMagnification = 8
        backgroundColor = NSColor(red: 0.9, green: 0.89, blue: 0.86, alpha: 1)
        imageView.imageScaling = .scaleAxesIndependently
        holder.addSubview(imageView)
        documentView = holder
    }
    required init?(coder: NSCoder) { fatalError() }

    func load(_ url: URL) {
        DispatchQueue.global(qos: .userInitiated).async {
            guard let img = NSImage(contentsOf: url), let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
            let scale = Exporter.imageScale(cg)
            let size = CGSize(width: CGFloat(cg.width) / scale, height: CGFloat(cg.height) / scale)
            DispatchQueue.main.async {
                self.natural = size
                self.imageView.image = img
                self.holder.frame = CGRect(origin: .zero, size: size)
                self.imageView.frame = self.holder.bounds
                self.fitted = false
                self.needsLayout = true
            }
        }
    }

    // first time it has a size: fit the width, start at the top
    override func layout() {
        super.layout()
        guard !fitted, natural.width > 0, contentSize.width > 0 else { return }
        fitted = true
        magnification = min(1, (contentSize.width - 32) / natural.width)
        contentView.scroll(to: .zero)
        reflectScrolledClipView(contentView)
    }
}

final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

/// keeps a small picture in the middle instead of stuck in the corner
final class CenteringClipView: NSClipView {
    override func constrainBoundsRect(_ proposed: NSRect) -> NSRect {
        var r = super.constrainBoundsRect(proposed)
        guard let d = documentView else { return r }
        if r.width > d.frame.width { r.origin.x = (d.frame.width - r.width) / 2 }
        if r.height > d.frame.height { r.origin.y = (d.frame.height - r.height) / 2 }
        return r
    }
}
