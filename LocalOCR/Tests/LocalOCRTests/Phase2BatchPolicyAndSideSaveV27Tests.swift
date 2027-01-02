import CoreGraphics
import Foundation
import Testing
@testable import LocalOCRCore

@Suite("v2.7.0 Phase 2 · Batch OCR Policy, Inspection Handoff, Side-Save & --pages CLI")
struct Phase2BatchPolicyAndSideSaveV27Tests {
    @MainActor
    @Test("BatchPDFOCRPolicy defaults to .smartIncremental and round-trips through SettingsBackupCodec")
    func policyDefaultAndBackupRoundTrip() throws {
        let suiteName = "picktype.v27.p2.policy.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        #expect(settings.batchPDFOCRPolicy == .smartIncremental)

        settings.batchPDFOCRPolicy = .replaceAllOCR
        let data = try settings.exportBackupData(
            edition: "full",
            appVersion: "2.7.0",
            includeGlossariesAndPresets: false
        )

        let restoredSuite = suiteName + ".r"
        let restoredDefaults = UserDefaults(suiteName: restoredSuite)!
        defer { restoredDefaults.removePersistentDomain(forName: restoredSuite) }
        let restoredSettings = AppSettings(defaults: restoredDefaults)
        _ = try restoredSettings.importBackupData(data, glossaryStore: nil)
        #expect(restoredSettings.batchPDFOCRPolicy == .replaceAllOCR)

        // Legacy JSON missing batchPDFOCRPolicy must still decode cleanly
        var obj = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        var snap = obj["snapshot"] as! [String: Any]
        snap.removeValue(forKey: "batchPDFOCRPolicy")
        obj["snapshot"] = snap
        let legacyData = try JSONSerialization.data(withJSONObject: obj)
        let legacySuite = suiteName + ".l"
        let legacyDefaults = UserDefaults(suiteName: legacySuite)!
        defer { legacyDefaults.removePersistentDomain(forName: legacySuite) }
        let legacyTarget = AppSettings(defaults: legacyDefaults)
        legacyTarget.batchPDFOCRPolicy = .missingOnly
        _ = try legacyTarget.importBackupData(legacyData, glossaryStore: nil)
        #expect(legacyTarget.batchPDFOCRPolicy == .missingOnly)
    }

    @Test("DocumentConversionOptions.pdfSaveRepairedSearchablePDF defaults false and decodes legacy JSON")
    func sideSaveOptionBackwardCompat() throws {
        let opts = DocumentConversionOptions()
        #expect(opts.pdfSaveRepairedSearchablePDF == false)
        let encoded = try JSONEncoder().encode(opts)
        var obj = try JSONSerialization.jsonObject(with: encoded) as! [String: Any]
        obj.removeValue(forKey: "pdfSaveRepairedSearchablePDF")
        let legacy = try JSONSerialization.data(withJSONObject: obj)
        let decoded = try JSONDecoder().decode(DocumentConversionOptions.self, from: legacy)
        #expect(decoded.pdfSaveRepairedSearchablePDF == false)
    }

    @Test("BatchSearchablePDFStats formats size delta and page counts cleanly")
    func statsLocalizedSummary() {
        let stats = BatchSearchablePDFStats(
            sourceBytes: 97_400_000,
            outputBytes: 96_800_000,
            pagesUpdated: 10,
            pagesStrippedOldOCR: 10,
            pagesSkippedNative: 7,
            pagesSkippedClean: 460,
            policyUsed: "smart_incremental"
        )
        let zh = stats.localizedSummary(.zhHans)
        let en = stats.localizedSummary(.en)
        #expect(zh.contains("替换旧层 10 页"))
        #expect(zh.contains("跳过 467 页"))
        #expect(zh.contains("→"))
        #expect(en.contains("Replaced 10p"))
        #expect(en.contains("Skipped 467p"))
    }

    @MainActor
    @Test("BatchOCRManager.enqueueInspectedPDF switches to document mode and preserves inspection")
    func inspectedPDFHandoff() {
        let suiteName = "picktype.v27.p2.handoff.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        settings.batchWorkbenchMode = .comicTranslate
        settings.batchPDFOCRPolicy = .missingOnly

        let manager = BatchOCRManager(settings: settings, mlxManager: MLXServerManager(settings: settings))
        let pdfURL = URL(fileURLWithPath: "/tmp/sample_handoff.pdf")
        let report = PDFInspectionReport(
            pageCount: 20,
            outlineCount: 0,
            creator: "ScanSnap",
            producer: "Acrobat",
            verdict: .dirtyOCR,
            healthScore: 74,
            avgCharsPerPage: 1200,
            emptyPages: [2],
            dirtyPages: [5, 6],
            photoPlatePages: [],
            embeddedImageCount: 0,
            estimatedCorruptionRate: 0.06
        )
        manager.enqueueInspectedPDF(pdfURL, inspection: report, recommendedPolicy: .smartIncremental)
        #expect(settings.batchWorkbenchMode == .documentOCR)
        #expect(settings.batchPDFOCRPolicy == .smartIncremental)
        #expect(manager.items.count == 1)
        #expect(manager.items[0].pdfInspection?.verdict == .dirtyOCR)
        #expect(manager.items[0].pdfInspection?.dirtyPages == [5, 6])
    }

    @Test("vision-ocr --pages emits only requested pages in ascending order")
    func visionOCRSelectivePagesCLI() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let binURL = repoRoot.appendingPathComponent("bin/vision-ocr")
        guard FileManager.default.isExecutableFile(atPath: binURL.path) else { return }

        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("pt_v27_pages_\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: tmp) }
        var box = CGRect(x: 0, y: 0, width: 595, height: 842)
        guard let ctx = CGContext(tmp as CFURL, mediaBox: &box, nil) else {
            Issue.record("Failed to create PDF")
            return
        }
        for _ in 1...3 {
            ctx.beginPDFPage(nil)
            ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            ctx.fill(box)
            ctx.endPDFPage()
        }
        ctx.closePDF()

        let proc = Process()
        proc.executableURL = binURL
        proc.arguments = [tmp.path, "--stream-pages", "--pages", "1,3"]
        let out = Pipe()
        proc.standardOutput = out
        proc.standardError = FileHandle.nullDevice
        try proc.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        #expect(proc.terminationStatus == 0)

        let text = String(decoding: data, as: UTF8.self)
        let lines = text.split(separator: "\n").filter { $0.hasPrefix("{") }
        let pages: [Int] = lines.compactMap { line in
            guard let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { return nil }
            return obj["page"] as? Int
        }
        #expect(pages == [1, 3])
    }
}
