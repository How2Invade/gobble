import AppKit
import SwiftUI

/// `./build.sh test`: checks stitching, page cuts and exports on fake pages,
/// and renders the main screens to PNGs.
@MainActor
enum SelfTest {
    static func run(out: URL) {
        let fm = FileManager.default
        try? fm.createDirectory(at: out, withIntermediateDirectories: true)
        var report: [String] = []
        func log(_ s: String) { report.append(s); print(s) }

        // 1. stitching against pages where we know the right answer
        let cases: [(String, Int, Int, [Int], Bool)] = [
            ("plain page", 0, 0, [430, 430, 300, 512, 430, 430, 430, 430, 430, 430, 430, 430], false),
            ("sticky header + footer", 90, 60, [380, 380, 210, 380, 380, 380, 380, 380, 380, 380, 380, 380, 380], false),
            ("blank gaps + repeating rows", 70, 0, [400, 260, 400, 400, 400, 333, 400, 400, 400, 400, 400, 400], true),
            ("tiny steps", 0, 40, [60, 75, 90, 120, 60, 200, 60, 60, 60, 60], false),
        ]
        for (name, header, footer, steps, gaps) in cases {
            let page = fakePage(width: 900, height: 3600, gaps: gaps)
            let view = 820
            let body = view - header - footer
            var offs = [0]
            for s in steps { offs.append(min(offs.last! + s, page.height - body)) }
            offs.append(offs.last!) // scrolled into the end
            let frames = offs.map { frame(page: page, offset: $0, view: view, header: header, footer: footer) }
            let st = Stitcher(first: frames[0])
            var trail: [String] = []
            for (i, f) in frames.dropFirst().enumerated() {
                trail.append("\(st.add(f, expected: offs[i + 1] - offs[i]))")
            }
            let expectH = header + min(page.height, offs.last! + body) + footer
            guard let got = st.result() else { log("✗ \(name): no result"); continue }
            let expected = frame(page: page, offset: 0, view: expectH, header: header, footer: footer)
            let diff = meanDiff(got, expected)
            let ok = got.height == expectH && diff < 1.0
            log("\(ok ? "✓" : "✗") stitch \(name): got \(got.height)px want \(expectH)px, diff \(String(format: "%.2f", diff))")
            if !ok { log("   steps: \(trail.joined(separator: " "))") }
            try? Exporter.writePNG(got, to: out.appendingPathComponent("stitch-\(name.replacingOccurrences(of: " ", with: "_")).png"))
        }

        // a sidebar that doesn't scroll should show up once, not in every strip
        do {
            let page = fakePage(width: 900, height: 3600, gaps: false)
            let offs = stride(from: 0, through: 2400, by: 400).map { $0 }
            let frames = offs.map { withSidebar(frame(page: page, offset: $0, view: 820, header: 0, footer: 0)) }
            let st = Stitcher(first: frames[0])
            for (i, f) in frames.dropFirst().enumerated() { _ = st.add(f, expected: offs[i + 1] - offs[i]) }
            if let got = st.result() {
                let marks = markerRuns(got, x: 100)
                log("\(marks == 1 ? "✓" : "✗") stitch sidebar: marker shows \(marks)x, want 1")
                try? Exporter.writePNG(got, to: out.appendingPathComponent("stitch-sidebar.png"))
            } else { log("✗ stitch sidebar: no result") }
        }

        // the end of a page: content runs out, the rest is empty, the last scroll moves less than asked
        do {
            let content = fakePage(width: 900, height: 1300, gaps: false)
            let ctx = CGContext(data: nil, width: 900, height: 1700, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
            ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 900, height: 1700))
            ctx.draw(content, in: CGRect(x: 0, y: 400, width: 900, height: 1300))
            let page = ctx.makeImage()!
            let offs = [0, 450, 900, 940, 940]
            let frames = offs.map { frame(page: page, offset: $0, view: 820, header: 60, footer: 0) }
            let st = Stitcher(first: frames[0])
            var trail: [String] = []
            for f in frames.dropFirst() { trail.append("\(st.add(f, expected: 450))") }
            if let got = st.result() {
                let want = 60 + 1700
                let diff = meanDiff(got, frame(page: page, offset: 0, view: want, header: 60, footer: 0))
                let ok = abs(got.height - want) < 4 && diff < 1.0
                log("\(ok ? "✓" : "✗") stitch page end: got \(got.height)px want \(want)px, diff \(String(format: "%.2f", diff))")
                if !ok { log("   steps: \(trail.joined(separator: " "))") }
                try? Exporter.writePNG(got, to: out.appendingPathComponent("stitch-page_end.png"))
            } else { log("✗ stitch page end: no result") }
        }

