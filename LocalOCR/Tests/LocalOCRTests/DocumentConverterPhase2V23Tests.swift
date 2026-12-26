import AppKit
import CoreText
import Foundation
import PDFKit
import Testing
@testable import LocalOCRCore

@Suite("v2.3.0 Phase 2 · PDF Bookmarks/Headers, DOCX Templates, Cleanup & Smart PDFKit")
struct DocumentConverterPhase2V23Tests {
    @Test("WebKit PDF rendering adds footer page numbers, page-2+ header, and nested PDFOutline bookmarks")
    @MainActor
    func pdfHeadersFootersAndBookmarks() async throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("picktype_pdf_p2_\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }

        let filler = (1...26).map { i in
            "<p>第 \(i) 段：这是一段用于生成多页 PDF 并验证页眉、页码与侧边栏书签定位的中文排版正文内容，保持行距清晰自然。</p>"
        }.joined(separator: "\n")

        let html = """
        <!DOCTYPE html>
        <html lang="zh-Hans">
        <head><meta charset="utf-8"><title>排版测试</title></head>
        <body>
          <h1>第一章 出版级排版</h1>
          \(filler)
          <h2>1.1 书签与页码验证</h2>
          <p>这一段位于第二页或更后，用来确认目录书签能够精准跳转到对应页面。</p>
        </body>
        </html>
        """
        var opt = DocumentConversionOptions()
        opt.outputFormat = .pdf
        opt.pdfIncludeHeaderFooter = true
        opt.pdfGenerateBookmarks = true
        opt.pdfLineSpacing = .relaxed

        let styled = html.replacingOccurrences(of: "</head>", with: "<style>\(DocumentConverterService.buildCSS(options: opt))</style></head>")
        let htmlURL = dir.appendingPathComponent("book.html")
        let pdfURL = dir.appendingPathComponent("book.pdf")
        try styled.write(to: htmlURL, atomically: true, encoding: .utf8)

        try await DocumentConverterService.renderHTMLFileToPDF(
            htmlFileURL: htmlURL,
            readAccessURL: dir,
            outputURL: pdfURL,
            options: opt,
            documentTitle: "雪落之前排版稿"
        )

        let doc = try #require(PDFDocument(url: pdfURL))
        #expect(doc.pageCount >= 2)

        // Verify page numbers rendered as searchable vector text
        let p1Text = doc.page(at: 0)?.string ?? ""
        let p2Text = doc.page(at: 1)?.string ?? ""
        #expect(p1Text.contains("1 / \(doc.pageCount)"))
        #expect(p2Text.contains("2 / \(doc.pageCount)"))
        #expect(p2Text.contains("雪落之前排版稿"))

        // Verify PDFOutline hierarchy
        let outlineRoot = try #require(doc.outlineRoot)
        #expect(outlineRoot.numberOfChildren >= 1)
        let firstChapter = try #require(outlineRoot.child(at: 0))
        #expect(firstChapter.label?.contains("第一章") == true)
        #expect(firstChapter.destination?.page != nil)
        #expect(firstChapter.numberOfChildren >= 1)
        let subSection = try #require(firstChapter.child(at: 0))
        #expect(subSection.label?.contains("1.1") == true)
        #expect(subSection.destination?.page != nil)
    }

    @Test("DocumentDocxTemplateBuilder patches styles.xml for all presets and Pandoc accepts generated reference.docx")
    func docxTemplateBuilder() throws {
        let sampleStyles = """
        <?xml version="1.0" encoding="UTF-8"?>
        <w:styles xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
          <w:docDefaults>
            <w:rPrDefault>
              <w:rPr>
                <w:rFonts w:asciiTheme="minorHAnsi" w:eastAsiaTheme="minorEastAsia" w:hAnsiTheme="minorHAnsi" w:cstheme="minorBidi" />
                <w:sz w:val="24" />
                <w:szCs w:val="24" />
              </w:rPr>
            </w:rPrDefault>
          </w:docDefaults>
          <w:style w:type="table" w:default="1" w:styleId="Table">
            <w:tblPr>
              <w:tblCellMar><w:top w:w="0" w:type="dxa" /></w:tblCellMar>
            </w:tblPr>
          </w:style>
        </w:styles>
        """

        let academic = DocumentDocxTemplateBuilder.patchStylesXML(sampleStyles, preset: .academic, fontSizePt: 12)
        #expect(academic.contains("w:eastAsia=\"Songti SC\""))
        #expect(academic.contains("w:ascii=\"Times New Roman\""))
        #expect(academic.contains("w:sz w:val=\"24\""))
        #expect(academic.contains("w:left w:val=\"none\""))
        #expect(academic.contains("w:styleId=\"SourceCode\""))
        #expect(academic.contains("w:fill=\"F5F5F7\""))

        let notes = DocumentDocxTemplateBuilder.patchStylesXML(sampleStyles, preset: .notes, fontSizePt: 11)
        #expect(notes.contains("w:eastAsia=\"PingFang SC\""))
        #expect(notes.contains("w:sz w:val=\"22\""))

        // Real Pandoc integration when installed
        guard let pandoc = LocalModelScanner.findExecutable("pandoc") else { return }
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("picktype_docx_e2e_\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }

        let refDoc = try #require(DocumentDocxTemplateBuilder.prepareReferenceDocx(
            pandocPath: pandoc,
            preset: .notes,
            fontSizePt: 11,
            cacheDirectory: dir
        ))
        #expect((try fm.attributesOfItem(atPath: refDoc.path)[.size] as? Int ?? 0) > 2000)

