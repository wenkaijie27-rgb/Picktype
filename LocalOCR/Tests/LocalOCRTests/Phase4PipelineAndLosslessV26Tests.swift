import Foundation
import Testing
@testable import LocalOCRCore

@Suite("v2.6.0 Phase 4: Adaptive 3-Branch Pipeline, Lossless Upgrades & Quality Report")
struct Phase4PipelineAndLosslessV26Tests {
    @MainActor
    @Test("Adaptive document pipeline switches cleanly across PDF (7), TXT (5), and Structured (4)")
    func adaptiveDocumentBlueprints() {
        #expect(DocumentSourceKind.infer(fromExtension: "PDF") == .pdf)
        #expect(DocumentSourceKind.infer(fromExtension: "txt") == .plainText)
        #expect(DocumentSourceKind.infer(fromExtension: "docx") == .structured)
        #expect(DocumentSourceKind.infer(from: [URL(fileURLWithPath: "/tmp/book.txt")]) == .plainText)

        let settings = AppSettings()
        let opts = DocumentConversionOptions()

        let pdfBP = PipelineBlueprintFactory.documentConvert(
            settings: settings, options: opts, isLite: false, pandocReady: true, typstReady: false, sourceKind: .pdf
        )
        #expect(pdfBP.nodes.map(\.id) == [.docInspect, .docExtract, .docClean, .docStructure, .docPolish, .docTranslate, .docExport])

        let txtBP = PipelineBlueprintFactory.documentConvert(
            settings: settings, options: opts, isLite: true, pandocReady: true, typstReady: false, sourceKind: .plainText
        )
        #expect(txtBP.nodes.map(\.id) == [.docParse, .docClean, .docStructure, .docTranslate, .docExport])

        let structBP = PipelineBlueprintFactory.documentConvert(
            settings: settings, options: opts, isLite: false, pandocReady: true, typstReady: false, sourceKind: .structured
        )
        #expect(structBP.nodes.map(\.id) == [.docParse, .docPolish, .docTranslate, .docExport])
    }

    @Test("Full YAML frontmatter and Obsidian wiki image resolution preserve code blocks")
    func yamlAndObsidianImages() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("picktype_v26_p4_md_\(UUID().uuidString)", isDirectory: true)
        let att = tmp.appendingPathComponent("attachments", isDirectory: true)
        try FileManager.default.createDirectory(at: att, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let imgURL = att.appendingPathComponent("my diagram.png")
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: imgURL)

        let md = """
        ---
        title: "Deep Notes"
        author: Ada
        lang: en
        subtitle: "Part One"
        date: 2027-01-01
        cover: "attachments/my diagram.png"
        ---

        Intro text.

        ![[my diagram.png|400x300]]

        ![[my diagram.png|Architecture]]

        ```markdown
        ![[my diagram.png|IgnoreInsideCode]]
        ```
        """
        let fm = PlainTextBookStructurer.parseYAMLFrontmatterFull(md)
        #expect(fm.title == "Deep Notes")
        #expect(fm.author == "Ada")
        #expect(fm.subtitle == "Part One")
        #expect(fm.date == "2027-01-01")
        #expect(fm.cover == "attachments/my diagram.png")