        // markup: arrow, box and highlighter baked into a copy
        do {
            let base = frame(page: fakePage(width: 900, height: 900, gaps: false), offset: 0, view: 600, header: 50, footer: 0)
            let red = NSColor(Ink.redPencil).cgColor
            let marks = [Mark(tool: .highlight, color: red, points: [CGPoint(x: 60, y: 130), CGPoint(x: 300, y: 132), CGPoint(x: 420, y: 128)]),
                         Mark(tool: .box, color: red, points: [CGPoint(x: 500, y: 200), CGPoint(x: 820, y: 380)]),
                         Mark(tool: .arrow, color: NSColor(Ink.bluePencil).cgColor, points: [CGPoint(x: 200, y: 520), CGPoint(x: 480, y: 300)])]
            if let got = MarkDrawer.render(base, marks) {
                let diff = meanDiff(got, base)
                log("\(got.width == base.width && diff > 0.5 ? "✓" : "✗") markup: changed \(String(format: "%.2f", diff))")
                try? Exporter.writePNG(got, to: out.appendingPathComponent("markup.png"))
                snap(MarkupView(shot: Shot(file: "test.png", kind: .shot, created: Date(), title: "Shot test"), image: base, close: {}).frame(width: 900, height: 560), "markup", out)
            } else { log("✗ markup: no image") }
        }

        // 2. page cutting should land in white space, not through text
        let tall = fakePage(width: 900, height: 5200, gaps: true)
        let cuts = Paginator.cuts(for: tall, pageHeight: 1270)
        let sig = Signature(tall)
        let bad = cuts.dropFirst().filter { sig.busy[$0.top] > 30 }
        log("\(bad.isEmpty ? "✓" : "✗") page cuts: \(cuts.count) pages, \(bad.count) cut through ink, heights \(cuts.map(\.height))")

        // 3. exports
        let pages = cuts.compactMap { Pixels.crop(tall, top: $0.top, height: $0.height) }
        do {
            let pdf = out.appendingPathComponent("test.pdf")
            try Exporter.writePDF(pages.map { .image($0, scale: 2) }, to: pdf, style: .a4, margin: 24)
            let n = CGPDFDocument(pdf as CFURL)?.numberOfPages ?? 0
            log("\(n == pages.count ? "✓" : "✗") pdf: \(n) pages")
            let docx = out.appendingPathComponent("test.docx")
            try Exporter.writeDOCX(pages, to: docx, style: .a4)
            log("\(fm.fileExists(atPath: docx.path) ? "✓" : "✗") docx: \((try? fm.attributesOfItem(atPath: docx.path)[.size] as? Int) ?? 0) bytes")
            let png = out.appendingPathComponent("test.png")
            try Exporter.writePNG(tall, to: png)
            log("✓ png")
            // a pile of mixed files through the belly path
            let mixed = Exporter.pages(from: [png, pdf])
            log("✓ mixed files -> \(mixed.count) pages")

            // combining a few screenshots of different sizes, the belly way
            let shots = [(1600, 1000), (1280, 520), (700, 420), (1600, 3800), (900, 600)].enumerated().map { i, wh in
                frame(page: fakePage(width: wh.0, height: max(wh.1, 900), gaps: i % 2 == 0), offset: 0, view: wh.1, header: 50, footer: 0)
            }
            var shotURLs: [URL] = []
            for (i, img) in shots.enumerated() {
                let u = out.appendingPathComponent("combine-src-\(i).png")
                try Exporter.writePNG(img, to: u)
                shotURLs.append(u)
            }
            for layout in PDFLayout.allCases {
                let u = out.appendingPathComponent("combined-\(layout.rawValue).pdf")
                try Exporter.writeCombined(Exporter.sources(from: shotURLs), to: u, style: .a4, margin: 24, layout: layout)
                guard let doc = CGPDFDocument(u as CFURL) else { log("✗ combine \(layout)"); continue }
                let size = doc.page(at: 1)?.getBoxRect(.mediaBox).size ?? .zero
                let a4 = abs(size.width - 595.28) < 1 && abs(size.height - 841.89) < 1
                log("\(a4 ? "✓" : "✗") combine \(layout.rawValue): \(doc.numberOfPages) pages, page \(Int(size.width))x\(Int(size.height))")
                for i in 1...min(doc.numberOfPages, 4) {
                    if let pg = doc.page(at: i), let img = Exporter.render(pg, scale: 1) {
                        try Exporter.writePNG(img, to: out.appendingPathComponent("combined-\(layout.rawValue)-p\(i).png"))
                    }
                }
            }
        } catch { log("✗ export: \(error)") }

