import CoreGraphics
import CoreText
import Foundation
import PDFKit
import Testing
@testable import LocalOCRCore

@Suite("v2.8.0 Phase 2: Health Score Accuracy, Batch Stats & Multi-Page PDF Routing")
struct Phase2HealthScoreAndRoutingV28Tests {
    @Test("Swift PDFDocumentInspector ignores author initials and standalone bullets")
    func initialsAndBulletsStayClean() throws {
        let tmpURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("pt_v28_bib_\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: tmpURL) }

        var mediaBox = CGRect(x: 0, y: 0, width: 595, height: 842)
        guard let ctx = CGContext(tmpURL as CFURL, mediaBox: &mediaBox, nil) else {
            Issue.record("Failed to create PDF context")
            return
        }
        let font = CTFontCreateWithName("Helvetica" as CFString, 11, nil)
        let lines = [
            "BIBLIOGRAPHY",
            "BUZAN, TONY: Use Both Sides of Your Brain (E. P. Dutton).",
            "CHRISTOPHER, ROBERT C.: The Japanese Mind (Linden Press).",
            "CLARKE, ARTHUR C.: Profiles of the Future (Warner Books).",
            "COHEN, J. BERNARD: Revolution in Science (Harvard Press).",
            "PETERS, THOMAS J., and ROBERT H. WATERMAN, JR.: In Search of Excellence.",
            "PORTER, MICHAEL E.: Competitive Advantage (Free Press).",
            "· Structure",
            "· People",
            "· Process",
            "· Myths",
        ]
        ctx.beginPDFPage(nil)
        for (idx, text) in lines.enumerated() {
            let attr = NSAttributedString(string: text, attributes: [.font: font])
            ctx.textPosition = CGPoint(x: 72, y: 740 - CGFloat(idx * 20))
            CTLineDraw(CTLineCreateWithAttributedString(attr), ctx)
        }
        ctx.endPDFPage()
        ctx.closePDF()

        let report = PDFDocumentInspector.inspectWithSwiftPDFKit(at: tmpURL)
        #expect(report.dirtyPages.isEmpty)
        #expect(report.verdict == .nativeClean)
        #expect(report.healthScore >= 95)
    }

    @Test("BatchSearchablePDFStats.localizedSummary formats health delta, size delta, and guarded count")
    func batchStatsSummaryFormatting() {
        let stats = BatchSearchablePDFStats(
            sourceBytes: 102_167_011,
            outputBytes: 101_711_740,
            pagesUpdated: 477,
            pagesStrippedOldOCR: 475,
            pagesSkippedNative: 0,
            pagesSkippedClean: 0,
            policyUsed: "replace_all_ocr",
            healthScoreBefore: 80,
            healthScoreAfter: 99,
            guardedPagesCount: 2
        )
        let zh = stats.localizedSummary(.zhHans)
        #expect(zh.contains("健康度 80 → 99"))
        #expect(zh.contains("替换旧层 475 页"))
        #expect(zh.contains("保护旧层 2 页"))

        let en = stats.localizedSummary(.en)
        #expect(en.contains("Health 80 → 99"))
        #expect(en.contains("Replaced 475p"))
        #expect(en.contains("Guarded 2p"))
    }

    @MainActor
    @Test("OCRCoordinator routes multi-page PDF drops to Batch OCR instead of single-shot /ocr_local")
    func multiPagePDFRoutesToBatch() throws {
        let tmpURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("pt_v28_multipage_\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: tmpURL) }

        var mediaBox = CGRect(x: 0, y: 0, width: 400, height: 600)
        guard let ctx = CGContext(tmpURL as CFURL, mediaBox: &mediaBox, nil) else {
            Issue.record("Failed to create PDF context")
            return
        }
        for _ in 0..<3 {
            ctx.beginPDFPage(nil)
            ctx.endPDFPage()
        }
        ctx.closePDF()

        let suiteName = "pt.v28.p2.route.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        let manager = MLXServerManager(settings: settings)
        let coordinator = OCRCoordinator(settings: settings, mlxManager: manager)

        var routedURL: URL?
        coordinator.onRouteMultiPagePDFToBatch = { url in
            routedURL = url
        }

        coordinator.processDroppedFile(tmpURL)
        #expect(routedURL?.path == tmpURL.path)
        #expect(coordinator.status == .idle)
    }
}
