import Foundation
import Testing
@testable import LocalOCRCore

@Suite("v2.6.0 Phase 1: De-conflated Workbenches & Adaptive Pipelines")
struct Phase1DeconflationV26Tests {
    @MainActor
    @Test("BatchOCR splits cleanly into 5-node Document OCR and 8-node Manga Translation pipelines")
    func batchModePipelineSplit() {
        let suiteName = "picktype.v26.p1.batch.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        #expect(settings.batchWorkbenchMode == .documentOCR)

        let docBP = PipelineBlueprintFactory.batchOCR(settings: settings, mode: .documentOCR, mlxReady: true, lexiconCount: 4)
        #expect(docBP.nodes.count == 5)
        #expect(docBP.nodes.map(\.id) == [.batchIngest, .batchLayout, .batchRecognize, .batchTranslate, .batchExport])
        #expect(!docBP.nodes.contains(where: { $0.id == .batchCropText }))
        #expect(!docBP.nodes.contains(where: { $0.id == .batchInpaint }))
        #expect(!docBP.nodes.contains(where: { $0.id == .batchLexiconTM }))
        #expect(!docBP.nodes.first(where: { $0.id == .batchLayout })!.titleZh.contains("气泡"))

        let comicBP = PipelineBlueprintFactory.batchOCR(settings: settings, mode: .comicTranslate, mlxReady: true, lexiconCount: 4)
        #expect(comicBP.nodes.count == 8)
        #expect(comicBP.nodes.contains(where: { $0.id == .batchCropText }))
        #expect(comicBP.nodes.contains(where: { $0.id == .batchInpaint }))
        #expect(comicBP.nodes.contains(where: { $0.id == .batchLexiconTM }))
        #expect(comicBP.nodes.first(where: { $0.id == .batchLayout })!.titleZh.contains("气泡"))
        #expect(comicBP.nodes.first(where: { $0.id == .batchTranslate })!.isOptional == false)
    }

    @MainActor
    @Test("Document and comic batch export formats are isolated and always keep at least one selection")
    func batchFormatIsolationAndToggle() {
        let suiteName = "picktype.v26.p1.fmt.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        let manager = BatchOCRManager(settings: settings, mlxManager: MLXServerManager(settings: settings))

        #expect(settings.activeBatchFormats(for: .documentOCR) == [.searchablePDF, .markdown])
        #expect(settings.activeBatchFormats(for: .comicTranslate) == [.translatedPDF])

        // Toggling comic format never alters document formats
        manager.toggleFormat(.translatedCBZ)
        #expect(settings.comicBatchFormats == [.translatedPDF, .translatedCBZ])
        #expect(settings.activeBatchFormats(for: .documentOCR) == [.searchablePDF, .markdown])

        manager.toggleFormat(.translatedPDF)
        #expect(settings.comicBatchFormats == [.translatedCBZ])
        // Cannot uncheck the last comic format
        manager.toggleFormat(.translatedCBZ)
        #expect(settings.comicBatchFormats == [.translatedCBZ])

        // Document formats keep at least one selection
        manager.toggleFormat(.markdown)
        #expect(settings.activeBatchFormats(for: .documentOCR) == [.searchablePDF])
        manager.toggleFormat(.searchablePDF)
        #expect(settings.activeBatchFormats(for: .documentOCR) == [.searchablePDF])
    }

    @MainActor
    @Test("Dropping a .cbz archive auto-switches batch workbench to comic mode while .pdf stays in document mode")
    func cbzAutoSwitchesMode() throws {
        let suiteName = "picktype.v26.p1.drop.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("picktype_v26_p1_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let pdfURL = tmpDir.appendingPathComponent("book.pdf")
        let cbzURL = tmpDir.appendingPathComponent("manga.cbz")
        try Data("pdf".utf8).write(to: pdfURL)
        try Data("cbz".utf8).write(to: cbzURL)

        let settings = AppSettings(defaults: defaults)
        let manager = BatchOCRManager(settings: settings, mlxManager: MLXServerManager(settings: settings))

        manager.addInputs([pdfURL])
        #expect(settings.batchWorkbenchMode == .documentOCR)

        manager.addInputs([cbzURL])
        #expect(settings.batchWorkbenchMode == .comicTranslate)
    }

