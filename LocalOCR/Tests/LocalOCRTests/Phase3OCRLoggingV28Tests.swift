import Foundation
import Testing
@testable import LocalOCRCore

@Suite("v2.8.0 Phase 3: Structured OCR Diagnostics & Test Log Isolation")
struct Phase3OCRLoggingV28Tests {
    @Test("DiagnosticSessionStore.shared isolates test logs into temp directory")
    func sharedStoreIsolatesTestLogs() {
        let rootPath = DiagnosticSessionStore.shared.rootURL.path
        #expect(rootPath.contains("picktype-test-logs"))
        #expect(!rootPath.contains("Library/Logs/LocalOCR"))
    }

    @Test("Explicit rootURL on DiagnosticSessionStore still persists events normally")
    func explicitRootURLPersistsEvents() {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pt_v28_diag_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let store = DiagnosticSessionStore(rootURL: tmpDir)
        #expect(store.rootURL.path == tmpDir.path)
        store.record(level: .info, domain: .ocrAndModels, source: "TestOCR", message: "Batch test event")
        let events = store.recentEvents(limit: 10, domain: .ocrAndModels)
        #expect(events.count == 1)
        #expect(events[0].message == "Batch test event")
    }

    @Test("ocrAndModels failure domain lists all core OCR backend & inspector sources")
    func ocrDomainSourceFilesComplete() {
        let fullSources = PicktypeFailureDomain.ocrAndModels.relevantSourceFiles(isLite: false)
        #expect(fullSources.contains("ocr_server.py"))
        #expect(fullSources.contains("ocr_mlx.py"))
        #expect(fullSources.contains("searchable_pdf_builder.py"))
        #expect(fullSources.contains("pdf_converter.py"))
        #expect(fullSources.contains("swift/vision_ocr.swift"))
        #expect(fullSources.contains("LocalOCR/Sources/LocalOCRCore/Batch/BatchOCRManager.swift"))
        #expect(fullSources.contains("LocalOCR/Sources/LocalOCRCore/Tools/PDFDocumentInspector.swift"))

        let liteSources = PicktypeFailureDomain.ocrAndModels.relevantSourceFiles(isLite: true)
        #expect(liteSources.contains("LocalOCR/Sources/LocalOCRCore/Vision/VisionOCREngine.swift"))
        #expect(liteSources.contains("LocalOCR/Sources/LocalOCRCore/Tools/PDFDocumentInspector.swift"))
        #expect(!liteSources.contains("ocr_server.py"))
    }
}
