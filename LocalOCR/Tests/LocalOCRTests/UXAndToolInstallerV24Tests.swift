import Foundation
import Testing
@testable import LocalOCRCore

@Suite("v2.4.0 UX Linkage, Blocked Feedback & ToolBinaryInstaller")
struct UXAndToolInstallerV24Tests {
    @MainActor
    @Test("All 6 PipelineBlueprints expose live currentSettings and unavailableReason when blocked")
    func blueprintsExposeSettingsAndReasons() {
        let suiteName = "picktype.v24.bp.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)

        // Subtitles missing FFmpeg & Whisper
        let subBP = PipelineBlueprintFactory.subtitles(settings: settings, ffmpegReady: false, whisperReady: false, lexiconCount: 3)
        let extract = subBP.nodes.first { $0.id == .subExtractAudio }!
        #expect(extract.isReady == false)
        #expect(!extract.currentSettings.isEmpty)
        #expect(extract.localizedUnavailableReason(.zhHans) != nil)
        let transcribe = subBP.nodes.first { $0.id == .subTranscribe }!
        #expect(transcribe.localizedUnavailableReason(.en) != nil)

        // Batch OCR missing MLX
        let batchBP = PipelineBlueprintFactory.batchOCR(settings: settings, mlxReady: false, lexiconCount: 2)
        let recognize = batchBP.nodes.first { $0.id == .batchRecognize }!
        #expect(recognize.localizedUnavailableReason(.zhHans) != nil)
        #expect(!recognize.currentSettings.isEmpty)

        // Document convert specialist-MT block on docPolish
        var docOpts = DocumentConversionOptions()
        docOpts.aiPolishLayout = true
        let docBP = PipelineBlueprintFactory.documentConvert(settings: settings, options: docOpts, isLite: false, pandocReady: false, typstReady: false)
        let polish = docBP.nodes.first { $0.id == .docPolish }!
        #expect(polish.isReady == false)
        #expect(polish.isEnabled == false)
        #expect(polish.localizedUnavailableReason(.zhHans)?.contains("Qwen3") == true)
        #expect(!docBP.nodes.first { $0.id == .docParse }!.currentSettings.isEmpty)

        // Media convert missing FFmpeg
        var mediaOpts = MediaConversionOptions()
        mediaOpts.voiceDenoise = true
        mediaOpts.loudnessNormalize = true
        let mediaBP = PipelineBlueprintFactory.mediaConvert(options: mediaOpts, ffmpegReady: false, hwAccelReady: false, lang: .zhHans)
        let probe = mediaBP.nodes.first { $0.id == .mediaProbe }!
        #expect(probe.isReady == false)
        #expect(probe.localizedUnavailableReason(.zhHans) != nil)
        let transcode = mediaBP.nodes.first { $0.id == .mediaTranscode }!
        #expect(transcode.currentSettings.contains { $0.value.contains("降噪") })

        // Screenshot OCR & Lexicon 6-layer
        let shotBP = PipelineBlueprintFactory.screenshotOCR(settings: settings, isLite: false, mlxReady: true)
        #expect(shotBP.nodes.allSatisfy { !$0.currentSettings.isEmpty })

        let lexBP = PipelineBlueprintFactory.lexiconLayers(
            sessionTermCount: 2, learnedCount: 1, pinnedCount: 0, domainCount: 10,
            budgetUsed: 40, budgetLimit: 200, postCorrectEnabled: true, lang: .zhHans
        )
        #expect(lexBP.nodes.first { $0.id == .lexBudgetGate }!.currentSettings.first?.value == "40 / 200")
    }

    @MainActor
    @Test("PipelineStripUIState.triggerBlockedShake records warning notice, action label, and clears cleanly")
    func blockedShakeNoticeLifecycle() {
        let ui = PipelineStripUIState()
        ui.triggerBlockedShake(
            .docPolish,
            message: "需要通用模型",
            actionLabel: "前往设置…",
            actionID: "openPolishSettings"
        )
        #expect(ui.shakingNodeID == .docPolish)
        #expect(ui.lockNoticeMessage == "需要通用模型")
        #expect(ui.lockNoticeIsWarning == true)
        #expect(ui.lockNoticeActionLabel == "前往设置…")
        #expect(ui.lockNoticeActionID == "openPolishSettings")
        #expect(ui.shakePhase == 1)

        ui.clearNotice()
        #expect(ui.lockNoticeMessage == nil)
        #expect(ui.lockNoticeIsWarning == false)
        #expect(ui.lockNoticeActionLabel == nil)
        #expect(ui.lockNoticeActionID == nil)
    }

