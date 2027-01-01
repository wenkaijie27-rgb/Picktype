import CoreGraphics
import Foundation
import PDFKit
import Testing
@testable import LocalOCRCore

@Suite("v2.5.0 Phase 1 Reliability Tests")
struct Phase1ReliabilityV25Tests {
    // Helper: creates a rich dark-mode search-results-like tall document with distinct rows and a scrollbar on the right.
    private static func makeDarkSearchDocument(width: Int = 520, height: Int = 1800) -> CGImage {
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        // Dark background (#202124)
        ctx.setFillColor(CGColor(red: 0.125, green: 0.129, blue: 0.141, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

        // Distinct non-repeating result cards (different colors, widths, positions)
        var yTop = 24
        var idx = 0
        while yTop < height - 60 {
            let cgY = height - yTop - 44
            // URL pill
            let r = CGFloat(0.25 + Double((idx * 43) % 70) / 100.0)
            let g = CGFloat(0.30 + Double((idx * 29) % 65) / 100.0)
            let b = CGFloat(0.35 + Double((idx * 61) % 60) / 100.0)
            ctx.setFillColor(CGColor(red: r, green: g, blue: b, alpha: 1))
            let titleW = 140 + ((idx * 53) % 210)
            let titleH = 10 + (idx % 3) * 2
            ctx.fill(CGRect(x: 28, y: cgY + 26, width: titleW, height: titleH))

            // Snippet line 1 & 2 (varying indentation/length)
            ctx.setFillColor(CGColor(red: 0.72, green: 0.74, blue: 0.78, alpha: 1))
            ctx.fill(CGRect(x: 28 + (idx % 5) * 6, y: cgY + 12, width: 180 + ((idx * 37) % 190), height: 6))
            ctx.setFillColor(CGColor(red: 0.56, green: 0.58, blue: 0.62, alpha: 1))
            ctx.fill(CGRect(x: 28, y: cgY + 2, width: 110 + ((idx * 71) % 220), height: 5))

            // Thumbnail badge on alternating cards
            if idx % 2 == 0 {
                ctx.setFillColor(CGColor(red: b, green: r, blue: g, alpha: 1))
                ctx.fill(CGRect(x: width - 92, y: cgY + 4, width: 42, height: 34))
            }

            yTop += 68 + (idx % 3) * 14
            idx += 1
        }
        return ctx.makeImage()!
    }

    private static func sliceViewport(
        from doc: CGImage,
        scrollY: Int,
        viewportHeight: Int,
        stickyTop: Int = 0,
        stickyBottom: Int = 0,
        scrollbarY: Int? = nil
    ) -> CGImage {
        let w = doc.width
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(
            data: nil,
            width: w,
            height: viewportHeight,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        let dynH = viewportHeight - stickyTop - stickyBottom
        if let body = doc.cropping(to: CGRect(x: 0, y: scrollY, width: w, height: dynH)) {
            ctx.draw(body, in: CGRect(x: 0, y: stickyBottom, width: w, height: dynH))
        }
        if stickyTop > 0 {
            ctx.setFillColor(CGColor(red: 0.08, green: 0.09, blue: 0.11, alpha: 1))
            ctx.fill(CGRect(x: 0, y: viewportHeight - stickyTop, width: w, height: stickyTop))
            ctx.setFillColor(CGColor(red: 0.90, green: 0.92, blue: 0.95, alpha: 1))
            ctx.fill(CGRect(x: 24, y: viewportHeight - stickyTop + 14, width: 120, height: 12))
        }
        if stickyBottom > 0 {
            ctx.setFillColor(CGColor(red: 0.10, green: 0.11, blue: 0.13, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: stickyBottom))
        }
        // Moving macOS overlay scrollbar on the right edge (should be excluded from matching ROI)
        if let sbY = scrollbarY {
            ctx.setFillColor(CGColor(red: 0.85, green: 0.85, blue: 0.88, alpha: 0.85))
            ctx.fill(CGRect(x: w - 10, y: viewportHeight - sbY - 56, width: 6, height: 56))
        }
        return ctx.makeImage()!
    }

    @Test("ScrollStitchEngine aligns dark-mode frames to <=1px with moving scrollbar and zero drift")
    func darkModeExactAlignmentWithScrollbar() throws {
        let doc = Self.makeDarkSearchDocument(width: 520, height: 1600)
        let vpH = 440
        let engine = ScrollStitchEngine()

        let offsets = [0, 73, 150, 229, 311, 398]
        for (i, y) in offsets.enumerated() {
            let frame = Self.sliceViewport(from: doc, scrollY: y, viewportHeight: vpH, scrollbarY: 20 + i * 35)
            let upd = engine.ingest(frame: frame)
            if i == 0 {
                #expect(upd == .initialized(width: 520, height: vpH))
            } else {
                guard case .appended(let delta, let total, _, _) = upd else {
                    Issue.record("Expected .appended at step \(i) (y=\(y)), got \(upd)")
                    return
                }
                let expectedDelta = y - offsets[i - 1]
                #expect(abs(delta - expectedDelta) <= 1)
                #expect(abs(total - (vpH + y)) <= 2)
            }
        }

        let preview = engine.buildPreviewImage(maxWidth: 320)
        #expect(preview != nil)
        #expect((preview?.width ?? 0) <= 320)
        #expect((preview?.height ?? 0) > 200)
    }

    @Test("ScrollStitchEngine ignores upward scroll / bounce and recovers seamlessly after lost tracking")
    func upwardBounceAndLostTrackingRecovery() throws {
        let doc = Self.makeDarkSearchDocument(width: 520, height: 1800)
        let vpH = 440
        let engine = ScrollStitchEngine()

        let f0 = Self.sliceViewport(from: doc, scrollY: 0, viewportHeight: vpH)
        let f90 = Self.sliceViewport(from: doc, scrollY: 90, viewportHeight: vpH)
        let f45 = Self.sliceViewport(from: doc, scrollY: 45, viewportHeight: vpH)
        let f90b = Self.sliceViewport(from: doc, scrollY: 90, viewportHeight: vpH)
        let f165 = Self.sliceViewport(from: doc, scrollY: 165, viewportHeight: vpH)
        let fJump = Self.sliceViewport(from: doc, scrollY: 900, viewportHeight: vpH) // no overlap -> must pause!
        let fRecover = Self.sliceViewport(from: doc, scrollY: 245, viewportHeight: vpH) // user scrolled back into overlap!

        #expect(engine.ingest(frame: f0) == .initialized(width: 520, height: vpH))
        guard case .appended(_, let hAfter90, _, _) = engine.ingest(frame: f90) else {
            Issue.record("Expected .appended at 90")
            return
        }
        #expect(abs(hAfter90 - (vpH + 90)) <= 1)

        // Scrolling UP and back to frontier must NOT append any duplicates
        #expect(engine.ingest(frame: f45) == .unchanged)
        #expect(engine.currentTotalHeight == hAfter90)
        #expect(engine.ingest(frame: f90b) == .unchanged)
        #expect(engine.currentTotalHeight == hAfter90)

        // Continuing past frontier appends exact net delta only once
        guard case .appended(let d165, let hAfter165, _, _) = engine.ingest(frame: f165) else {
            Issue.record("Expected .appended at 165")
            return
        }
        #expect(abs(d165 - 75) <= 2)
        #expect(abs(hAfter165 - (vpH + 165)) <= 2)

        // Large jump with zero overlap must pause with .lostTracking without growing canvas
        #expect(engine.ingest(frame: fJump) == .lostTracking)
        #expect(engine.isTrackingLost == true)
        #expect(engine.currentTotalHeight == hAfter165)

        // Scrolling back into overlap with committed anchor resumes seamlessly
        let recoverUpd = engine.ingest(frame: fRecover)
        guard case .appended(let dRec, let hRec, _, _) = recoverUpd else {
            Issue.record("Expected recovery .appended at 245, got \(recoverUpd)")
            return
        }
        #expect(engine.isTrackingLost == false)
        #expect(abs(dRec - 80) <= 2)
        #expect(abs(hRec - (vpH + 245)) <= 3)
    }

    @Test("ScrollStitchEngine slow-then-fast sticky chrome never introduces blank gap")
    func slowThenFastStickyChromeNoGap() throws {
        let doc = Self.makeDarkSearchDocument(width: 520, height: 1400)
        let vpH = 440
        let engine = ScrollStitchEngine()

        let f0 = Self.sliceViewport(from: doc, scrollY: 0, viewportHeight: vpH, stickyTop: 42, stickyBottom: 28)
        let f8 = Self.sliceViewport(from: doc, scrollY: 8, viewportHeight: vpH, stickyTop: 42, stickyBottom: 28)
        let f80 = Self.sliceViewport(from: doc, scrollY: 80, viewportHeight: vpH, stickyTop: 42, stickyBottom: 28)
        let f160 = Self.sliceViewport(from: doc, scrollY: 160, viewportHeight: vpH, stickyTop: 42, stickyBottom: 28)

        _ = engine.ingest(frame: f0)
        _ = engine.ingest(frame: f8)
        _ = engine.ingest(frame: f80)
        _ = engine.ingest(frame: f160)

        let stitched = engine.buildStitchedImage()
        #expect(stitched != nil)
        #expect(abs((stitched?.height ?? 0) - (vpH + 160)) <= 4)

        // Verify extractSlice works without rebuilding full height inconsistently
        let slice = engine.extractSlice(fromY: 100, toY: 320)
        #expect(slice?.width == 520)
        #expect(slice?.height == 220)
    }

    @Test("ScrollCaptureRenderer paginates tall PDFs above 14,000pt into safe multi-page PDFs")
    func tallPDFPagination() throws {
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let tallH = 15_200
        let ctx = CGContext(
            data: nil,
            width: 240,
            height: tallH,
            bitsPerComponent: 8,
            bytesPerRow: 240 * 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        ctx.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.7, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 240, height: tallH))
        let img = ctx.makeImage()!

        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("picktype_p1_pdf_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let urls = try ScrollCaptureRenderer.export(
            stitchedImage: img,
            includeShadow: false,
            cropInsets: .zero,
            formats: [.pdf],
            outputDirectory: tmpDir,
            baseName: "tall_test",
            backingScale: 1.0
        )
        #expect(urls.count == 1)
        let pdf = PDFDocument(url: urls[0])
        #expect((pdf?.pageCount ?? 0) >= 2)
        if let pdf {
            for idx in 0..<pdf.pageCount {
                let bounds = pdf.page(at: idx)?.bounds(for: .mediaBox) ?? .zero
                #expect(bounds.height <= 14_400)
            }
        }
    }

    @Test("MeetingRecorderService preserves aspect ratio and even dimensions across displays")
    func meetingAspectPreservingEvenSize() {
        let qhd = MeetingRecorderService.aspectPreservingEvenSize(displayWidth: 2560, displayHeight: 1440)
        #expect(qhd.width == 1920 && qhd.height == 1080)

        let ultra = MeetingRecorderService.aspectPreservingEvenSize(displayWidth: 3440, displayHeight: 1440)
        #expect(ultra.width % 2 == 0 && ultra.height % 2 == 0)
        #expect(ultra.width == 1920)
        #expect(abs(Double(ultra.width) / Double(ultra.height) - (3440.0 / 1440.0)) < 0.02)

        let portrait = MeetingRecorderService.aspectPreservingEvenSize(displayWidth: 1080, displayHeight: 1920)
        #expect(portrait.height == 1200)
        #expect(portrait.width % 2 == 0 && portrait.height % 2 == 0)
        #expect(abs(Double(portrait.width) / Double(portrait.height) - (1080.0 / 1920.0)) < 0.02)

        let odd = MeetingRecorderService.aspectPreservingEvenSize(displayWidth: 1367, displayHeight: 769)
        #expect(odd.width % 2 == 0 && odd.height % 2 == 0)
    }

    @Test("PTSAudioTimelineAligner inserts silence on stream gaps and mixes chunks without drift")
    func ptsAudioAlignerGapFill() {
        var aligner = PTSAudioTimelineAligner(sampleRate: 48_000, channels: 2, gapThresholdSeconds: 0.025)
        let blockFrames = 2048
        let sysA = [Float](repeating: 0.25, count: blockFrames * 2)
        let micA = [Float](repeating: 0.15, count: blockFrames * 2)

        // Initial aligned chunk at t=10.0s
        aligner.append(streamIsMic: false, samples: sysA, ptsSeconds: 10.0)
        aligner.append(streamIsMic: true, samples: micA, ptsSeconds: 10.0)
        let first = aligner.popMixedChunks(captureSystem: true, captureMic: true, chunkFrames: blockFrames)
        #expect(first.count == 1)
        #expect(abs(first[0][0] - 0.40) < 0.001)

        // System audio pauses for 0.10s (4800 frames), then resumes at 10.1426s
        let sysLater = [Float](repeating: 0.20, count: blockFrames * 2)
        aligner.append(streamIsMic: false, samples: sysLater, ptsSeconds: 10.1426)
        #expect(aligner.sysBuffer.count > blockFrames * 2) // silence gap was padded ahead of sysLater
        #expect(aligner.sysBuffer[0] == 0.0)
    }

    @Test("PixelSnapshotBuffer reads direct RGBA pixel colors accurately and preserves color space")
    func pixelSnapshotDirectSampling() {
        let cs = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(
            data: nil,
            width: 4,
            height: 4,
            bitsPerComponent: 8,
            bytesPerRow: 4 * 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        ctx.setFillColor(CGColor(colorSpace: cs, components: [0.365, 0.373, 0.475, 1.0])!)
        ctx.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        let img = ctx.makeImage()!

        let buf = PixelSnapshotBuffer(cgImage: img, screenFrame: CGRect(x: 0, y: 0, width: 4, height: 4), backingScale: 1.0)
        #expect(buf != nil)
        let sampled = buf?.sampleColor(atScreenPoint: CGPoint(x: 1.5, y: 1.5))
        #expect(sampled != nil)
        #expect(abs((sampled?.red ?? 0) - 93) <= 2)
        #expect(abs((sampled?.green ?? 0) - 95) <= 2)
        #expect(abs((sampled?.blue ?? 0) - 121) <= 2)
    }
}