        let mdURL = dir.appendingPathComponent("demo.md")
        let docxURL = dir.appendingPathComponent("demo.docx")
        try "# 标题\n\n中文正文与 English 内容。\n\n| A | B |\n|---|---|\n| 1 | 2 |\n\n```swift\nlet x = 1\n```\n".write(to: mdURL, atomically: true, encoding: .utf8)

        var opt = DocumentConversionOptions()
        opt.outputFormat = .docx
        opt.stylePreset = .notes
        let args = DocumentConverterService.buildPandocArguments(inputURL: mdURL, outputURL: docxURL, options: opt, referenceDocURL: refDoc)
        #expect(args.contains("--reference-doc"))

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: pandoc)
        proc.arguments = args
        try proc.run()
        proc.waitUntilExit()
        #expect(proc.terminationStatus == 0)

        // Inspect resulting word/styles.xml
        let unpack = dir.appendingPathComponent("out_unpacked", isDirectory: true)
        try fm.createDirectory(at: unpack, withIntermediateDirectories: true)
        let unzip = Process()
        unzip.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        unzip.arguments = ["-q", docxURL.path, "-d", unpack.path]
        try unzip.run()
        unzip.waitUntilExit()
        #expect(unzip.terminationStatus == 0)

        let outStyles = try String(contentsOf: unpack.appendingPathComponent("word/styles.xml"), encoding: .utf8)
        #expect(outStyles.contains("PingFang SC"))
        #expect(outStyles.contains("SourceCode"))
    }

    @Test("cleanPandocMarkdown removes calibre/fenced-div/span noise while preserving fenced code blocks")
    func markdownCleanupAndArticleExtraction() {
        let dirty = """
        ::: {.calibre1}
        # Chapter One {#ch001 .calibre2}

        <div>
        Here is [clean text]{.calibre3} with trailing attr {.underline} and <a id="p1"></a>anchor.
        </div>
        :::

        ```html
        <div class="keep-me">
        ::: keep inside code
        </div>
        ```



        End paragraph.
        """
        let cleaned = DocumentMarkdownCleanup.cleanPandocMarkdown(dirty)
        #expect(!cleaned.contains("::: {.calibre1}"))
        #expect(!cleaned.contains("{#ch001"))
        #expect(!cleaned.contains("{.calibre3}"))
        #expect(!cleaned.contains("{.underline}"))
        #expect(!cleaned.contains("<a id=\"p1\"></a>"))
        #expect(cleaned.contains("# Chapter One"))
        #expect(cleaned.contains("Here is clean text"))
        #expect(cleaned.contains("<div class=\"keep-me\">"))
        #expect(cleaned.contains("::: keep inside code"))
        #expect(!cleaned.contains("\n\n\n"))

        let articleBody = String(repeating: "This is the main readable article sentence that should be preserved cleanly. ", count: 5)
        let rawHTML = """
        <!DOCTYPE html>
        <html>
        <head><title>Article Title</title><script>alert(1)</script><style>body{color:red}</style></head>
        <body>
          <nav><a href="/">Home Menu Noise</a></nav>
          <article><h1>Real Story</h1><p>\(articleBody)</p></article>
          <aside>Advertisement banner</aside>
          <footer>Copyright footer noise</footer>
        </body>
        </html>
        """
        let extracted = DocumentMarkdownCleanup.extractMainArticleHTML(rawHTML)
        #expect(extracted.contains("Real Story"))
        #expect(extracted.contains("main readable article"))
        #expect(!extracted.contains("alert(1)"))
        #expect(!extracted.contains("Home Menu Noise"))
        #expect(!extracted.contains("Advertisement banner"))
        #expect(!extracted.contains("Copyright footer noise"))
    }

    @Test("PDFKit extraction strips repeated headers/footers and merges cross-page sentences without hard rules")
    func smartPDFKitExtraction() {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("picktype_pdfkit_p2_\(UUID().uuidString)", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }

        let pdfURL = dir.appendingPathComponent("multi.pdf")
        var mediaBox = CGRect(x: 0, y: 0, width: 595, height: 842)
        guard let ctx = CGContext(pdfURL as CFURL, mediaBox: &mediaBox, nil) else {
            Issue.record("Failed to create synthetic PDF")
            return
        }

        let pagesContent: [(header: String, body: String, footer: String)] = [
            ("Picktype Handbook", "This sentence starts on page one and continues smoothly", "1 / 3"),
            ("Picktype Handbook", "onto page two without a hard divider line.", "2 / 3"),
            ("Picktype Handbook", "Final paragraph on page three.", "3 / 3"),
        ]

        let font = NSFont.systemFont(ofSize: 12)
        for p in pagesContent {
            ctx.beginPDFPage(nil)
            drawLine(p.header, at: CGPoint(x: 50, y: 800), font: font, in: ctx)
            drawLine(p.body, at: CGPoint(x: 50, y: 450), font: font, in: ctx)
            drawLine(p.footer, at: CGPoint(x: 280, y: 30), font: font, in: ctx)
            ctx.endPDFPage()
        }
        ctx.closePDF()

        let res = DocumentMarkdownPipeline.extractPDFTextWithPDFKit(at: pdfURL, skipHeadersFooters: true)
        #expect(res.pageCount == 3)
        #expect(!res.markdown.contains("---"))
        #expect(!res.markdown.contains("Picktype Handbook"))
        #expect(!res.markdown.contains("1 / 3"))
        #expect(!res.markdown.contains("2 / 3"))
        #expect(res.markdown.contains("continues smoothly onto page two"))
        #expect(res.markdown.contains("Final paragraph on page three."))
    }

    private func drawLine(_ text: String, at point: CGPoint, font: NSFont, in ctx: CGContext) {
        let attr = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor.black])
        let line = CTLineCreateWithAttributedString(attr)
        ctx.saveGState()
        ctx.textMatrix = .identity
        ctx.textPosition = point
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }
}