        let resolved = DocumentMarkdownCleanup.resolveObsidianWikiImages(fm.body, sourceDir: tmp)
        #expect(resolved.resolvedCount == 2)
        #expect(resolved.markdown.contains("![](attachments/my%20diagram.png)"))
        #expect(resolved.markdown.contains("![Architecture](attachments/my%20diagram.png)"))
        #expect(resolved.markdown.contains("![[my diagram.png|IgnoreInsideCode]]"))
    }

    @Test("HTML lazy image promotion and SSRF URL guard block private/loopback addresses")
    func htmlLazyAndSSRFGuard() {
        let html = #"<p><img src="data:image/gif;base64,R0lGODlh" data-src="https://example.com/a.jpg" alt="A"><img data-original="https://example.com/b.png"></p>"#
        let promoted = DocumentMarkdownCleanup.promoteLazyHTMLImageSources(html)
        #expect(promoted.contains(#"src="https://example.com/a.jpg""#))
        #expect(promoted.contains(#"src="https://example.com/b.png""#))

        #expect(DocumentMarkdownCleanup.isSafeRemoteImageURL(URL(string: "https://example.com/photo.jpg")!) == true)
        #expect(DocumentMarkdownCleanup.isSafeRemoteImageURL(URL(string: "http://127.0.0.1/secret.png")!) == false)
        #expect(DocumentMarkdownCleanup.isSafeRemoteImageURL(URL(string: "http://localhost:8080/a.png")!) == false)
        #expect(DocumentMarkdownCleanup.isSafeRemoteImageURL(URL(string: "http://192.168.1.5/a.png")!) == false)
        #expect(DocumentMarkdownCleanup.isSafeRemoteImageURL(URL(string: "http://10.0.0.1/a.png")!) == false)
        #expect(DocumentMarkdownCleanup.isSafeRemoteImageURL(URL(string: "http://172.16.4.2/a.png")!) == false)
        #expect(DocumentMarkdownCleanup.isSafeRemoteImageURL(URL(string: "http://169.254.169.254/latest")!) == false)
        #expect(DocumentMarkdownCleanup.isSafeRemoteImageURL(URL(string: "file:///etc/passwd")!) == false)
    }

    @Test("DOCX bold heading normalization promotes headings and keeps footnotes intact")
    func docxBoldHeadingsAndFootnotes() {
        let md = """
        **第一章 导论**

        正文内容带有脚注引用[^1]。

        **1.1 研究背景**

        **这是一个很普通的加粗完整句子，不应该变成标题。**

        [^1]: 这是脚注说明。
        """
        let res = DocumentMarkdownCleanup.normalizeDocxBoldHeadings(md)
        #expect(res.promotedCount == 2)
        #expect(res.markdown.contains("# 第一章 导论"))
        #expect(res.markdown.contains("## 1.1 研究背景"))
        #expect(res.markdown.contains("**这是一个很普通的加粗完整句子，不应该变成标题。**"))
        #expect(res.markdown.contains("[^1]"))
        #expect(res.markdown.contains("[^1]: 这是脚注说明。"))
    }

    @Test("Figure captions translate cleanly in translatedOnly and bilingual modes while skipping empty alt")
    func figureCaptionTranslation() {
        let md = "![Figure 1: Revenue](media/r.jpg)\n\n![](media/empty.jpg)\n\nBody paragraph."
        let blocks = DocumentMarkdownPipeline.splitTranslatableBlocks(md, translateFigureCaptions: true)
        #expect(blocks.filter { $0.kind == .figure }.count == 1)
        #expect(blocks.filter { $0.kind == .mediaOrTable }.count == 1)

        let figIdx = blocks.firstIndex { $0.kind == .figure }!
        let tr = [figIdx: "图 1：营收"]
        let mono = DocumentMarkdownPipeline.assembleTranslated(blocks: blocks, translations: tr, mode: .translatedOnly)
        #expect(mono.contains("![图 1：营收](media/r.jpg)"))
        #expect(mono.contains("![](media/empty.jpg)"))

        let bi = DocumentMarkdownPipeline.assembleTranslated(blocks: blocks, translations: tr, mode: .bilingual)
        #expect(bi.contains("![Figure 1: Revenue / 图 1：营收](media/r.jpg)"))
    }

    @Test("L2 dirty-paragraph selector flags noisy blocks and keeps clean prose untouched")
    func l2DirtyParagraphSelection() {
        let clean = "This is a clean paragraph from a native PDF document with proper punctuation and zero recognition noise."
        let noisyDigits = "Th1s p0orly scann~d paragra|ph has s0me clear OCR n01se tokens inside normal words."
        let brokenPipes = "Name | Age | City | Notes from a malformed table line"
        let wrapped = "This paragraph breaks\nright in the middle\nof a long sentence\nwithout proper endings."
        let blocks = [
            MarkdownBlock(kind: .prose, text: clean),
            MarkdownBlock(kind: .prose, text: noisyDigits),
            MarkdownBlock(kind: .prose, text: brokenPipes),
            MarkdownBlock(kind: .prose, text: wrapped),
            MarkdownBlock(kind: .fencedCode, text: "let x = 1\n// noisy|code|here"),
        ]
        let dirty = OCRTextRepairService.selectDirtyBlockIndices(in: blocks)
        #expect(dirty == [1, 2, 3])
    }

    @Test("DocumentConversionQualityReport formats compact badges and notable flag")
    func qualityReportBadge() {
        let empty = DocumentConversionQualityReport()
        #expect(empty.hasNotableDetails == false)

        let filled = DocumentConversionQualityReport(
            detectedEncoding: "UTF-8",
            headersRemoved: 12,
            ocrWordsRepaired: 45,
            imagesExtracted: 4,
            chaptersDetected: 18
        )
        #expect(filled.hasNotableDetails == true)
        let zhBadge = filled.compactBadgeText(.zhHans)
        let enBadge = filled.compactBadgeText(.en)
        #expect(zhBadge == "18 章 · 4 图")
        #expect(enBadge == "18 ch · 4 img")
        #expect(zhBadge.count <= 24)
        #expect(enBadge.count <= 24)
    }
}
