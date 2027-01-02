import Foundation
import Testing
@testable import LocalOCRCore

struct Phase3ClipboardReflowV29Tests {
    @Test func coreMLClassifierLoadsAndIsTiny() throws {
        let modelURL = try #require(LineBreakCoreMLClassifier.findBundledModelURL())
        let fm = FileManager.default
        let enumerator = fm.enumerator(at: modelURL, includingPropertiesForKeys: [.fileSizeKey])
        var totalBytes = 0
        while let fileURL = enumerator?.nextObject() as? URL {
            totalBytes += (try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        }
        #expect(totalBytes > 0)
        #expect(totalBytes < 500_000, "CoreML classifier should stay well under 500 KB, got \(totalBytes) bytes")

        let clf = LineBreakCoreMLClassifier(modelURL: modelURL)
        #expect(clf.isLoaded)
        let pred = clf.predict(LineBreakFeatures(
            prevLen: 28,
            curLen: 64,
            prevLenRatio: 0.44,
            curLenRatio: 1.0,
            prevEndsSentence: 1,
            prevEndsCloseQuote: 0,
            prevEndsHyphen: 0,
            prevEndsColon: 0,
            prevEndsComma: 0,
            curStartsLower: 0,
            curStartsUpper: 1,
            curStartsOpenQuote: 0,
            curStartsList: 0,
            isCJKPair: 0
        ))
        #expect(pred?.decision == "BREAK")
    }

    @Test func reflowPDFTextMergesWrapsRejoinsHyphensAndKeepsBlocks() {
        let sample = """
        The meeting began precisely after Kendall took his seat and
        a black butler in a white jacket arrived with his drink on
        a silver tray for the supermar-
        ket campaign. We achieved a full-
        year victory in 1978.

        Finally, the com-
        pany was number one.
        - Item one stays separate
        - Item two stays separate

        ```swift
        let x = 1
        let y = 2
        ```
        """
        let result = ClipboardPDFReflowService.reflowPDFText(sample)
        #expect(result.mergedBreaks >= 3)
        #expect(result.rejoinedHyphens >= 3)
        #expect(result.text.contains("supermarket campaign."))
        #expect(result.text.contains("full-year victory in 1978."))
        #expect(result.text.contains("company was number one."))
        #expect(result.text.contains("- Item one stays separate\n- Item two stays separate"))
        #expect(result.text.contains("```swift\nlet x = 1\nlet y = 2\n```"))
    }

    @Test @MainActor func settingsHotkeyBackupAndWidgetAlignment() throws {
        let suiteName = "picktype.tests.v29.reflow.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        #expect(settings.clipboardReflowHotKey.displayLabel == "⌥⇧J")
        #expect(PopoverWidgetID.clipboardReflow.isLiteSupported)
        #expect(HotKeyAction.clipboardReflow.title(.zhHans) == "剪贴板去断行")

        let custom = HotKeyBinding(keyCode: 40, carbonModifiers: settings.clipboardReflowHotKey.carbonModifiers)
        settings.clipboardReflowHotKey = custom
        let reloaded = AppSettings(defaults: defaults)
        #expect(reloaded.clipboardReflowHotKey == custom)

        // Backup round-trip + legacy backup compatibility (missing clipboardReflowHotKey keeps current value)
        let data = try settings.exportBackupData(edition: "full", appVersion: "2.9.0")
        let targetSuite = "picktype.tests.v29.reflow.target.\(UUID().uuidString)"
        let targetDefaults = try #require(UserDefaults(suiteName: targetSuite))
        defer { targetDefaults.removePersistentDomain(forName: targetSuite) }
        let target = AppSettings(defaults: targetDefaults)
        _ = try target.importBackupData(data)
        #expect(target.clipboardReflowHotKey == custom)

        var snapshot = settings.makeSnapshot()
        snapshot.clipboardReflowHotKey = nil
        let old = try SettingsBackupCodec.encodeBackup(envelope: .init(appEdition: "full", appVersion: "2.8.0", snapshot: snapshot))
        #expect(!String(decoding: old, as: UTF8.self).contains("clipboardReflowHotKey"))
        _ = try target.importBackupData(old)
        #expect(target.clipboardReflowHotKey == custom)
    }

    @Test func reflowDocumentMarkdownUsesCoreMLAndPreservesStructure() {
        let md = """
        # 1. Boot Camp

        ![Figure 1](media/fig1.jpg)

        "I totally understand," said Gerry. "It's just a friendly thing be-
        tween you and me."
        I flew out to Los Angeles on Saturday, December 18, and quickly
        found a store on Santa Mon-
        ica Boulevard. Computer packaging was fairly mun-
        dane and I bought a few computer maga-
        zines. Driving back, my kids asked why I was so inter-
        ested in computers. There were no elaborate in-
        store displays, partic-
        ularly in this envi-
        ronment.

        ```swift
        let a = 1
        let b = 2
        ```
        """
        let result = ClipboardPDFReflowService.reflowDocumentMarkdown(md, classifier: .shared)
        #expect(result.usedCoreML)
        #expect(result.coremlBoundariesEvaluated > 0)
        #expect(result.mergedBreaks >= 6)
        #expect(result.rejoinedHyphens >= 7)
        #expect(result.markdown.contains("# 1. Boot Camp"))
        #expect(result.markdown.contains("![Figure 1](media/fig1.jpg)"))
        #expect(result.markdown.contains("between you and me."))
        #expect(result.markdown.contains("Santa Monica Boulevard."))
        #expect(result.markdown.contains("fairly mundane"))
        #expect(result.markdown.contains("computer magazines."))
        #expect(result.markdown.contains("so interested in computers."))
        #expect(result.markdown.contains("in-store displays,"))
        #expect(result.markdown.contains("particularly in this environment."))
        #expect(result.markdown.contains("```swift\nlet a = 1\nlet b = 2\n```"))
    }

    @Test func pdfCopyAutoReflowMonitorGuards() {
        let multiLine = "It's a friendly thing be-\ntween you and me."
        #expect(PDFCopyAutoReflowMonitor.shouldAutoReflow(bundleID: "com.apple.Preview", text: multiLine, pasteboardTypes: ["public.utf8-plain-text"]))
        #expect(PDFCopyAutoReflowMonitor.shouldAutoReflow(bundleID: "com.readdle.PDFExpert-Mac", text: multiLine, pasteboardTypes: []))
        #expect(!PDFCopyAutoReflowMonitor.shouldAutoReflow(bundleID: "com.apple.Safari", text: multiLine, pasteboardTypes: []))
        #expect(!PDFCopyAutoReflowMonitor.shouldAutoReflow(bundleID: "com.apple.Preview", text: multiLine, pasteboardTypes: ["org.nspasteboard.ConcealedType"]))
        #expect(!PDFCopyAutoReflowMonitor.shouldAutoReflow(bundleID: "com.apple.Preview", text: "Single line only", pasteboardTypes: []))
        #expect(!PDFCopyAutoReflowMonitor.shouldAutoReflow(bundleID: "com.apple.Preview", text: "```swift\nlet x = 1\n```", pasteboardTypes: []))
        #expect(!PDFCopyAutoReflowMonitor.shouldAutoReflow(bundleID: "com.apple.Preview", text: String(repeating: "a\n", count: 30_000), pasteboardTypes: []))
    }

    @Test @MainActor func pipelineBlueprintTransparencyAndAutoReflowBackup() throws {
        let suiteName = "picktype.tests.v291.bp.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        #expect(settings.autoReflowPDFCopy == true)

        var opts = DocumentConversionOptions()
        opts.outputFormat = .epub
        opts.parseFramework = .auto
        let bp = PipelineBlueprintFactory.documentConvert(
            settings: settings,
            options: opts,
            isLite: false,
            pandocReady: true,
            typstReady: false,
            sourceKind: .pdf,
            lang: .zhHans
        )
        let cleanNode = try #require(bp.nodes.first { $0.id == .docClean })
        #expect(cleanNode.engineLabel.contains("CoreML"))
        for node in bp.nodes {
            #expect(!node.engineLabel.contains("自动选择"))
            #expect(!node.engineLabel.contains("自动中英文"))
        }

        // Backup round-trip for autoReflowPDFCopy
        settings.autoReflowPDFCopy = false
        let data = try settings.exportBackupData(edition: "full", appVersion: "2.9.1")
        let targetSuite = "picktype.tests.v291.bp.target.\(UUID().uuidString)"
        let targetDefaults = try #require(UserDefaults(suiteName: targetSuite))
        defer { targetDefaults.removePersistentDomain(forName: targetSuite) }
        let target = AppSettings(defaults: targetDefaults)
        _ = try target.importBackupData(data)
        #expect(target.autoReflowPDFCopy == false)
    }
}