    @Test("ToolBinaryInstaller pure parsers match Evermeet, Pandoc, Typst, and fallback GitHub URLs")
    func toolInstallerParsers() {
        let evermeetJSON = """
        {"name":"ffmpeg","version":"9.1","download":{"zip":{"url":"https://evermeet.cx/ffmpeg/ffmpeg-9.1.zip"}}}
        """.data(using: .utf8)!
        let parsed = ToolBinaryInstaller.parseEvermeetReleaseZipURL(from: evermeetJSON)
        #expect(parsed?.version == "9.1")
        #expect(parsed?.url.absoluteString == "https://evermeet.cx/ffmpeg/ffmpeg-9.1.zip")

        let pandocAssets: [[String: Any]] = [
            ["name": "pandoc-3.15-arm64-macOS.zip", "browser_download_url": "https://example.com/pandoc-arm64.zip"],
            ["name": "pandoc-3.15-x86_64-macOS.zip", "browser_download_url": "https://example.com/pandoc-x64.zip"],
        ]
        #expect(ToolBinaryInstaller.selectGitHubAssetURL(assets: pandocAssets, tool: .pandoc, arch: .arm64)?.lastPathComponent == "pandoc-arm64.zip")
        #expect(ToolBinaryInstaller.selectGitHubAssetURL(assets: pandocAssets, tool: .pandoc, arch: .x86_64)?.lastPathComponent == "pandoc-x64.zip")

        let typstAssets: [[String: Any]] = [
            ["name": "typst-aarch64-apple-darwin.tar.xz", "browser_download_url": "https://example.com/typst-arm64.tar.xz"],
            ["name": "typst-x86_64-apple-darwin.tar.xz", "browser_download_url": "https://example.com/typst-x64.tar.xz"],
        ]
        #expect(ToolBinaryInstaller.selectGitHubAssetURL(assets: typstAssets, tool: .typst, arch: .arm64)?.lastPathComponent == "typst-arm64.tar.xz")
        #expect(ToolBinaryInstaller.selectGitHubAssetURL(assets: typstAssets, tool: .typst, arch: .x86_64)?.lastPathComponent == "typst-x64.tar.xz")

        let ffmpegAssets: [[String: Any]] = [
            ["name": "ffmpeg-macos-arm64.tar.gz", "browser_download_url": "https://example.com/ff-arm64.tar.gz"],
            ["name": "ffmpeg-macos-x64.tar.gz", "browser_download_url": "https://example.com/ff-x64.tar.gz"],
        ]
        #expect(ToolBinaryInstaller.selectGitHubAssetURL(assets: ffmpegAssets, tool: .ffmpeg, arch: .x86_64)?.lastPathComponent == "ff-x64.tar.gz")
        #expect(ToolBinaryInstaller.selectGitHubAssetURL(assets: ffmpegAssets, tool: .ffmpeg, arch: .arm64)?.lastPathComponent == "ff-arm64.tar.gz")

        #expect(ToolBinaryInstaller.fallbackDirectURL(for: .pandoc, arch: .x86_64, tag: "3.15")?.absoluteString == "https://github.com/jgm/pandoc/releases/download/3.15/pandoc-3.15-x86_64-macOS.zip")
        #expect(ToolBinaryInstaller.fallbackDirectURL(for: .typst, arch: .arm64, tag: "v0.15.1")?.absoluteString == "https://github.com/typst/typst/releases/download/v0.15.1/typst-aarch64-apple-darwin.tar.xz")
    }

    @Test("LocalModelScanner customToolPath round-trips cleanly and points managedBinDirectoryURL under Picktype/bin")
    func managedBinAndCustomPath() {
        let suiteName = "picktype.v24.bin.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        #expect(LocalModelScanner.managedBinDirectoryURL.path.hasSuffix("/Picktype/bin"))
        #expect(LocalModelScanner.customToolPath(for: "ffmpeg", defaults: defaults) == nil)
        LocalModelScanner.setCustomToolPath("/tmp/custom-ffmpeg", for: "ffmpeg", defaults: defaults)
        #expect(LocalModelScanner.customToolPath(for: "ffmpeg", defaults: defaults) == "/tmp/custom-ffmpeg")
        LocalModelScanner.setCustomToolPath(nil, for: "ffmpeg", defaults: defaults)
        #expect(LocalModelScanner.customToolPath(for: "ffmpeg", defaults: defaults) == nil)
    }

    @MainActor
    @Test("DocumentConverterUIState and MediaConverterUIState resetToDefaults round-trip cleanly")
    func workbenchResetAndRestore() {
        let docUI = DocumentConverterUIState()
        docUI.options.outputFormat = .epub
        docUI.options.epubAuthor = "Tester"
        docUI.excludedChapterLines = [1, 5]
        let docSnap = docUI.resetToDefaults()
        #expect(docUI.options.outputFormat == .pdf)
        #expect(docUI.options.epubAuthor.isEmpty)
        #expect(docUI.excludedChapterLines.isEmpty)
        docUI.restoreSnapshot(docSnap)
        #expect(docUI.options.outputFormat == .epub)
        #expect(docUI.options.epubAuthor == "Tester")
        #expect(docUI.excludedChapterLines == [1, 5])

        let mediaUI = MediaConverterUIState()
        mediaUI.options.container = .mkv
        mediaUI.trimStartText = "00:10"
        let mediaSnap = mediaUI.resetToDefaults()
        #expect(mediaUI.options.container == .mp4)
        #expect(mediaUI.trimStartText.isEmpty)
        mediaUI.restoreSnapshot(mediaSnap)
        #expect(mediaUI.options.container == .mkv)
        #expect(mediaUI.trimStartText == "00:10")
    }
}
