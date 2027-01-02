import AppKit
import Foundation
import Testing
@testable import LocalOCRCore

@Suite("v2.5.0 Phase 4 · Pipeline UI, Hover Bridge, HotKeys, Telemetry & ResizablePopupPanel")
@MainActor
struct Phase4UIAndLiteV25Tests {
    // MARK: - 1. All Blueprint Nodes Action Hints & Toggleability

    @Test("All 6 pipeline blueprints declare honest actionHint and canDirectToggle flags")
    func blueprintActionHintsAndToggleability() {
        let settings = AppSettings()
        let subBP = PipelineBlueprintFactory.subtitles(
            settings: settings, ffmpegReady: true, whisperReady: true, lexiconCount: 3, lang: .zhHans
        )
        let batchBP = PipelineBlueprintFactory.batchOCR(
            settings: settings, mode: .comicTranslate, mlxReady: true, lexiconCount: 2, lang: .zhHans
        )
        let docBP = PipelineBlueprintFactory.documentConvert(
            settings: settings, options: DocumentConversionOptions(), isLite: false,
            pandocReady: true, typstReady: true, sourceKind: .structured, lang: .zhHans
        )
        let docPdfBP = PipelineBlueprintFactory.documentConvert(
            settings: settings, options: DocumentConversionOptions(), isLite: false,
            pandocReady: true, typstReady: true, sourceKind: .pdf, lang: .zhHans
        )
        let mediaReadyBP = PipelineBlueprintFactory.mediaConvert(
            options: MediaConversionOptions(), ffmpegReady: true, hwAccelReady: true, lang: .zhHans
        )
        let mediaMissingBP = PipelineBlueprintFactory.mediaConvert(
            options: MediaConversionOptions(), ffmpegReady: false, hwAccelReady: false, lang: .zhHans
        )
        let shotBP = PipelineBlueprintFactory.screenshotOCR(
            settings: settings, isLite: false, mlxReady: true, lang: .zhHans
        )
        let lexBP = PipelineBlueprintFactory.lexiconLayers(
            sessionTermCount: 2, learnedCount: 4, pinnedCount: 1, domainCount: 10,
            budgetUsed: 40, budgetLimit: 180, postCorrectEnabled: true, lang: .zhHans
        )

        let allNodes = subBP.nodes + batchBP.nodes + docBP.nodes + docPdfBP.nodes + mediaReadyBP.nodes + shotBP.nodes + lexBP.nodes
        let nodeByID = Dictionary(allNodes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        // Every stage enum case should exist across the 6 full blueprints.
        #expect(nodeByID.count == PipelineStageID.allCases.count)

        // Media probe is read-only when FFmpeg is ready, and jumpBelow when missing.
        #expect(nodeByID[.mediaProbe]?.actionHint == .readOnly)
        #expect(mediaMissingBP.nodes.first(where: { $0.id == .mediaProbe })?.actionHint == .jumpBelow)

        // Settings-routed stages
        #expect(nodeByID[.batchLayout]?.actionHint == .openSettings)
        #expect(nodeByID[.subVAD]?.actionHint == .openSettings)
        #expect(nodeByID[.shotFreeze]?.actionHint == .openSettings)
        #expect(nodeByID[.subPhoneticFix]?.actionHint == .openSettings)

        // Lexicon count-driven layers cannot be directly toggled off from the strip
        for id: PipelineStageID in [.lexSessionTerms, .lexLearned, .lexPinned, .lexDomainPacks] {
            #expect(nodeByID[id]?.canDirectToggle == false)
        }
        // Budget gate is read-only
        #expect(nodeByID[.lexBudgetGate]?.actionHint == .readOnly)
        #expect(nodeByID[.lexBudgetGate]?.canDirectToggle == false)
        // Post-correct toggle remains directly toggleable
        #expect(nodeByID[.lexPostCorrect]?.canDirectToggle == true)
    }

    // MARK: - 2. 240ms Hover Bridge

    @Test("PipelineStripUIState keeps hover alive across the 240ms node-to-popup bridge")
    func hoverBridgeKeepsPopupOpen() async {
        let state = PipelineStripUIState()
        state.handleHover(.mediaTranscode, inside: true)
        for _ in 0..<40 where state.hoveredNodeID != .mediaTranscode {
            try? await Task.sleep(for: .milliseconds(25))
        }
        #expect(state.hoveredNodeID == .mediaTranscode)

        // Pointer leaves the node card and enters the popup within the 240ms grace window.
        state.handleHover(.mediaTranscode, inside: false)
        try? await Task.sleep(for: .milliseconds(60))
        state.handlePopupHover(.mediaTranscode, inside: true)
        try? await Task.sleep(for: .milliseconds(280))
        #expect(state.hoveredNodeID == .mediaTranscode)

        // Leaving the popup clears hoveredNodeID after the grace delay.
        state.handlePopupHover(.mediaTranscode, inside: false)
        for _ in 0..<40 where state.hoveredNodeID != nil {
            try? await Task.sleep(for: .milliseconds(25))
        }
        #expect(state.hoveredNodeID == nil)

        // Switching directly between nodes is immediate.
        state.handleHover(.mediaTrim, inside: true)
        for _ in 0..<40 where state.hoveredNodeID != .mediaTrim {
            try? await Task.sleep(for: .milliseconds(25))
        }
        #expect(state.hoveredNodeID == .mediaTrim)
        state.handleHover(.mediaMux, inside: true)
        #expect(state.hoveredNodeID == .mediaMux)

        state.clearHover()
        #expect(state.hoveredNodeID == nil)
    }

    // MARK: - 3. HotKey Suspend / Resume

    @Test("HotKeyManager suspend/resume retains bindings and conflict checks")
    func hotKeySuspendAndResume() {
        var registerCount = 0
        var unregisterCount = 0
        let fakeSystem = HotKeySystem(
            register: { _, id in
                registerCount += 1
                let ptr = UnsafeMutablePointer<Int>.allocate(capacity: 1)
                ptr.pointee = Int(id.id)
                return OpaquePointer(ptr)
            },
            unregister: { ref in
                unregisterCount += 1
                UnsafeMutablePointer<Int>(ref).deallocate()
            }
        )
        let manager = HotKeyManager(system: fakeSystem)
        defer { manager.unregister() }

        let ocrBinding = HotKeyBinding.from(preset: .cmdShift2)
        let pickerBinding = HotKeyBinding.defaultColorPicker
        let okOCR = manager.register(action: .screenshotOCR, binding: ocrBinding, onTrigger: {})
        let okPicker = manager.register(action: .colorPicker, binding: pickerBinding, onTrigger: {})
        #expect(okOCR)
        #expect(okPicker)
        #expect(registerCount == 2)

        manager.suspendCarbonHotKeys()
        #expect(unregisterCount == 2)
        // Retained for menu labels and conflict checks
        #expect(manager.binding(for: .screenshotOCR) == ocrBinding)
        #expect(manager.binding(for: .colorPicker) == pickerBinding)
        // Registering another action with pickerBinding while suspended still detects conflict
        let okConflict = manager.register(action: .scrollCapture, binding: pickerBinding, onTrigger: {})
        #expect(!okConflict)

        // Idempotent second suspend
        manager.suspendCarbonHotKeys()
        #expect(unregisterCount == 2)

        manager.resumeCarbonHotKeys()
        #expect(registerCount == 4)
        #expect(manager.binding(for: .screenshotOCR) == ocrBinding)
        #expect(manager.binding(for: .colorPicker) == pickerBinding)
    }

    // MARK: - 4. Telemetry Non-Stuck State Transitions

    @Test("PipelineTelemetryStore clears isRunning on fail, reset, and fallback finish")
    func telemetryNonStuckStates() {
        let store = PipelineTelemetryStore()
        let settings = AppSettings()
        let bp = PipelineBlueprintFactory.screenshotOCR(
            settings: settings, isLite: true, mlxReady: false, lang: .zhHans
        )

        // Failure clears isRunning
        store.beginRun(.screenshotOCR, blueprint: bp, inputCount: 1)
        #expect(store.snapshot(for: .screenshotOCR).isRunning == true)
        store.enterStage(.screenshotOCR, stage: .shotVision, blueprint: bp, progress: 0.4, detail: "Vision")
        store.failStage(.screenshotOCR, stage: .shotVision, message: "boom")
        #expect(store.snapshot(for: .screenshotOCR).isRunning == false)
        if case .failed = store.snapshot(for: .screenshotOCR).nodeStates[.shotVision] {
            // expected
        } else {
            Issue.record("Expected .failed state on shotVision")
        }

        // Reset clears everything
        store.reset(.screenshotOCR)
        #expect(store.snapshot(for: .screenshotOCR).isRunning == false)

        // Fallback preserved across finishRun while isRunning becomes false
        store.beginRun(.screenshotOCR, blueprint: bp, inputCount: 1)
        store.enterStage(.screenshotOCR, stage: .shotVision, blueprint: bp, progress: 0.5, detail: "Vision")
        store.markFallback(.screenshotOCR, stage: .shotVision, reason: "MLX unavailable")
        store.finishRun(.screenshotOCR, blueprint: bp, outputCount: 1)
        let finished = store.snapshot(for: .screenshotOCR)
        #expect(finished.isRunning == false)
        if case .fallback(let reason) = finished.nodeStates[.shotVision] {
            #expect(reason == "MLX unavailable")
        } else {
            Issue.record("Expected .fallback state to survive finishRun")
        }
    }

    // MARK: - 5. ResizablePopupPanel Clamping

    @Test("ResizablePopupPanel.clampResizedFrame keeps right edge pinned on left-edge clamp")
    func popupPanelLeftEdgeClamp() {
        let screenVisible = NSRect(x: 100, y: 50, width: 1200, height: 800)
        let startFrame = NSRect(x: 200, y: 200, width: 380, height: 500)
        // User drags left edge past screenVisible.minX
        let rawFrame = NSRect(x: 40, y: 200, width: 540, height: 500)

        let clamped = ResizablePopupPanel.clampResizedFrame(
            rawFrame,
            startFrame: startFrame,
            edge: .left,
            screenVisible: screenVisible,
            minSize: NSSize(width: 280, height: 300),
            maxSize: NSSize(width: 700, height: 780)
        )

        #expect(clamped.origin.x == screenVisible.minX + 6)
        // Right edge stays pinned to startFrame.maxX (200 + 380 = 580)
        #expect(clamped.maxX == startFrame.maxX)
        #expect(clamped.size.width == startFrame.maxX - (screenVisible.minX + 6))
    }
}
