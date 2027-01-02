import Foundation
import Testing
@testable import LocalOCRCore

struct Phase2TOCEngineV29Tests {
    @Test func headingArtifactCleanupAndMerging() {
        #expect(PDFDocumentInspector.cleanHeadingArtifacts("Paradigms\\(^{*}\\)") == "Paradigms")
        #expect(PDFDocumentInspector.cleanHeadingArtifacts("Paradigms(^{*})") == "Paradigms")
        #expect(PDFDocumentInspector.cleanHeadingArtifacts("Epilogue*") == "Epilogue")
        #expect(PDFDocumentInspector.mergeHeadingTexts("8", "A Company in Trouble") == "8. A Company in Trouble")
        #expect(PDFDocumentInspector.mergeHeadingTexts("10.", "A Real-Life Dynasty") == "10. A Real-Life Dynasty")
        #expect(PDFDocumentInspector.mergeHeadingTexts("Epilogue:", "Looking Ahead") == "Epilogue: Looking Ahead")
        #expect(PDFDocumentInspector.mergeHeadingTexts("第一章", "总论") == "第一章总论")
    }

    @Test func headingCandidateGateRejectsNoiseAndAllowsRealHeadings() {
        #expect(!PDFDocumentInspector.isValidHeadingCandidate("my priority:", fontSize: 13.5, medianFontSize: 10.5))
        #expect(!PDFDocumentInspector.isValidHeadingCandidate("rated ritual.", fontSize: 15.0, medianFontSize: 10.5))
        #expect(!PDFDocumentInspector.isValidHeadingCandidate("可心", fontSize: 16.0, medianFontSize: 10.5, isLatinDominant: true))
        #expect(!PDFDocumentInspector.isValidHeadingCandidate("向心", fontSize: 16.0, medianFontSize: 10.5, isLatinDominant: true))
        #expect(PDFDocumentInspector.isValidHeadingCandidate("A Company in Trouble", fontSize: 24.0, medianFontSize: 10.5))
        #expect(PDFDocumentInspector.isValidHeadingCandidate("Epilogue:", fontSize: 22.0, medianFontSize: 10.5))
        #expect(PDFDocumentInspector.isValidHeadingCandidate("第一章 概论", fontSize: 18.0, medianFontSize: 11.0, isLatinDominant: false))
    }

    @Test func applyReviewedTOCPreservesBodyText() {
        let md = """
        # 8

        # A Company in Trouble

        Opening paragraph stays untouched verbatim.

        ## 可心

        ## my priority:

        Closing paragraph stays untouched verbatim.
        """
        let headings = DocumentMarkdownPipeline.extractMarkdownHeadings(md)
        #expect(headings.count == 4)
        let decisions: [DocumentMarkdownPipeline.TOCDecision] = [
            .init(id: 0, action: "merge_with_next", level: 1, title: "8. A Company in Trouble"),
            .init(id: 2, action: "drop", level: 2, title: "可心"),
            .init(id: 3, action: "drop", level: 2, title: "my priority:"),
        ]
        let out = DocumentMarkdownPipeline.applyReviewedTOC(to: md, headings: headings, decisions: decisions)
        #expect(out.contains("# 8. A Company in Trouble"))
        #expect(!out.contains("可心"))
        #expect(!out.contains("my priority:"))
        #expect(out.contains("Opening paragraph stays untouched verbatim."))
        #expect(out.contains("Closing paragraph stays untouched verbatim."))
    }

    @Test func catalogIncludesUltraLightQwen3Models() {
        #expect(ModelCatalog.entry(id: "mlx-community/Qwen3-0.6B-4bit") != nil)
        #expect(ModelCatalog.entry(id: "mlx-community/Qwen3-1.7B-4bit") != nil)
    }
}
