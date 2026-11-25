import AppKit
import PDFKit
import UniformTypeIdentifiers

enum ExportFormat: String, CaseIterable, Identifiable {
    case pdf, png, docx
    var id: String { rawValue }
    var label: String { rawValue.uppercased() }
    var ext: String { rawValue }
}

/// One page of an export: a picture or a page from a PDF.
enum PageSource {
    case image(CGImage, scale: CGFloat)
    case pdfPage(CGPDFPage)
}

enum Exporter {
    // MARK: PDF

    static func writePDF(_ pages: [PageSource], to url: URL, style: PageStyle = Prefs.shared.pageStyle,
                         margin: CGFloat = CGFloat(Prefs.shared.pageMargin), centered: Bool = false) throws {
        guard let consumer = CGDataConsumer(url: url as CFURL),
              let ctx = CGContext(consumer: consumer, mediaBox: nil, [kCGPDFContextCreator as String: "Gobble"] as CFDictionary)
        else { throw NSError(domain: "Gobble", code: 1, userInfo: [NSLocalizedDescriptionKey: "couldn't write the PDF"]) }

        for page in pages {
            switch page {
            case .image(let img, let scale):
                let naturalPt = CGSize(width: CGFloat(img.width) / scale, height: CGFloat(img.height) / scale)
                var box = CGRect(origin: .zero, size: style.size ?? naturalPt)
                // PDFs top out at 14400pt per side
                if box.height > 14400 { box.size.height = 14400 }
                ctx.beginPDFPage(pageInfo(box))
                ctx.setFillColor(CGColor(gray: 1, alpha: 1))
                ctx.fill(box)
                let m = style.size == nil ? 0 : margin
                let content = box.insetBy(dx: m, dy: m)
                let s = min(content.width / CGFloat(img.width), content.height / CGFloat(img.height))
                let w = CGFloat(img.width) * s, h = CGFloat(img.height) * s
                // top-aligned, or centered for one-per-page
                let r = CGRect(x: content.midX - w / 2, y: centered ? content.midY - h / 2 : content.maxY - h, width: w, height: h)
                ctx.interpolationQuality = .high
                ctx.draw(img, in: r)
                ctx.endPDFPage()

            case .pdfPage(let p):
                let media = p.getBoxRect(.mediaBox)
                let box = CGRect(origin: .zero, size: style.size ?? media.size)
                ctx.beginPDFPage(pageInfo(box))
                ctx.setFillColor(CGColor(gray: 1, alpha: 1))
                ctx.fill(box)
                let m = style.size == nil ? 0 : margin
                let content = box.insetBy(dx: m, dy: m)
                let s = min(content.width / media.width, content.height / media.height)
                ctx.saveGState()
                ctx.translateBy(x: content.midX - media.width * s / 2, y: centered ? content.midY - media.height * s / 2 : content.maxY - media.height * s)
                ctx.scaleBy(x: s, y: s)
                ctx.translateBy(x: -media.minX, y: -media.minY)
                ctx.drawPDFPage(p)
                ctx.restoreGState()
                ctx.endPDFPage()
            }
        }
        ctx.closePDF()
    }