        // 4. screens
        let model = MascotModel()
        model.shown = true
        model.dialOpen = true
        model.bubble = "nom nom!"
        model.belly = [out.appendingPathComponent("test.png"), out.appendingPathComponent("test.pdf")]
        snap(MascotView(model: model, act: { _ in }, acceptOffer: { _ in }), "mascot-dial", out)
        let m2 = MascotModel(); m2.shown = true; m2.offer = [out.appendingPathComponent("test.png")]
        snap(MascotView(model: m2, act: { _ in }, acceptOffer: { _ in }), "mascot-offer", out)
        snap(BellyView(model: model, close: {}), "belly", out)
        snap(VStack(alignment: .leading, spacing: 8) {
            ForEach(Shortcuts.actions) { a in HStack { Text(a.label).font(Fonts.hand(14)); Spacer(); ShortcutField(action: a) } }
        }.frame(width: 300).padding(20).background(Ink.paper), "shortcuts", out)
        snap(HStack(spacing: 20) {
            ForEach([true, false], id: \.self) { on in
                KnobMark(on: on).stroke(Ink.pencil, style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
                    .frame(width: 10, height: 10).frame(width: 26, height: 20)
                    .sketched(radius: 5, fill: on ? Ink.highlighter : Ink.wash, width: 1.4, seed: 3)
            }
        }.padding(20).background(Ink.paper), "knobs", out)
        for s in OnboardStep.allCases { snap(OnboardingView(start: s, done: {}), "onboarding-\(s)", out) }
        let hm = CaptureHUDModel(); hm.frames = 7; hm.height = 5321; hm.frameHeight = 1600; hm.pages = true
        snap(CaptureHUDView(model: hm, stop: {}, cancel: {}), "hud", out)
        let fake = Shot(file: "test.png", kind: .pages, created: Date(), title: "Page Shot test", pages: 4)
        snap(ResultCardView(shot: fake, url: out.appendingPathComponent("test.png"), preview: {}, keep: {}, toss: {}), "result-card", out)
        snap(LibraryView().frame(width: 1000, height: 700), "library", out)
        let files = ["test.png", "stitch-sticky_header_+_footer.png", "stitch-plain_page.png", "test.pdf"]
        let kinds: [ShotKind] = [.shot, .long, .pages, .gobbled]
        let cards = HStack(alignment: .top, spacing: 26) {
            ForEach(0..<4, id: \.self) { i in
                DocCard(shot: Shot(file: files[i], kind: kinds[i], created: Date(), title: "\(kinds[i].label) \(i + 1)", text: "hello world", starred: i == 1, pages: i == 2 ? 5 : 1),
                        url: out.appendingPathComponent(files[i]), picked: i == 3, query: i == 0 ? "world" : "")
                    .frame(width: 230)
            }
        }
        .padding(40)
        .background(PaperBackground())
        snap(cards, "cards", out)
        let rows = VStack(spacing: 2) {
            ForEach(0..<4, id: \.self) { i in
                ShotRow(shot: Shot(file: files[i], kind: kinds[i], created: Date(), title: "\(kinds[i].label) \(i + 1)", starred: i == 1, pages: i == 2 ? 5 : 1),
                        url: out.appendingPathComponent(files[i]), picked: i == 2, query: "")
            }
        }.frame(width: 900).padding(30).background(PaperBackground())
        snap(rows, "rows", out)
        snap(Greeting(subtitle: "12 things in your sketchbook", alwaysTalk: true).padding(60).background(PaperBackground()), "greeting", out)

        try? report.joined(separator: "\n").write(to: out.appendingPathComponent("report.txt"), atomically: true, encoding: .utf8)
    }

    private static func snap<V: View>(_ v: V, _ name: String, _ out: URL) {
        let r = ImageRenderer(content: v.environment(\.colorScheme, .light))
        r.scale = 2
        guard let img = r.cgImage else { print("✗ snap \(name)"); return }
        try? Exporter.writePNG(img, to: out.appendingPathComponent("ui-\(name).png"))
        print("✓ snap \(name) \(img.width)x\(img.height)")
    }

