import AppKit
import CoreGraphics
import Foundation
import ImageIO
import PDFKit
import Testing
import UniformTypeIdentifiers
@testable import LocalOCRCore

@Suite("v2.6.0 Phase 3: Native PDF Media Extraction, Caption Binding & EPUB Figures")
struct Phase3ImageAndFigureV26Tests {
    @Test("PDFMediaExtractor extracts embedded figure, filters icons/watermarks, and binds caption")
    func nativeCGPDFImageExtractionAndCaptionBinding() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("picktype_v26_p3_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let pdfURL = tmpDir.appendingPathComponent("figures.pdf")
        let mediaDir = tmpDir.appendingPathComponent("media", isDirectory: true)
        let figImage = try makeSolidCGImage(width: 600, height: 360, r: 0.2, g: 0.4, b: 0.9)
        let logoImage = try makeSolidCGImage(width: 140, height: 140, r: 0.9, g: 0.2, b: 0.2)
        let iconImage = try makeSolidCGImage(width: 48, height: 48, r: 0.2, g: 0.9, b: 0.2)

        var box = CGRect(x: 0, y: 0, width: 595, height: 842)
        guard let ctx = CGContext(pdfURL as CFURL, mediaBox: &box, nil) else {
            Issue.record("Could not create synthetic PDF")
            return
        }
        let bodyFont = CTFontCreateWithName("Helvetica" as CFString, 11, nil)
        let capFont = CTFontCreateWithName("Helvetica" as CFString, 9, nil)

        for p in 1...3 {
            ctx.beginPDFPage(nil)
            ctx.draw(logoImage, in: CGRect(x: 40, y: 760, width: 60, height: 60)) // repeated 3 pages -> watermark
            ctx.draw(iconImage, in: CGRect(x: 40, y: 700, width: 32, height: 32)) // < 96px -> icon
            drawText("Page \(p) body paragraph discussing diagrams cleanly.", x: 72, y: 620, font: bodyFont, in: ctx)
            if p == 2 {
                ctx.draw(figImage, in: CGRect(x: 100, y: 340, width: 380, height: 220))
                drawText("Figure 1: Revenue Chart", x: 180, y: 320, font: capFont, in: ctx)
            }
            ctx.endPDFPage()
        }
        ctx.closePDF()

        let extracted = PDFDocumentInspector.extractPDFWithCoordinatesSwift(
            at: pdfURL,
            skipHeadersFooters: true,
            mediaDir: mediaDir
        )
        let files = (try? FileManager.default.contentsOfDirectory(atPath: mediaDir.path)) ?? []
        #expect(files.contains("p0002_img01.jpg"))
        #expect(extracted.markdown.contains("media/p0002_img01.jpg"))
        #expect(extracted.markdown.contains("Figure 1: Revenue Chart"))
        // Ensure caption is bound inside image alt syntax and not repeated as separate paragraph
        let occurrences = extracted.markdown.components(separatedBy: "Figure 1: Revenue Chart").count - 1
        #expect(occurrences == 1)
    }

    @Test("Plain-text placeholder conversion handles Chinese and English with and without captions")
    func plainTextImagePlaceholders() {
        let md = "Intro\n\n![System Diagram](media/a.jpg)\n\n![](media/b.jpg)\n\nOutro"
        let zh = PDFMediaExtractor.convertMarkdownImagesToPlainTextPlaceholders(md, lang: .zhHans)
        #expect(zh.contains("[插图：System Diagram]"))
        #expect(zh.contains("[插图]"))
        #expect(!zh.contains("media/a.jpg"))

        let en = PDFMediaExtractor.convertMarkdownImagesToPlainTextPlaceholders(md, lang: .en)
        #expect(en.contains("[Figure: System Diagram]"))
        #expect(en.contains("[Figure]"))
    }

    @Test("optimizeMediaDirectory downscales images larger than 1600px in place")
    func optimizeOversizedMedia() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("picktype_v26_p3_opt_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let large = try makeSolidCGImage(width: 2400, height: 1800, r: 0.3, g: 0.5, b: 0.7)
        let dst = tmpDir.appendingPathComponent("big.jpg")
        #expect(PDFMediaExtractor.writeResizedJPEG(large, to: dst, maxEdge: 4000, quality: 0.9))

        let optimized = PDFMediaExtractor.optimizeMediaDirectory(at: tmpDir, maxEdge: 1600)
        #expect(optimized == 1)

        let src = CGImageSourceCreateWithURL(dst as CFURL, nil)!
        let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as! [CFString: Any]
        let w = props[kCGImagePropertyPixelWidth] as! Int
        let h = props[kCGImagePropertyPixelHeight] as! Int
        #expect(max(w, h) <= 1600)
    }