    /// Several files into one PDF.
    /// flow: stack down the page, new page when full. single: one centered per page.
    static func writeCombined(_ sources: [PageSource], to url: URL, style: PageStyle = Prefs.shared.pageStyle,
                              margin: CGFloat = CGFloat(Prefs.shared.pageMargin), layout: PDFLayout = Prefs.shared.layout) throws {
        // one picture or no page size: page = picture
        if style.size == nil || (sources.count == 1 && { if case .image = sources[0] { return true }; return false }()) {
            try writePDF(sources, to: url, style: .screen, margin: 0)
            return
        }
        if layout == .single {
            try writePDF(sources, to: url, style: style, margin: margin, centered: true)
            return
        }
        guard let page = style.size,
              let consumer = CGDataConsumer(url: url as CFURL),
              let ctx = CGContext(consumer: consumer, mediaBox: nil, [kCGPDFContextCreator as String: "Gobble"] as CFDictionary)
        else { throw NSError(domain: "Gobble", code: 1, userInfo: [NSLocalizedDescriptionKey: "couldn't write the PDF"]) }

        let box = CGRect(origin: .zero, size: page)
        let content = box.insetBy(dx: margin, dy: margin)
        let gap: CGFloat = 14
        var y = content.maxY        // where the next picture's top goes
        var open = false

        func newPage() {
            if open { ctx.endPDFPage() }
            ctx.beginPDFPage(pageInfo(box))
            ctx.setFillColor(CGColor(gray: 1, alpha: 1))
            ctx.fill(box)
            y = content.maxY
            open = true
        }
        func pageIsEmpty() -> Bool { !open || y >= content.maxY }

        for src in sources {
            switch src {
            case .pdfPage(let p):
                // pages from real PDFs keep their own page
                if open { ctx.endPDFPage(); open = false }
                try writeOnePDFPage(p, ctx: ctx, box: box, content: content)
            case .image(let img, let scale):
                // shrink to fit the width, never enlarge
                var ptPerPx = min(content.width / CGFloat(img.width), 1 / scale)
                if !open { newPage() }
                let room = y - content.minY
                var h = CGFloat(img.height) * ptPerPx
                if h > room && h * 0.85 <= room {
                    // almost fits: shrink it a little rather than leave a gap
                    ptPerPx *= room / h
                    h = room
                }
                var pieces = [img]
                if h > content.height {
                    // taller than a page: fill the rest of this one, continue on the next
                    var firstPx = Int(room / ptPerPx)
                    if room < content.height * 0.25 { newPage(); firstPx = Int(content.height / ptPerPx) }
                    pieces = []
                    if let c = Paginator.cuts(for: img, pageHeight: firstPx).first, let top = Pixels.crop(img, top: 0, height: c.height) {
                        pieces.append(top)
                        if let rest = Pixels.crop(img, top: c.height, height: img.height - c.height) {
                            pieces += Paginator.cuts(for: rest, pageHeight: Int(content.height / ptPerPx)).compactMap { Pixels.crop(rest, top: $0.top, height: $0.height) }
                        }
                    }
                }
                for piece in pieces {
                    let w = CGFloat(piece.width) * ptPerPx, ph = CGFloat(piece.height) * ptPerPx
                    if y - ph < content.minY - 0.5 && !pageIsEmpty() { newPage() }
                    let r = CGRect(x: content.midX - w / 2, y: y - ph, width: w, height: ph)
                    ctx.interpolationQuality = .high
                    ctx.draw(piece, in: r)
                    // hairline so white shots stand out from the page
                    ctx.setStrokeColor(CGColor(gray: 0.82, alpha: 1))
                    ctx.setLineWidth(0.5)
                    ctx.stroke(r.insetBy(dx: -0.25, dy: -0.25))
                    y -= ph + gap
                }
            }
        }
        if open { ctx.endPDFPage() }
        ctx.closePDF()
    }

    private static func writeOnePDFPage(_ p: CGPDFPage, ctx: CGContext, box: CGRect, content: CGRect) throws {
        let media = p.getBoxRect(.mediaBox)
        ctx.beginPDFPage(pageInfo(box))
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(box)
        let s = min(content.width / media.width, content.height / media.height)
        ctx.saveGState()
        ctx.translateBy(x: content.midX - media.width * s / 2, y: content.midY - media.height * s / 2)
        ctx.scaleBy(x: s, y: s)
        ctx.translateBy(x: -media.minX, y: -media.minY)
        ctx.drawPDFPage(p)
        ctx.restoreGState()
        ctx.endPDFPage()
    }

    /// pictures and PDF pages as they are, without cutting anything up
    static func sources(from urls: [URL]) -> [PageSource] {
        var out: [PageSource] = []
        for url in urls {
            if url.pathExtension.lowercased() == "pdf" {
                guard let doc = CGPDFDocument(url as CFURL) else { continue }
                for i in 1...max(doc.numberOfPages, 1) { if let pg = doc.page(at: i) { out.append(.pdfPage(pg)) } }
            } else if let img = loadImage(url) {
                out.append(.image(img, scale: imageScale(img)))
            }
        }
        return out
    }

    /// page size must be raw CGRect bytes, otherwise it's ignored and you get Letter
    static func pageInfo(_ box: CGRect) -> CFDictionary {
        var b = box
        let data = Data(bytes: &b, count: MemoryLayout<CGRect>.size) as CFData
        return [kCGPDFContextMediaBox as String: data] as CFDictionary
    }