    /// fake page: text lines, boxes, gaps and repeated rows
    static func fakePage(width: Int, height: Int, gaps: Bool) -> CGImage {
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        var rng = Wobble(42)
        var y = 30 // from the top
        var line = 0
        while y < height - 40 {
            line += 1
            if gaps && line % 23 == 0 { y += 260; continue }                  // big empty stretch
            if gaps && (line / 10) % 5 == 2 {                                  // identical list rows
                ctx.setFillColor(CGColor(gray: 0.3, alpha: 1))
                ctx.fill(CGRect(x: 40, y: height - y - 14, width: 300, height: 14))
                y += 34; continue
            }
            if line % 9 == 0 {
                ctx.setFillColor(CGColor(red: CGFloat(abs(rng.next())), green: 0.5, blue: CGFloat(abs(rng.next())), alpha: 1))
                ctx.fill(CGRect(x: 40, y: height - y - 120, width: width - 80, height: 120))
                y += 150; continue
            }
            // a line of words: dark blocks of random width
            var x = 40
            ctx.setFillColor(CGColor(gray: 0.12, alpha: 1))
            while x < width - 80 {
                let w = 20 + Int(abs(rng.next()) * 70)
                ctx.fill(CGRect(x: x, y: height - y - 16, width: min(w, width - 40 - x), height: 16))
                x += w + 12
            }
            y += 32
        }
        return ctx.makeImage()!
    }

    /// the visible part at a scroll offset, with optional sticky header and footer
    static func frame(page: CGImage, offset: Int, view: Int, header: Int, footer: Int) -> CGImage {
        let w = page.width
        let ctx = CGContext(data: nil, width: w, height: view, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        // page content: its row `offset` sits right under the header
        ctx.draw(page, in: CGRect(x: 0, y: view - header + offset - page.height, width: w, height: page.height))
        if header > 0 {
            ctx.setFillColor(CGColor(red: 0.2, green: 0.3, blue: 0.7, alpha: 1))
            ctx.fill(CGRect(x: 0, y: view - header, width: w, height: header))
            ctx.setFillColor(CGColor(gray: 1, alpha: 1))
            ctx.fill(CGRect(x: 30, y: view - header + 30, width: 160, height: 20))
        }
        if footer > 0 {
            ctx.setFillColor(CGColor(red: 0.8, green: 0.3, blue: 0.2, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: footer))
            ctx.setFillColor(CGColor(gray: 1, alpha: 1))
            ctx.fill(CGRect(x: w - 200, y: 18, width: 150, height: 16))
        }
        return ctx.makeImage()!
    }

    /// a fixed left panel with a red marker near its bottom
    static func withSidebar(_ f: CGImage) -> CGImage {
        let ctx = CGContext(data: nil, width: f.width, height: f.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        ctx.draw(f, in: CGRect(x: 0, y: 0, width: f.width, height: f.height))
        ctx.setFillColor(CGColor(gray: 0.95, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 200, height: f.height))
        ctx.setFillColor(CGColor(red: 0.9, green: 0.1, blue: 0.1, alpha: 1))
        ctx.fill(CGRect(x: 30, y: 60, width: 140, height: 24))
        return ctx.makeImage()!
    }

    /// how many separate red blocks a column has
    static func markerRuns(_ img: CGImage, x: Int) -> Int {
        guard let col = img.cropping(to: CGRect(x: x, y: 0, width: 1, height: img.height)) else { return -1 }
        var px = [UInt8](repeating: 0, count: img.height * 4)
        let ctx = CGContext(data: &px, width: 1, height: img.height, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(col, in: CGRect(x: 0, y: 0, width: 1, height: img.height))
        var runs = 0, inside = false
        for y in 0..<img.height {
            let red = px[y * 4] > 180 && px[y * 4 + 1] < 80
            if red && !inside { runs += 1 }
            inside = red
        }
        return runs
    }

    static func meanDiff(_ a: CGImage, _ b: CGImage) -> Double {
        let sa = Signature(a), sb = Signature(b)
        let rows = min(sa.rows, sb.rows)
        guard rows > 0 else { return 999 }
        var t = 0
        for r in 0..<rows { t += sa.rowDiff(r, sb, r) }
        return Double(t) / Double(rows * Signature.cols) + Double(abs(sa.rows - sb.rows))
    }
}