    @Test("DocumentConversionOptions.pdfEmbedFullPagePhotoPlates defaults false and decodes legacy JSON")
    func optionsBackwardCompat() throws {
        let opts = DocumentConversionOptions()
        #expect(opts.pdfEmbedFullPagePhotoPlates == false)

        let data = try JSONEncoder().encode(opts)
        var obj = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        obj.removeValue(forKey: "pdfEmbedFullPagePhotoPlates")
        let legacyData = try JSONSerialization.data(withJSONObject: obj)
        let decoded = try JSONDecoder().decode(DocumentConversionOptions.self, from: legacyData)
        #expect(decoded.pdfEmbedFullPagePhotoPlates == false)
    }

    @Test("Pandoc EPUB3 output embeds figure image and renders semantic <figure><figcaption>")
    func epubSemanticFigureEndToEnd() throws {
        guard let pandocPath = LocalModelScanner.findExecutable("pandoc") else { return }
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("picktype_v26_p3_epub_\(UUID().uuidString)", isDirectory: true)
        let mediaDir = tmpDir.appendingPathComponent("media", isDirectory: true)
        try FileManager.default.createDirectory(at: mediaDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let fig = try makeSolidCGImage(width: 400, height: 240, r: 0.1, g: 0.6, b: 0.8)
        let figURL = mediaDir.appendingPathComponent("fig1.jpg")
        #expect(PDFMediaExtractor.writeResizedJPEG(fig, to: figURL))

        let mdURL = tmpDir.appendingPathComponent("book.md")
        try "# Chapter One\n\nBody paragraph before figure.\n\n![Figure 1: Test Caption](media/fig1.jpg)\n\nParagraph after.\n".write(to: mdURL, atomically: true, encoding: .utf8)

        let epubURL = tmpDir.appendingPathComponent("book.epub")
        var opts = DocumentConversionOptions()
        opts.outputFormat = .epub
        let args = DocumentConverterService.buildPandocArguments(
            inputURL: mdURL,
            outputURL: epubURL,
            options: opts,
            resourceSearchPaths: [tmpDir]
        )
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: pandocPath)
        proc.arguments = args
        try proc.run()
        proc.waitUntilExit()
        #expect(proc.terminationStatus == 0)

        let unzipDir = tmpDir.appendingPathComponent("unzipped", isDirectory: true)
        try FileManager.default.createDirectory(at: unzipDir, withIntermediateDirectories: true)
        let unzip = Process()
        unzip.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        unzip.arguments = ["-q", epubURL.path, "-d", unzipDir.path]
        try unzip.run()
        unzip.waitUntilExit()
        #expect(unzip.terminationStatus == 0)

        var foundImage = false
        var foundFigcaption = false
        if let e = FileManager.default.enumerator(at: unzipDir, includingPropertiesForKeys: nil) {
            for case let file as URL in e {
                if file.pathExtension.lowercased() == "jpg" { foundImage = true }
                if file.pathExtension.lowercased() == "xhtml",
                   let text = try? String(contentsOf: file, encoding: .utf8),
                   text.contains("<figure"),
                   text.range(of: #"<figcaption[^>]*>Figure 1: Test Caption</figcaption>"#, options: .regularExpression) != nil {
                    foundFigcaption = true
                }
            }
        }
        #expect(foundImage == true)
        #expect(foundFigcaption == true)
    }

    private func makeSolidCGImage(width: Int, height: Int, r: CGFloat, g: CGFloat, b: CGFloat) throws -> CGImage {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: 0,
            space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        )!
        ctx.setFillColor(CGColor(red: r, green: g, blue: b, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage()!
    }

    private func drawText(_ text: String, x: CGFloat, y: CGFloat, font: CTFont, in ctx: CGContext) {
        let attr = NSAttributedString(string: text, attributes: [.font: font])
        let line = CTLineCreateWithAttributedString(attr)
        ctx.textPosition = CGPoint(x: x, y: y)
        CTLineDraw(line, ctx)
    }
}
