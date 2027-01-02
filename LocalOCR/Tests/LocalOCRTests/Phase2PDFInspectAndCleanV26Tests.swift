import CoreGraphics
import Foundation
import PDFKit
import Testing
@testable import LocalOCRCore

@Suite("v2.6.0 Phase 2: PDF Inspection, Coordinate Extraction & L1 OCR Text Repair")
struct Phase2PDFInspectAndCleanV26Tests {
    @Test("OCRTextRepairService fixes split words, digit confusions, and preserves protected tokens & valid pairs")
    func ocrRepairPrecisionAndRecall() {
        let dirty = """
        w hich had a majo r impact eve r since he p ut it there and cam e back.
        Phi ladelphia was busy while cryi11g and sens1t1ve colleagues noticed d1at lhc APPt.E team moved on.
        Also see 01· visit https://example.com/a-b?x=1 and email test@example.com.
        Keep M2, M5, UTF8, MP4, H264, v2.6, COVID-19, 16kHz, and #5D5F79 untouched.
        Valid pairs: a lot to be in to he is she is.
        ```swift
        let raw = "w hich cryi11g lhc"
        ```
        """
        let (fixed, stats) = OCRTextRepairService.repairOCRTextSync(dirty)
        #expect(stats.deSplitCount >= 4)
        #expect(stats.digitFixCount >= 4)
        #expect(fixed.contains("which"))
        #expect(fixed.contains("major"))
        #expect(fixed.contains("ever"))
        #expect(fixed.contains("put"))
        #expect(fixed.contains("came"))
        #expect(fixed.contains("crying"))
        #expect(fixed.contains("sensitive"))
        #expect(fixed.contains("that"))
        #expect(fixed.contains("the"))
        #expect(fixed.contains("APPLE"))
        #expect(fixed.contains("or visit"))
        // Protected tokens, URLs, emails, valid pairs, and code fences must remain intact
        #expect(fixed.contains("https://example.com/a-b?x=1"))
        #expect(fixed.contains("test@example.com"))
        #expect(fixed.contains("M2, M5, UTF8, MP4, H264, v2.6, COVID-19, 16kHz, and #5D5F79"))
        #expect(fixed.contains("a lot to be in to he is she is."))
        #expect(fixed.contains(#"let raw = "w hich cryi11g lhc""#))
    }

    @Test("cleanDoubleSpacedPlainText collapses stray blank lines and removes jittery all-caps headers")
    func doubleSpacedTXTCleaning() {
        let raw = """
        BOOT C A ~1 P

        10

        When the brilliant leader issued that

        challenge, he turned back on

        everything he had built at PepsiCo.

        BOOT CAM P

        11

        The adventure he lived and the lessons

        he learned revealed a new world.

        BOOT CAMP
        """
        let res = OCRTextRepairService.cleanDoubleSpacedPlainText(raw)
        #expect(res.blankLinesCollapsed >= 2)
        #expect(res.headersRemoved >= 2)
        #expect(res.text.contains("issued that challenge"))
        #expect(!res.text.contains("BOOT CAMP"))
        #expect(!res.text.contains("BOOT CAM P"))
    }

    @Test("PDFInspectionReport.compactRangeSummary formats contiguous ranges cleanly")
    func compactRangeFormatting() {
        #expect(PDFInspectionReport.compactRangeSummary([]) == "")
        #expect(PDFInspectionReport.compactRangeSummary([1, 2, 3, 5, 8, 9, 10]) == "1–3, 5, 8–10")
        #expect(PDFInspectionReport.compactRangeSummary([10, 2, 1, 3, 2]) == "1–3, 10")
    }