    @MainActor
    @Test("Subtitles pipeline switches to 3-node subtitle-only strip when queue holds only subtitle files")
    func subtitleFilesOnlyPipelineBranch() {
        let suiteName = "picktype.v26.p1.sub.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        let fullBP = PipelineBlueprintFactory.subtitles(settings: settings, ffmpegReady: true, whisperReady: true, lexiconCount: 2, subtitleFilesOnly: false)
        #expect(fullBP.nodes.count == 8)

        let subOnlyBP = PipelineBlueprintFactory.subtitles(settings: settings, ffmpegReady: true, whisperReady: true, lexiconCount: 2, subtitleFilesOnly: true)
        #expect(subOnlyBP.nodes.count == 3)
        #expect(subOnlyBP.nodes.map(\.id) == [.subPhoneticFix, .subLLMProofread, .subTranslate])
    }

    @MainActor
    @Test("Media conversion pipeline adapts titles and icons for audio, animated image, remux and video modes")
    func mediaPipelineFourModes() {
        var audioOpts = MediaConversionOptions()
        audioOpts.container = .mp3
        let audioBP = PipelineBlueprintFactory.mediaConvert(options: audioOpts, ffmpegReady: true, hwAccelReady: true, lang: .zhHans)
        #expect(audioBP.titleZh == "音频转码流水线")
        #expect(audioBP.nodes.first(where: { $0.id == .mediaTranscode })?.systemImage == "waveform")

        var gifOpts = MediaConversionOptions()
        gifOpts.container = .gif
        let gifBP = PipelineBlueprintFactory.mediaConvert(options: gifOpts, ffmpegReady: true, hwAccelReady: true, lang: .zhHans)
        #expect(gifBP.titleZh == "动图生成流水线")
        #expect(gifBP.nodes.first(where: { $0.id == .mediaTranscode })?.systemImage == "photo.stack")

        var remuxOpts = MediaConversionOptions()
        remuxOpts.container = .mkv
        remuxOpts.videoEncoder = .streamCopy
        let remuxBP = PipelineBlueprintFactory.mediaConvert(options: remuxOpts, ffmpegReady: true, hwAccelReady: true, lang: .zhHans)
        #expect(remuxBP.titleZh == "无损换壳流水线")
        #expect(remuxBP.nodes.first(where: { $0.id == .mediaTranscode })?.titleZh.contains("流拷贝") == true)

        var videoOpts = MediaConversionOptions()
        videoOpts.container = .mp4
        videoOpts.videoEncoder = .autoHardware
        let videoBP = PipelineBlueprintFactory.mediaConvert(options: videoOpts, ffmpegReady: true, hwAccelReady: true, lang: .zhHans)
        #expect(videoBP.titleZh == "视频转码流水线")
        #expect(videoBP.nodes.first(where: { $0.id == .mediaTranscode })?.systemImage == "cpu")
    }

    @MainActor
    @Test("SettingsBackupCodec round-trips batchWorkbenchMode & comicBatchFormats and decodes legacy JSON without them")
    func backupCodecRoundTripAndLegacyDecode() throws {
        let suiteName = "picktype.v26.p1.backup.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let source = AppSettings(defaults: defaults)
        source.batchWorkbenchMode = .comicTranslate
        source.comicBatchFormats = [.translatedCBZ]
        let backupData = try source.exportBackupData(edition: "full", appVersion: "2.6.0", includeGlossariesAndPresets: false)

        let targetSuite = "picktype.v26.p1.backup.dst.\(UUID().uuidString)"
        let targetDefaults = UserDefaults(suiteName: targetSuite)!
        defer { targetDefaults.removePersistentDomain(forName: targetSuite) }
        let target = AppSettings(defaults: targetDefaults)
        let _ = try target.importBackupData(backupData, glossaryStore: nil)
        #expect(target.batchWorkbenchMode == .comicTranslate)
        #expect(target.comicBatchFormats == [.translatedCBZ])

        // Strip new optional fields from `snapshot` to simulate a v2.5.0 backup
        var json = try JSONSerialization.jsonObject(with: backupData) as! [String: Any]
        var snapshotDict = json["snapshot"] as! [String: Any]
        snapshotDict.removeValue(forKey: "batchWorkbenchMode")
        snapshotDict.removeValue(forKey: "comicBatchFormats")
        json["snapshot"] = snapshotDict
        let legacyData = try JSONSerialization.data(withJSONObject: json)

        let legacyTargetSuite = "picktype.v26.p1.backup.legacy.\(UUID().uuidString)"
        let legacyDefaults = UserDefaults(suiteName: legacyTargetSuite)!
        defer { legacyDefaults.removePersistentDomain(forName: legacyTargetSuite) }
        let legacyTarget = AppSettings(defaults: legacyDefaults)
        let _ = try legacyTarget.importBackupData(legacyData, glossaryStore: nil)
        #expect(legacyTarget.batchWorkbenchMode == .documentOCR)
        #expect(legacyTarget.comicBatchFormats == [.translatedPDF])
    }
}