    // MARK: PNG

    static func writePNG(_ img: CGImage, to url: URL) throws {
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw NSError(domain: "Gobble", code: 2, userInfo: [NSLocalizedDescriptionKey: "couldn't write the PNG"])
        }
        CGImageDestinationAddImage(dest, img, nil)
        if !CGImageDestinationFinalize(dest) {
            throw NSError(domain: "Gobble", code: 2, userInfo: [NSLocalizedDescriptionKey: "couldn't write the PNG"])
        }
    }

    static func pngData(_ img: CGImage) -> Data? {
        let rep = NSBitmapImageRep(cgImage: img)
        return rep.representation(using: .png, properties: [:])
    }

    // MARK: DOCX

    /// A .docx is a zip of a few XML files with the pictures inside.
    static func writeDOCX(_ images: [CGImage], to url: URL, style: PageStyle = Prefs.shared.pageStyle, flow: Bool = Prefs.shared.layout == .flow) throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("gobble-docx-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: tmp) }
        try fm.createDirectory(at: tmp.appendingPathComponent("_rels"), withIntermediateDirectories: true)
        try fm.createDirectory(at: tmp.appendingPathComponent("word/_rels"), withIntermediateDirectories: true)
        try fm.createDirectory(at: tmp.appendingPathComponent("word/media"), withIntermediateDirectories: true)

        let page = style.size ?? CGSize(width: 595.28, height: 841.89)
        let marginPt: CGFloat = 36
        let emuPerPt: CGFloat = 12700
        let maxW = (page.width - marginPt * 2) * emuPerPt
        let maxH = (page.height - marginPt * 2) * emuPerPt * 0.97

        var body = ""
        var rels = ""
        for (i, img) in images.enumerated() {
            let n = i + 1
            guard let data = pngData(img) else { continue }
            try data.write(to: tmp.appendingPathComponent("word/media/image\(n).png"))
            rels += "<Relationship Id=\"rIdImg\(n)\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/image\" Target=\"media/image\(n).png\"/>"
            let s = min(maxW / CGFloat(img.width), maxH / CGFloat(img.height), 12700 / Exporter.imageScale(img))
            let cx = Int(CGFloat(img.width) * s), cy = Int(CGFloat(img.height) * s)
            let br = !flow && i < images.count - 1 ? "<w:r><w:br w:type=\"page\"/></w:r>" : ""
            body += """
            <w:p><w:pPr><w:spacing w:after="240"/><w:jc w:val="center"/></w:pPr><w:r><w:drawing><wp:inline distT="0" distB="0" distL="0" distR="0"><wp:extent cx="\(cx)" cy="\(cy)"/><wp:docPr id="\(n)" name="Picture \(n)"/><a:graphic xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"><a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/picture"><pic:pic xmlns:pic="http://schemas.openxmlformats.org/drawingml/2006/picture"><pic:nvPicPr><pic:cNvPr id="\(n)" name="image\(n).png"/><pic:cNvPicPr/></pic:nvPicPr><pic:blipFill><a:blip r:embed="rIdImg\(n)"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill><pic:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="\(cx)" cy="\(cy)"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></pic:spPr></pic:pic></a:graphicData></a:graphic></wp:inline></w:drawing></w:r>\(br)</w:p>
            """
        }

        let tw = { (pt: CGFloat) in Int(pt * 20) } // word measures pages in twentieths of a point
        let document = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing"><w:body>\(body)<w:sectPr><w:pgSz w:w="\(tw(page.width))" w:h="\(tw(page.height))"/><w:pgMar w:top="\(tw(marginPt))" w:right="\(tw(marginPt))" w:bottom="\(tw(marginPt))" w:left="\(tw(marginPt))" w:header="0" w:footer="0" w:gutter="0"/></w:sectPr></w:body></w:document>
        """
        let contentTypes = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Default Extension="png" ContentType="image/png"/><Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/></Types>
        """
        let rootRels = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/></Relationships>
        """
        let docRels = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\(rels)</Relationships>
        """
        try contentTypes.write(to: tmp.appendingPathComponent("[Content_Types].xml"), atomically: true, encoding: .utf8)
        try rootRels.write(to: tmp.appendingPathComponent("_rels/.rels"), atomically: true, encoding: .utf8)
        try document.write(to: tmp.appendingPathComponent("word/document.xml"), atomically: true, encoding: .utf8)
        try docRels.write(to: tmp.appendingPathComponent("word/_rels/document.xml.rels"), atomically: true, encoding: .utf8)

        try? fm.removeItem(at: url)
        let zip = Process()
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zip.currentDirectoryURL = tmp
        zip.arguments = ["-X", "-q", "-r", url.path, "[Content_Types].xml", "_rels", "word"]
        try zip.run()
        zip.waitUntilExit()
        if zip.terminationStatus != 0 {
            throw NSError(domain: "Gobble", code: 3, userInfo: [NSLocalizedDescriptionKey: "couldn't pack the docx"])
        }
    }

    // MARK: reading stuff back in

    /// Turns any pile of files (pictures, PDFs) into pages.
    /// Tall pictures are cut into pages.
    static func pages(from urls: [URL]) -> [PageSource] {
        var out: [PageSource] = []
        let p = Prefs.shared
        for url in urls {
            if url.pathExtension.lowercased() == "pdf" {
                guard let doc = CGPDFDocument(url as CFURL) else { continue }
                for i in 1...max(doc.numberOfPages, 1) { if let pg = doc.page(at: i) { out.append(.pdfPage(pg)) } }
            } else if let img = loadImage(url) {
                let scale = imageScale(img)
                if let size = p.pageStyle.size {
                    let contentAspect = (size.height - p.pageMargin * 2) / (size.width - p.pageMargin * 2)
                    let aspect = CGFloat(img.height) / CGFloat(img.width)
                    if aspect > contentAspect * 1.35 {
                        let ph = Int(CGFloat(img.width) * contentAspect)
                        for c in Paginator.cuts(for: img, pageHeight: ph) {
                            if let piece = Pixels.crop(img, top: c.top, height: c.height) { out.append(.image(piece, scale: scale)) }
                        }
                        continue
                    }
                }
                out.append(.image(img, scale: scale))
            }
        }
        return out
    }

    /// same idea but flattened to pictures, for PNG and DOCX
    static func images(from urls: [URL]) -> [CGImage] {
        pages(from: urls).compactMap { src in
            switch src {
            case .image(let img, _): return img
            case .pdfPage(let pg): return render(pg)
            }
        }
    }

    static func render(_ page: CGPDFPage, scale: CGFloat = 2) -> CGImage? {
        let box = page.getBoxRect(.mediaBox)
        let w = Int(box.width * scale), h = Int(box.height * scale)
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.scaleBy(x: scale, y: scale)
        ctx.translateBy(x: -box.minX, y: -box.minY)
        ctx.drawPDFPage(page)
        return ctx.makeImage()
    }

    static func loadImage(_ url: URL) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    /// retina screenshots are 2x; guess from the width
    static func imageScale(_ img: CGImage) -> CGFloat { img.width > 1600 ? 2 : 1 }

    /// a picture of everything stacked, for "save as PNG" on a pile of files
    static func tallImage(from urls: [URL]) -> CGImage? { stackScaled(images(from: urls)) }

    /// stacks pictures, scaling them all to the widest one
    static func stackScaled(_ imgs: [CGImage]) -> CGImage? {
        guard let maxW = imgs.map(\.width).max(), maxW > 0 else { return nil }
        let scaled: [CGImage] = imgs.compactMap { img in
            if img.width == maxW { return img }
            let h = Int(CGFloat(img.height) * CGFloat(maxW) / CGFloat(img.width))
            guard let ctx = CGContext(data: nil, width: maxW, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
            ctx.interpolationQuality = .high
            ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: maxW, height: h))
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: maxW, height: h))
            return ctx.makeImage()
        }
        return Pixels.stack(scaled)
    }

    /// "name.ext", or "name 2.ext" etc if that's taken
    static func freeURL(_ dir: URL, _ name: String, _ ext: String) -> URL {
        var u = dir.appendingPathComponent("\(name).\(ext)")
        var n = 2
        while FileManager.default.fileExists(atPath: u.path) { u = dir.appendingPathComponent("\(name) \(n).\(ext)"); n += 1 }
        return u
    }

    static var stamp: String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        return f.string(from: Date())
    }
}