    @Test("Pure-Swift PDFDocumentInspector inspects, removes fuzzy headers, and supports pageOverrides")
    func swiftPDFInspectAndExtract() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("picktype_v26_p2_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let pdfURL = tmpDir.appendingPathComponent("sample.pdf")
        var mediaBox = CGRect(x: 0, y: 0, width: 595, height: 842)
        guard let ctx = CGContext(pdfURL as CFURL, mediaBox: &mediaBox, nil) else {
            Issue.record("Failed to create synthetic PDF")
            return
        }
        let font = CTFontCreateWithName("Helvetica" as CFString, 11, nil)
        let smallFont = CTFontCreateWithName("Helvetica" as CFString, 9, nil)
        let headers = ["SAMPLE BOOK TITLE", "SAMPLE B00K TITLE", "SAMPLE BOOK TlTLE", "SAMPLE BOOK TITLE"]
        for i in 0..<4 {
            ctx.beginPDFPage(nil)
            drawText(headers[i], x: 220, y: 810, font: smallFont, in: ctx)
            drawText("\(i + 1)", x: 290, y: 24, font: smallFont, in: ctx)
            drawText("Page \(i + 1) body text with clean English words forming a normal paragraph for inspection.", x: 72, y: 680, font: font, in: ctx)
            drawText("Continuing cleanly onto the second line without artificial splits or broken tokens.", x: 72, y: 664, font: font, in: ctx)
            ctx.endPDFPage()
        }
        ctx.closePDF()

        let report = PDFDocumentInspector.inspectWithSwiftPDFKit(at: pdfURL)
        #expect(report.pageCount == 4)
        #expect(report.verdict == .nativeClean)
        #expect(report.healthScore >= 85)

        let extracted = PDFDocumentInspector.extractPDFWithCoordinatesSwift(
            at: pdfURL,
            skipHeadersFooters: true,
            pageOverrides: [2: "CUSTOM OCR OVERRIDE PAGE TWO"]
        )
        #expect(extracted.headersRemoved >= 3)
        #expect(extracted.markdown.contains("CUSTOM OCR OVERRIDE PAGE TWO"))
        #expect(!extracted.markdown.contains("SAMPLE BOOK TITLE"))
    }

    @MainActor
    @Test("AppSettings.docConvertAutoOCRMissingPages persists and round-trips cleanly in SettingsBackupCodec")
    func autoOCRSettingPersistenceAndBackup() throws {
        let suiteName = "picktype.v26.p2.settings.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        #expect(settings.docConvertAutoOCRMissingPages == false)
        settings.docConvertAutoOCRMissingPages = true
        let backup = try settings.exportBackupData(edition: "full", appVersion: "2.6.0", includeGlossariesAndPresets: false)

        let dstSuite = "picktype.v26.p2.settings.dst.\(UUID().uuidString)"
        let dstDefaults = UserDefaults(suiteName: dstSuite)!
        defer { dstDefaults.removePersistentDomain(forName: dstSuite) }
        let dst = AppSettings(defaults: dstDefaults)
        _ = try dst.importBackupData(backup)
        #expect(dst.docConvertAutoOCRMissingPages == true)
    }

    @Test("Read-only Odyssey TXT sample collapses double-spaced blank lines and repairs OCR errors")
    func odysseyTXTSampleReadOnly() throws {
        let url = URL(fileURLWithPath: "/Users/wenkaijie/Downloads/John_Scully_Odyssey_1987.txt")
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        let content = try TextEncodingDetector.readTextFile(at: url).text
        let first200 = content.components(separatedBy: "\n").prefix(200).joined(separator: "\n")
        let cleaned = OCRTextRepairService.cleanDoubleSpacedPlainText(first200)
        #expect(cleaned.blankLinesCollapsed >= 5)
        let repaired = OCRTextRepairService.repairOCRTextSync(cleaned.text)
        #expect(repaired.stats.digitFixCount >= 1)
    }

    private func drawText(_ text: String, x: CGFloat, y: CGFloat, font: CTFont, in ctx: CGContext) {
        let attrs: [NSAttributedString.Key: Any] = [.font: font]
        let attr = NSAttributedString(string: text, attributes: attrs)
        let line = CTLineCreateWithAttributedString(attr)
        ctx.textPosition = CGPoint(x: x, y: y)
        CTLineDraw(line, ctx)
    }
}
