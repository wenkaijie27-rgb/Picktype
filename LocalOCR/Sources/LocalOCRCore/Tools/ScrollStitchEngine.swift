import Accelerate
import AppKit
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum ScrollExportFormat: String, CaseIterable, Codable, Identifiable, Hashable, Sendable {
    case png
    case jpeg
    case heic
    case pdf
    case markdown

    public var id: String { rawValue }

    public var isLiteSupported: Bool {
        self != .markdown
    }

    public static var liteCases: [ScrollExportFormat] {
        allCases.filter(\.isLiteSupported)
    }

    public var fileExtension: String {
        switch self {
        case .png: "png"
        case .jpeg: "jpg"
        case .heic: "heic"
        case .pdf: "pdf"
        case .markdown: "md"
        }
    }

    public func localizedTitle(_ lang: AppLanguage) -> String {
        switch self {
        case .png: L10n.t("PNG 无损长图", "PNG Lossless", lang)
        case .jpeg: L10n.t("JPEG 高效压缩", "JPEG Compact", lang)
        case .heic: L10n.t("HEIC 苹果高效图", "HEIC High Efficiency", lang)
        case .pdf: L10n.t("PDF 长页文档", "PDF Document", lang)
        case .markdown: L10n.t("Markdown (.md) 识别全文", "Markdown (.md) OCR Text", lang)
        }
    }

    public var shortLabel: String {
        switch self {
        case .png: "PNG"
        case .jpeg: "JPEG"
        case .heic: "HEIC"
        case .pdf: "PDF"
        case .markdown: "MD"
        }
    }
}

public struct ScrollCropInsets: Equatable, Hashable, Sendable {
    public var top: Double
    public var bottom: Double
    public var left: Double
    public var right: Double

    public static let zero = ScrollCropInsets(top: 0, bottom: 0, left: 0, right: 0)

    public init(top: Double = 0, bottom: Double = 0, left: Double = 0, right: Double = 0) {
        self.top = min(0.85, max(0.0, top))
        self.bottom = min(0.85, max(0.0, bottom))
        self.left = min(0.85, max(0.0, left))
        self.right = min(0.85, max(0.0, right))
    }

    public var isZero: Bool {
        top < 0.001 && bottom < 0.001 && left < 0.001 && right < 0.001
    }

    public func croppedPixelRect(width: Int, height: Int) -> CGRect {
        let w = max(1, width)
        let h = max(1, height)
        let x0 = Int((Double(w) * left).rounded())
        let x1 = Int((Double(w) * (1.0 - right)).rounded())
        let y0 = Int((Double(h) * top).rounded())
        let y1 = Int((Double(h) * (1.0 - bottom)).rounded())
        let finalX0 = max(0, min(w - 2, x0))
        let finalX1 = max(finalX0 + 2, min(w, x1))
        let finalY0 = max(0, min(h - 2, y0))
        let finalY1 = max(finalY0 + 2, min(h, y1))
        return CGRect(x: finalX0, y: finalY0, width: finalX1 - finalX0, height: finalY1 - finalY0)
    }
}

public struct ScrollOCRChunk: Equatable, Hashable, Sendable {
    public let startY: Int
    public let endY: Int
    public let text: String

    public init(startY: Int, endY: Int, text: String) {
        self.startY = startY
        self.endY = endY
        self.text = text
    }
}

public enum ScrollStitchUpdate: Equatable, Sendable {
    case initialized(width: Int, height: Int)
    case unchanged
    case appended(deltaY: Int, totalHeight: Int, stickyTop: Int, stickyBottom: Int)
    case lostTracking
    case limitReached(totalHeight: Int)
}

public struct ScrollStitchConfiguration: Sendable {
    public let maxSampleWidth: Int
    public let maxCanvasHeightPixels: Int
    public let maxMatchErrorThreshold: Float
    public let staticRowLumaThreshold: Float
    public let minShiftPixels: Int

    public init(
        maxSampleWidth: Int = 240,
        maxCanvasHeightPixels: Int = 36_000,
        maxMatchErrorThreshold: Float = 14.0,
        staticRowLumaThreshold: Float = 2.0,
        minShiftPixels: Int = 6
    ) {
        self.maxSampleWidth = maxSampleWidth
        self.maxCanvasHeightPixels = maxCanvasHeightPixels
        self.maxMatchErrorThreshold = maxMatchErrorThreshold
        self.staticRowLumaThreshold = staticRowLumaThreshold
        self.minShiftPixels = minShiftPixels
    }
}

private struct GrayscaleSample {
    let width: Int
    let height: Int
    let luma: [Float] // row-major 0...255
    let rowEdgeEnergy: [Float]
}

private struct FrameFeature {
    let frameWidth: Int
    let frameHeight: Int
    let roiX0: Int
    let roiX1: Int
    let coarse: GrayscaleSample
    let fineWidth: Int
    let fineHeight: Int // == frameHeight
    let fineLuma: [Float] // row-major 0...255, full vertical resolution
    let fineRowEdgeEnergy: [Float]

    var scaleY: Double {
        Double(frameHeight) / Double(max(1, coarse.height))
    }
}

private struct AppendedStrip {
    var image: CGImage
    var dynamicOffsetY: Int
    var height: Int
}

private struct PreviewStrip {
    var image: CGImage
    var dynamicOffsetY: Int
    var height: Int
}

public final class ScrollStitchEngine: @unchecked Sendable {
    private let lock = NSLock()
    private let config: ScrollStitchConfiguration

    private var frameWidth: Int = 0
    private var frameHeight: Int = 0

    // Materialized independent pixel slices (never retain full parent SCStream CGImages)
    private var stickyTopImage: CGImage?
    private var stickyBottomImage: CGImage?
    private var initialBodyImage: CGImage?
    private var latestFrameForBottom: CGImage?

    private var stickyTopPixels: Int = 0
    private var stickyBottomPixels: Int = 0
    private var hasLockedStickyRegions: Bool = false

    private var initialDynamicBodyHeight: Int = 0
    private var strips: [AppendedStrip] = []
    private var dynamicAccumulatedHeight: Int = 0

    // Downscaled preview cache (maxWidth 320px) so live preview never blocks stitchQueue
    private var previewWidth: Int = 0
    private var previewScale: Double = 1.0
    private var previewStickyTopImage: CGImage?
    private var previewStickyBottomImage: CGImage?
    private var previewInitialBodyImage: CGImage?
    private var previewStrips: [PreviewStrip] = []
    private var previewDynamicHeight: Int = 0
    private var previewStickyTopHeight: Int = 0
    private var previewStickyBottomHeight: Int = 0
    private let maxPreviewWidth: Int = 320

    // Virtual cursor & two-level feature anchors
    private var maxCommittedScrollY: Int = 0
    private var currentVirtualScrollY: Int = 0
    private var committedAnchorFeature: FrameFeature?
    private var lastTrackedFeature: FrameFeature?
    private var isTrackingLostState: Bool = false

    // Temporary copy of the first raw frame kept ONLY until sticky regions lock or first strip commits
    private var pendingFirstRawFrame: CGImage?

    public init(configuration: ScrollStitchConfiguration = ScrollStitchConfiguration()) {
        self.config = configuration
    }

    public var currentTotalHeight: Int {
        lock.lock()
        defer { lock.unlock() }
        guard frameWidth > 0, initialBodyImage != nil || pendingFirstRawFrame != nil else { return 0 }
        return stickyTopPixels + dynamicAccumulatedHeight + stickyBottomPixels
    }

    public var currentWidth: Int {
        lock.lock()
        defer { lock.unlock() }
        return frameWidth
    }

    public var stickyInsets: (top: Int, bottom: Int) {
        lock.lock()
        defer { lock.unlock() }
        return (stickyTopPixels, stickyBottomPixels)
    }

    public var isTrackingLost: Bool {
        lock.lock()
        defer { lock.unlock() }
        return isTrackingLostState
    }

    public func reset() {
        lock.lock()
        defer { lock.unlock() }
        frameWidth = 0
        frameHeight = 0
        stickyTopImage = nil
        stickyBottomImage = nil
        initialBodyImage = nil
        latestFrameForBottom = nil
        pendingFirstRawFrame = nil
        stickyTopPixels = 0
        stickyBottomPixels = 0
        hasLockedStickyRegions = false
        initialDynamicBodyHeight = 0
        strips.removeAll()
        dynamicAccumulatedHeight = 0

        previewWidth = 0
        previewScale = 1.0
        previewStickyTopImage = nil
        previewStickyBottomImage = nil
        previewInitialBodyImage = nil
        previewStrips.removeAll()
        previewDynamicHeight = 0
        previewStickyTopHeight = 0
        previewStickyBottomHeight = 0

        maxCommittedScrollY = 0
        currentVirtualScrollY = 0
        committedAnchorFeature = nil
        lastTrackedFeature = nil
        isTrackingLostState = false
    }

    @discardableResult
    public func ingest(frame: CGImage) -> ScrollStitchUpdate {
        guard let curFeature = Self.extractFeature(from: frame, maxSampleWidth: config.maxSampleWidth) else {
            return .lostTracking
        }

        lock.lock()
        defer { lock.unlock() }

        guard let anchor = committedAnchorFeature,
              let lastTracked = lastTrackedFeature,
              frame.width == frameWidth,
              frame.height == frameHeight,
              curFeature.coarse.width == anchor.coarse.width,
              curFeature.coarse.height == anchor.coarse.height else {
            // Initialize canvas with first frame
            initializeLocked(with: frame, feature: curFeature)
            return .initialized(width: frameWidth, height: frameHeight)
        }

        let currentTotal = stickyTopPixels + dynamicAccumulatedHeight + stickyBottomPixels
        if currentTotal >= config.maxCanvasHeightPixels {
            return .limitReached(totalHeight: currentTotal)
        }

        // Quick frame-to-frame difference check against lastTracked (or anchor when lost)
        let diffRef = isTrackingLostState ? anchor : lastTracked
        let rowDiffs = Self.computeRowAbsDiffs(prev: diffRef.coarse, cur: curFeature.coarse)
        let wholeMeanDiff = rowDiffs.reduce(0, +) / Float(max(1, rowDiffs.count))
        if wholeMeanDiff < 1.0 && !isTrackingLostState {
            return .unchanged
        }

        // Detect persistent sticky header & footer ONLY BEFORE any strip is committed,
        // so locking can never corrupt offsets or create mid-image blank gaps.
        let scaleY = curFeature.scaleY
        if !hasLockedStickyRegions && strips.isEmpty {
            let maxTopRows = Int(Double(curFeature.coarse.height) * 0.24)
            let maxBottomRows = Int(Double(curFeature.coarse.height) * 0.22)

            var topRows = 0
            while topRows < maxTopRows && rowDiffs[topRows] < config.staticRowLumaThreshold {
                topRows += 1
            }
            var botRows = 0
            while botRows < maxBottomRows && rowDiffs[curFeature.coarse.height - 1 - botRows] < config.staticRowLumaThreshold {
                botRows += 1
            }

            let interiorStart = min(curFeature.coarse.height - 1, topRows)
            let interiorEnd = max(interiorStart + 1, curFeature.coarse.height - botRows)
            let interiorAvg = rowDiffs[interiorStart..<interiorEnd].reduce(0, +) / Float(interiorEnd - interiorStart)

            if interiorAvg > 2.5 {
                let validTop = Self.hasStickyRegionFeature(
                    sample: curFeature.coarse,
                    range: 0..<topRows,
                    boundaryRow: topRows
                )
                let botStartRow = curFeature.coarse.height - botRows
                let validBot = Self.hasStickyRegionFeature(
                    sample: curFeature.coarse,
                    range: botStartRow..<curFeature.coarse.height,
                    boundaryRow: max(0, botStartRow - 1)
                )

                let candidateTop = validTop ? Int((Double(topRows) * scaleY).rounded(.down)) : 0
                let candidateBot = validBot ? Int((Double(botRows) * scaleY).rounded(.down)) : 0
                let finalTop = candidateTop >= 14 ? candidateTop : 0
                let finalBot = candidateBot >= 14 ? candidateBot : 0

                if finalTop + finalBot < frameHeight - 80 {
                    stickyTopPixels = finalTop
                    stickyBottomPixels = finalBot
                    initialDynamicBodyHeight = max(1, frameHeight - stickyTopPixels - stickyBottomPixels)
                    dynamicAccumulatedHeight = initialDynamicBodyHeight
                    hasLockedStickyRegions = true
                    if let firstRaw = pendingFirstRawFrame {
                        materializeInitialSlicesLocked(from: firstRaw)
                        pendingFirstRawFrame = nil
                    }
                }
            }
        }

        let dynStartPx = stickyTopPixels
        let dynEndPx = frameHeight - stickyBottomPixels
        let dynStartSample = min(curFeature.coarse.height - 10, max(0, Int((Double(dynStartPx) / max(1.0, scaleY)).rounded())))
        let dynEndSample = max(dynStartSample + 10, curFeature.coarse.height - Int((Double(stickyBottomPixels) / max(1.0, scaleY)).rounded()))
        guard dynEndSample - dynStartSample >= 20, dynEndPx - dynStartPx >= 40 else {
            isTrackingLostState = true
            return .lostTracking
        }

        // Case A: Recovering from lost tracking -> match strictly against committedAnchorFeature
        if isTrackingLostState {
            guard let shift = Self.findSignedScrollOffset(
                ref: anchor,
                cur: curFeature,
                dynStartPx: dynStartPx,
                dynEndPx: dynEndPx,
                dynStartSample: dynStartSample,
                dynEndSample: dynEndSample,
                maxError: config.maxMatchErrorThreshold * 0.88,
                expectedShiftHint: nil,
                searchHintRadius: nil,
                minShiftPixels: config.minShiftPixels
            ) else {
                return .lostTracking
            }

            isTrackingLostState = false
            if shift > 0 && shift >= config.minShiftPixels {
                return commitStripLocked(
                    from: frame,
                    curFeature: curFeature,
                    anchorFeature: anchor,
                    exactNetShift: shift
                )
            } else {
                currentVirtualScrollY = max(0, maxCommittedScrollY + shift)
                lastTrackedFeature = curFeature
                return .unchanged
            }
        }

        // Case B: Normal tracking -> match cur against lastTrackedFeature first
        let primaryShift = Self.findSignedScrollOffset(
            ref: lastTracked,
            cur: curFeature,
            dynStartPx: dynStartPx,
            dynEndPx: dynEndPx,
            dynStartSample: dynStartSample,
            dynEndSample: dynEndSample,
            maxError: config.maxMatchErrorThreshold,
            expectedShiftHint: nil,
            searchHintRadius: nil,
            minShiftPixels: config.minShiftPixels
        )

        let matchedAgainstAnchorDirectly: Bool
        let resolvedShift: Int
        if let s = primaryShift {
            resolvedShift = s
            matchedAgainstAnchorDirectly = false
        } else {
            // One direct fallback attempt against committed anchor before declaring lost tracking
            guard let anchorShift = Self.findSignedScrollOffset(
                ref: anchor,
                cur: curFeature,
                dynStartPx: dynStartPx,
                dynEndPx: dynEndPx,
                dynStartSample: dynStartSample,
                dynEndSample: dynEndSample,
                maxError: config.maxMatchErrorThreshold,
                expectedShiftHint: nil,
                searchHintRadius: nil,
                minShiftPixels: config.minShiftPixels
            ) else {
                isTrackingLostState = true
                return .lostTracking
            }
            resolvedShift = anchorShift
            matchedAgainstAnchorDirectly = true
        }

        if resolvedShift == 0 && !matchedAgainstAnchorDirectly {
            return .unchanged
        }

        let nextVirtualY = matchedAgainstAnchorDirectly
            ? max(0, maxCommittedScrollY + resolvedShift)
            : max(0, currentVirtualScrollY + resolvedShift)

        if nextVirtualY <= maxCommittedScrollY {
            // Scrolled up / rubber-band / still inside already-committed content -> never append duplicate blocks
            currentVirtualScrollY = nextVirtualY
            lastTrackedFeature = curFeature
            return .unchanged
        }

        let expectedNetShift = nextVirtualY - maxCommittedScrollY
        let exactNetShift: Int
        if !matchedAgainstAnchorDirectly && currentVirtualScrollY < maxCommittedScrollY {
            // Recovering past maxCommittedScrollY after an upward excursion:
            // re-verify directly against committedAnchorFeature so zero cumulative drift leaks in.
            guard let verifiedShift = Self.findSignedScrollOffset(
                ref: anchor,
                cur: curFeature,
                dynStartPx: dynStartPx,
                dynEndPx: dynEndPx,
                dynStartSample: dynStartSample,
                dynEndSample: dynEndSample,
                maxError: config.maxMatchErrorThreshold,
                expectedShiftHint: expectedNetShift,
                searchHintRadius: 32,
                minShiftPixels: config.minShiftPixels
            ) else {
                isTrackingLostState = true
                return .lostTracking
            }
            guard verifiedShift >= config.minShiftPixels else {
                currentVirtualScrollY = max(0, maxCommittedScrollY + verifiedShift)
                lastTrackedFeature = curFeature
                return .unchanged
            }
            exactNetShift = verifiedShift
        } else {
            exactNetShift = expectedNetShift
        }

        if exactNetShift < config.minShiftPixels {
            return .unchanged
        }

        return commitStripLocked(
            from: frame,
            curFeature: curFeature,
            anchorFeature: anchor,
            exactNetShift: exactNetShift
        )
    }

    private func initializeLocked(with frame: CGImage, feature: FrameFeature) {
        frameWidth = frame.width
        frameHeight = frame.height
        stickyTopPixels = 0
        stickyBottomPixels = 0
        hasLockedStickyRegions = false
        initialDynamicBodyHeight = frame.height
        strips.removeAll()
        dynamicAccumulatedHeight = frame.height

        previewWidth = min(maxPreviewWidth, max(16, frame.width))
        previewScale = Double(previewWidth) / Double(max(1, frame.width))
        previewStrips.removeAll()
        previewStickyTopImage = nil
        previewStickyBottomImage = nil
        previewStickyTopHeight = 0
        previewStickyBottomHeight = 0

        pendingFirstRawFrame = Self.copyRegion(from: frame, rect: CGRect(x: 0, y: 0, width: frame.width, height: frame.height))
        initialBodyImage = pendingFirstRawFrame
        stickyTopImage = nil
        stickyBottomImage = nil
        latestFrameForBottom = nil

        if let initialBodyImage {
            let pH = max(1, Int((Double(frame.height) * previewScale).rounded()))
            previewInitialBodyImage = Self.resizeImage(initialBodyImage, width: previewWidth, height: pH)
            previewDynamicHeight = pH
        } else {
            previewInitialBodyImage = nil
            previewDynamicHeight = 0
        }

        maxCommittedScrollY = 0
        currentVirtualScrollY = 0
        committedAnchorFeature = feature
        lastTrackedFeature = feature
        isTrackingLostState = false
    }

    private func materializeInitialSlicesLocked(from firstRaw: CGImage) {
        let w = frameWidth
        let fH = frameHeight
        let topPx = stickyTopPixels
        let botPx = stickyBottomPixels
        let bodyH = max(1, fH - topPx - botPx)

        stickyTopImage = topPx > 0 ? Self.copyRegion(from: firstRaw, rect: CGRect(x: 0, y: 0, width: w, height: topPx)) : nil
        initialBodyImage = Self.copyRegion(from: firstRaw, rect: CGRect(x: 0, y: topPx, width: w, height: bodyH))
        stickyBottomImage = botPx > 0 ? Self.copyRegion(from: firstRaw, rect: CGRect(x: 0, y: fH - botPx, width: w, height: botPx)) : nil
        latestFrameForBottom = stickyBottomImage

        previewStickyTopHeight = topPx > 0 ? max(1, Int((Double(topPx) * previewScale).rounded())) : 0
        previewStickyBottomHeight = botPx > 0 ? max(1, Int((Double(botPx) * previewScale).rounded())) : 0
        previewDynamicHeight = max(1, Int((Double(bodyH) * previewScale).rounded()))
        previewStickyTopImage = stickyTopImage.flatMap { Self.resizeImage($0, width: previewWidth, height: previewStickyTopHeight) }
        previewInitialBodyImage = initialBodyImage.flatMap { Self.resizeImage($0, width: previewWidth, height: previewDynamicHeight) }
        previewStickyBottomImage = stickyBottomImage.flatMap { Self.resizeImage($0, width: previewWidth, height: previewStickyBottomHeight) }
    }

    private func commitStripLocked(
        from frame: CGImage,
        curFeature: FrameFeature,
        anchorFeature: FrameFeature,
        exactNetShift: Int
    ) -> ScrollStitchUpdate {
        // Ensure first frame slices are materialized before committing any strip
        if !hasLockedStickyRegions {
            hasLockedStickyRegions = true
            initialDynamicBodyHeight = max(1, frameHeight - stickyTopPixels - stickyBottomPixels)
            if let firstRaw = pendingFirstRawFrame {
                materializeInitialSlicesLocked(from: firstRaw)
                pendingFirstRawFrame = nil
            }
        }

        let dynBottomPixel = frameHeight - stickyBottomPixels
        let dynHeight = max(1, dynBottomPixel - stickyTopPixels)
        let clampedShift = min(dynHeight, exactNetShift)
        guard clampedShift >= config.minShiftPixels else {
            return .unchanged
        }

        // Minimum-error seam placement: look slightly above the naive cut inside the overlap band
        // to place the seam on an inter-line blank row with minimal vertical mismatch.
        let overlapH = dynHeight - clampedShift
        var seamLift = 0
        if overlapH >= 12 {
            let maxSeamLift = min(20, overlapH / 4)
            let naiveCurRow = dynBottomPixel - clampedShift
            var bestScore: Float = .greatestFiniteMagnitude
            for k in 0...maxSeamLift {
                let curRow = naiveCurRow - k
                let refRow = dynBottomPixel - k
                guard curRow >= stickyTopPixels, refRow >= stickyTopPixels,
                      curRow < frameHeight, refRow < frameHeight else { break }
                let rowDiff = Self.fineRowDiff(ref: anchorFeature, refRow: refRow, cur: curFeature, curRow: curRow)
                let edgeCost = curFeature.fineRowEdgeEnergy[curRow] * 0.35 + anchorFeature.fineRowEdgeEnergy[refRow] * 0.35
                // Small penalty proportional to k so we prefer closer-to-bottom clean seams on ties
                let score = rowDiff + edgeCost + Float(k) * 0.05
                if score < bestScore {
                    bestScore = score
                    seamLift = k
                }
            }
        }

        let stripY = max(stickyTopPixels, dynBottomPixel - clampedShift - seamLift)
        let stripHeight = dynBottomPixel - stripY
        guard stripHeight >= config.minShiftPixels,
              let stripImage = Self.copyRegion(
                  from: frame,
                  rect: CGRect(x: 0, y: stripY, width: frameWidth, height: stripHeight)
              ) else {
            return .lostTracking
        }

        let stripOffsetY = dynamicAccumulatedHeight - seamLift
        strips.append(AppendedStrip(image: stripImage, dynamicOffsetY: stripOffsetY, height: stripHeight))
        dynamicAccumulatedHeight += clampedShift

        if stickyBottomPixels > 0 {
            latestFrameForBottom = Self.copyRegion(
                from: frame,
                rect: CGRect(x: 0, y: frameHeight - stickyBottomPixels, width: frameWidth, height: stickyBottomPixels)
            )
            if let botImg = latestFrameForBottom {
                previewStickyBottomImage = Self.resizeImage(botImg, width: previewWidth, height: previewStickyBottomHeight)
            }
        }

        // Append tiny downscaled strip for instant live preview
        let newPreviewDynamicH = max(1, Int((Double(dynamicAccumulatedHeight) * previewScale).rounded()))
        let pStripOffsetY = max(0, Int((Double(stripOffsetY) * previewScale).rounded()))
        let pStripH = max(1, newPreviewDynamicH - pStripOffsetY)
        if let pImg = Self.resizeImage(stripImage, width: previewWidth, height: pStripH) {
            previewStrips.append(PreviewStrip(image: pImg, dynamicOffsetY: pStripOffsetY, height: pStripH))
        }
        previewDynamicHeight = newPreviewDynamicH

        maxCommittedScrollY += clampedShift
        currentVirtualScrollY = maxCommittedScrollY
        committedAnchorFeature = curFeature
        lastTrackedFeature = curFeature
        isTrackingLostState = false

        let newTotal = stickyTopPixels + dynamicAccumulatedHeight + stickyBottomPixels
        return .appended(deltaY: clampedShift, totalHeight: newTotal, stickyTop: stickyTopPixels, stickyBottom: stickyBottomPixels)
    }

    public func buildStitchedImage() -> CGImage? {
        lock.lock()
        let w = frameWidth
        let topPx = stickyTopPixels
        let botPx = stickyBottomPixels
        let totalH = topPx + dynamicAccumulatedHeight + botPx
        let bodyH = max(1, min(frameHeight - topPx - botPx, initialDynamicBodyHeight))
        let topImg = stickyTopImage
        let bodyImg = initialBodyImage
        let botImg = latestFrameForBottom ?? stickyBottomImage
        let stripsSnapshot = strips
        lock.unlock()

        guard w > 0, totalH > 0, bodyImg != nil else { return nil }
        return Self.compositeCanvas(
            width: w,
            totalHeight: totalH,
            rangeTop: 0,
            rangeBottom: totalH,
            stickyTopPixels: topPx,
            stickyBottomPixels: botPx,
            dynamicAccumulatedHeight: totalH - topPx - botPx,
            initialBodyHeight: bodyH,
            stickyTopImage: topImg,
            initialBodyImage: bodyImg,
            stickyBottomImage: botImg,
            strips: stripsSnapshot
        )
    }

    /// Builds a fast downscaled preview image for the live printer sidebar without touching full-res buffers.
    public func buildPreviewImage(maxWidth: Int = 320) -> CGImage? {
        lock.lock()
        guard previewWidth > 0, previewDynamicHeight > 0, let pBody = previewInitialBodyImage else {
            lock.unlock()
            return nil
        }
        let w = previewWidth
        let topH = previewStickyTopHeight
        let botH = previewStickyBottomHeight
        let dynH = previewDynamicHeight
        let totalH = topH + dynH + botH
        let pTop = previewStickyTopImage
        let pBot = previewStickyBottomImage
        let pStrips = previewStrips
        lock.unlock()

        guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil,
                  width: w,
                  height: totalH,
                  bitsPerComponent: 8,
                  bytesPerRow: w * 4,
                  space: cs,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            return nil
        }

        if topH > 0, let pTop {
            ctx.draw(pTop, in: CGRect(x: 0, y: totalH - topH, width: w, height: topH))
        }
        let bodyH = pBody.height
        ctx.draw(pBody, in: CGRect(x: 0, y: totalH - topH - bodyH, width: w, height: bodyH))
        for s in pStrips {
            let dstTop = topH + s.dynamicOffsetY
            let cgY = totalH - dstTop - s.height
            ctx.draw(s.image, in: CGRect(x: 0, y: cgY, width: w, height: s.height))
        }
        if botH > 0, let pBot {
            ctx.draw(pBot, in: CGRect(x: 0, y: 0, width: w, height: botH))
        }

        guard let composed = ctx.makeImage() else { return nil }
        if maxWidth > 0 && w > maxWidth {
            let targetH = max(1, Int((Double(totalH) * Double(maxWidth) / Double(w)).rounded()))
            return Self.resizeImage(composed, width: maxWidth, height: targetH) ?? composed
        }
        return composed
    }

    /// Extracts a horizontal slice from the current stitched canvas in `[fromY, toY)` top-down pixel coordinates.
    /// Only composites the strips overlapping `[fromY, toY)`.
    public func extractSlice(fromY: Int, toY: Int) -> CGImage? {
        lock.lock()
        let w = frameWidth
        let topPx = stickyTopPixels
        let botPx = stickyBottomPixels
        let dynTotal = dynamicAccumulatedHeight
        let totalH = topPx + dynTotal + botPx
        let bodyH = max(1, min(frameHeight - topPx - botPx, initialDynamicBodyHeight))
        let topImg = stickyTopImage
        let bodyImg = initialBodyImage
        let botImg = latestFrameForBottom ?? stickyBottomImage
        let stripsSnapshot = strips
        lock.unlock()

        guard w > 0, totalH > 4, bodyImg != nil else { return nil }
        let y0 = max(0, min(totalH - 2, fromY))
        let y1 = max(y0 + 2, min(totalH, toY))

        return Self.compositeCanvas(
            width: w,
            totalHeight: totalH,
            rangeTop: y0,
            rangeBottom: y1,
            stickyTopPixels: topPx,
            stickyBottomPixels: botPx,
            dynamicAccumulatedHeight: dynTotal,
            initialBodyHeight: bodyH,
            stickyTopImage: topImg,
            initialBodyImage: bodyImg,
            stickyBottomImage: botImg,
            strips: stripsSnapshot
        )
    }

    // MARK: - Canvas Composition & Tight Pixel Materialization

    private static func compositeCanvas(
        width w: Int,
        totalHeight totalH: Int,
        rangeTop y0: Int,
        rangeBottom y1: Int,
        stickyTopPixels topPx: Int,
        stickyBottomPixels botPx: Int,
        dynamicAccumulatedHeight dynTotal: Int,
        initialBodyHeight bodyH: Int,
        stickyTopImage topImg: CGImage?,
        initialBodyImage bodyImg: CGImage?,
        stickyBottomImage botImg: CGImage?,
        strips: [AppendedStrip]
    ) -> CGImage? {
        let outH = y1 - y0
        guard w > 0, outH > 0,
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil,
                  width: w,
                  height: outH,
                  bitsPerComponent: 8,
                  bytesPerRow: w * 4,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            return nil
        }

        func drawIfOverlaps(_ img: CGImage?, dstTopY: Int, height: Int) {
            guard let img, height > 0 else { return }
            let dstBottomY = dstTopY + height
            guard dstBottomY > y0 && dstTopY < y1 else { return }
            let localTop = dstTopY - y0
            let cgY = outH - localTop - height
            ctx.draw(img, in: CGRect(x: 0, y: cgY, width: w, height: height))
        }

        if topPx > 0 {
            drawIfOverlaps(topImg, dstTopY: 0, height: topPx)
        }
        drawIfOverlaps(bodyImg, dstTopY: topPx, height: bodyH)
        for strip in strips {
            drawIfOverlaps(strip.image, dstTopY: topPx + strip.dynamicOffsetY, height: strip.height)
        }
        if botPx > 0 {
            drawIfOverlaps(botImg, dstTopY: topPx + dynTotal, height: botPx)
        }

        return ctx.makeImage()
    }

    /// Copies a sub-rect into an independent tightly-sized RGBA CGImage so the parent frame buffer can be released immediately.
    private static func copyRegion(from image: CGImage, rect: CGRect) -> CGImage? {
        let x = max(0, min(image.width - 1, Int(rect.origin.x.rounded())))
        let y = max(0, min(image.height - 1, Int(rect.origin.y.rounded())))
        let w = max(1, min(image.width - x, Int(rect.size.width.rounded())))
        let h = max(1, min(image.height - y, Int(rect.size.height.rounded())))
        guard let sub = image.cropping(to: CGRect(x: x, y: y, width: w, height: h)),
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil,
                  width: w,
                  height: h,
                  bitsPerComponent: 8,
                  bytesPerRow: w * 4,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            return nil
        }
        ctx.interpolationQuality = .none
        ctx.draw(sub, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()
    }

    private static func resizeImage(_ image: CGImage, width: Int, height: Int) -> CGImage? {
        let w = max(1, width)
        let h = max(1, height)
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil,
                  width: w,
                  height: h,
                  bitsPerComponent: 8,
                  bytesPerRow: w * 4,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            return nil
        }
        ctx.interpolationQuality = .medium
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()
    }

    // MARK: - Two-Level Feature Extraction

    private static func extractFeature(from image: CGImage, maxSampleWidth: Int) -> FrameFeature? {
        let srcW = image.width
        let srcH = image.height
        guard srcW > 12, srcH > 12 else { return nil }

        // Exclude macOS overlay scrollbar on right edge for realistic captures
        let roiX0: Int
        let roiX1: Int
        if srcW >= 360 {
            roiX0 = min(12, srcW / 40)
            roiX1 = srcW - min(28, srcW / 16)
        } else {
            roiX0 = 0
            roiX1 = srcW
        }
        let roiW = max(12, roiX1 - roiX0)
        guard let roiImage = image.cropping(to: CGRect(x: roiX0, y: 0, width: roiW, height: srcH)) else {
            return nil
        }

        // Level 1: Coarse sample
        let coarseW = min(maxSampleWidth, roiW)
        let coarseScale = Double(coarseW) / Double(roiW)
        let coarseH = max(12, Int((Double(srcH) * coarseScale).rounded()))
        guard let coarse = renderGrayscaleSample(from: roiImage, width: coarseW, height: coarseH, quality: .low) else {
            return nil
        }

        // Level 2: Full vertical resolution (width capped to <= 384, height == exact srcH)
        let fineW = min(384, roiW)
        guard let fine = renderGrayscaleSample(from: roiImage, width: fineW, height: srcH, quality: .low) else {
            return nil
        }

        return FrameFeature(
            frameWidth: srcW,
            frameHeight: srcH,
            roiX0: roiX0,
            roiX1: roiX1,
            coarse: coarse,
            fineWidth: fineW,
            fineHeight: srcH,
            fineLuma: fine.luma,
            fineRowEdgeEnergy: fine.rowEdgeEnergy
        )
    }

    private static func renderGrayscaleSample(
        from image: CGImage,
        width: Int,
        height: Int,
        quality: CGInterpolationQuality
    ) -> GrayscaleSample? {
        guard let graySpace = CGColorSpace(name: CGColorSpace.linearGray),
              let ctx = CGContext(
                  data: nil,
                  width: width,
                  height: height,
                  bitsPerComponent: 8,
                  bytesPerRow: width,
                  space: graySpace,
                  bitmapInfo: CGImageAlphaInfo.none.rawValue
              ) else {
            return nil
        }
        ctx.interpolationQuality = quality
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let raw = ctx.data else { return nil }

        let count = width * height
        let bytes = UnsafeBufferPointer(start: raw.assumingMemoryBound(to: UInt8.self), count: count)
        var floats = [Float](repeating: 0, count: count)
        vDSP_vfltu8(bytes.baseAddress!, 1, &floats, 1, vDSP_Length(count))

        var rowEdge = [Float](repeating: 0, count: height)
        if width > 2 {
            var diffScratch = [Float](repeating: 0, count: width - 1)
            let invW = 1.0 / Float(width - 1)
            floats.withUnsafeBufferPointer { buf in
                for r in 0..<height {
                    let rowPtr = buf.baseAddress! + r * width
                    vDSP_vsub(rowPtr, 1, rowPtr + 1, 1, &diffScratch, 1, vDSP_Length(width - 1))
                    vDSP_vabs(diffScratch, 1, &diffScratch, 1, vDSP_Length(width - 1))
                    var sum: Float = 0
                    vDSP_sve(diffScratch, 1, &sum, vDSP_Length(width - 1))
                    rowEdge[r] = sum * invW
                }
            }
        }

        return GrayscaleSample(width: width, height: height, luma: floats, rowEdgeEnergy: rowEdge)
    }

    private static func hasStickyRegionFeature(sample: GrayscaleSample, range: Range<Int>, boundaryRow: Int) -> Bool {
        guard !range.isEmpty else { return false }
        let w = sample.width
        var mean: Float = 0
        var sqSum: Float = 0
        var count = 0
        sample.luma.withUnsafeBufferPointer { buf in
            for r in range {
                let rowPtr = buf.baseAddress! + r * w
                var rSum: Float = 0
                vDSP_sve(rowPtr, 1, &rSum, vDSP_Length(w))
                mean += rSum
                count += w
            }
        }
        guard count > 0 else { return false }
        mean /= Float(count)

        sample.luma.withUnsafeBufferPointer { buf in
            for r in range {
                let rowPtr = buf.baseAddress! + r * w
                for c in stride(from: 0, to: w, by: 2) {
                    let d = rowPtr[c] - mean
                    sqSum += d * d
                }
            }
        }
        let sampledCount = max(1, range.count * ((w + 1) / 2))
        let stdDev = sqrt(sqSum / Float(sampledCount))
        if stdDev >= 3.0 { return true }

        // Solid-color sticky bar (e.g. dark header over light page) detected by boundary step
        let clampedB = max(0, min(sample.height - 1, boundaryRow))
        let insideRow = (range.lowerBound == 0) ? max(0, clampedB - 1) : min(sample.height - 1, clampedB + 1)
        var insideMean: Float = 0
        var outsideMean: Float = 0
        sample.luma.withUnsafeBufferPointer { buf in
            vDSP_sve(buf.baseAddress! + insideRow * w, 1, &insideMean, vDSP_Length(w))
            vDSP_sve(buf.baseAddress! + clampedB * w, 1, &outsideMean, vDSP_Length(w))
        }
        return abs(insideMean - outsideMean) / Float(max(1, w)) >= 6.0
    }

    private static func computeRowAbsDiffs(prev: GrayscaleSample, cur: GrayscaleSample) -> [Float] {
        let w = prev.width
        let h = prev.height
        var diffs = [Float](repeating: 0, count: w * h)
        vDSP_vsub(cur.luma, 1, prev.luma, 1, &diffs, 1, vDSP_Length(w * h))
        vDSP_vabs(diffs, 1, &diffs, 1, vDSP_Length(w * h))

        var rowMeans = [Float](repeating: 0, count: h)
        let invW = 1.0 / Float(max(1, w))
        diffs.withUnsafeBufferPointer { buf in
            for r in 0..<h {
                var sum: Float = 0
                vDSP_sve(buf.baseAddress! + (r * w), 1, &sum, vDSP_Length(w))
                rowMeans[r] = sum * invW
            }
        }
        return rowMeans
    }

    private static func fineRowDiff(ref: FrameFeature, refRow: Int, cur: FrameFeature, curRow: Int) -> Float {
        let w = ref.fineWidth
        let rOff = refRow * w
        let cOff = curRow * w
        var scratch = [Float](repeating: 0, count: w)
        ref.fineLuma.withUnsafeBufferPointer { rBuf in
            cur.fineLuma.withUnsafeBufferPointer { cBuf in
                vDSP_vsub(cBuf.baseAddress! + cOff, 1, rBuf.baseAddress! + rOff, 1, &scratch, 1, vDSP_Length(w))
            }
        }
        vDSP_vabs(scratch, 1, &scratch, 1, vDSP_Length(w))
        var sum: Float = 0
        vDSP_sve(scratch, 1, &sum, vDSP_Length(w))
        return sum / Float(max(1, w))
    }

    // MARK: - Coarse Signed ZNCC + Uniqueness Margin + Full-Res 1px Refinement

    private static func findSignedScrollOffset(
        ref: FrameFeature,
        cur: FrameFeature,
        dynStartPx: Int,
        dynEndPx: Int,
        dynStartSample: Int,
        dynEndSample: Int,
        maxError: Float,
        expectedShiftHint: Int?,
        searchHintRadius: Int?,
        minShiftPixels: Int
    ) -> Int? {
        let w = ref.coarse.width
        let dynRows = dynEndSample - dynStartSample
        let bandRows = max(16, min(64, (dynRows * 4) / 10))
        let minOverlap = max(14, Int(Double(dynRows) * 0.20))
        let maxShift = dynRows - minOverlap
        guard maxShift >= 2, dynRows > bandRows + 4 else { return nil }

        // If a tight hint is supplied (drift-check after upward excursion), jump straight to full-res refinement
        if let hint = expectedShiftHint, let radius = searchHintRadius {
            return refineAndVerifyFullRes(
                ref: ref,
                cur: cur,
                dynStartPx: dynStartPx,
                dynEndPx: dynEndPx,
                approxFullShift: hint,
                radius: radius,
                maxError: maxError,
                minShiftPixels: minShiftPixels
            )
        }

        // Try lower band first (maximizes downward scroll search range hiShift = templateStart - dynStartSample),
        // then upper band as fallback (maximizes upward scroll/recovery range loShift = templateStart - maxCurStart).
        let candidateBandStarts = selectTemplateBandCandidates(
            sample: ref.coarse,
            dynStart: dynStartSample,
            dynEnd: dynEndSample,
            bandRows: bandRows
        )
        guard !candidateBandStarts.isEmpty else { return nil }

        let bandLen = bandRows * w
        let invLen = 1.0 / Float(bandLen)
        let minCurStart = dynStartSample
        let maxCurStart = dynEndSample - bandRows
        var templateZM = [Float](repeating: 0, count: bandLen)
        var candZM = [Float](repeating: 0, count: bandLen)

        for templateStart in candidateBandStarts {
            var templateStd: Float = 0
            ref.coarse.luma.withUnsafeBufferPointer { rBuf in
                let ptr = rBuf.baseAddress! + templateStart * w
                var mean: Float = 0
                vDSP_meanv(ptr, 1, &mean, vDSP_Length(bandLen))
                var negMean = -mean
                vDSP_vsadd(ptr, 1, &negMean, &templateZM, 1, vDSP_Length(bandLen))
                var sq: Float = 0
                vDSP_svesq(templateZM, 1, &sq, vDSP_Length(bandLen))
                templateStd = sqrt(sq * invLen)
            }
            guard templateStd >= 2.0 else { continue }

            // Shift convention: shift > 0 means user scrolled DOWN (ref[r] moves UP to cur[r - shift]).
            let loShift = max(-maxShift, templateStart - maxCurStart)
            let hiShift = min(maxShift, templateStart - minCurStart)
            guard loShift <= hiShift else { continue }

            var scores: [(shift: Int, zncc: Float)] = []
            scores.reserveCapacity(hiShift - loShift + 1)
            var bestShift = 0
            var bestZNCC: Float = -2.0

            cur.coarse.luma.withUnsafeBufferPointer { cBuf in
                templateZM.withUnsafeBufferPointer { tBuf in
                    for shift in loShift...hiShift {
                        let curStart = templateStart - shift
                        let ptr = cBuf.baseAddress! + curStart * w
                        var mean: Float = 0
                        vDSP_meanv(ptr, 1, &mean, vDSP_Length(bandLen))
                        var negMean = -mean
                        vDSP_vsadd(ptr, 1, &negMean, &candZM, 1, vDSP_Length(bandLen))
                        var sq: Float = 0
                        vDSP_svesq(candZM, 1, &sq, vDSP_Length(bandLen))
                        let candStd = sqrt(sq * invLen)
                        let zncc: Float
                        if candStd < 1.5 {
                            zncc = -1.0
                        } else {
                            var dot: Float = 0
                            vDSP_dotpr(tBuf.baseAddress!, 1, candZM, 1, &dot, vDSP_Length(bandLen))
                            zncc = (dot * invLen) / (templateStd * candStd)
                        }
                        scores.append((shift, zncc))
                        if zncc > bestZNCC {
                            bestZNCC = zncc
                            bestShift = shift
                        }
                    }
                }
            }

            // Strict anti-false-positive threshold: better to pause than stitch duplicates!
            guard bestZNCC >= 0.84 else { continue }

            // Check peak uniqueness against second-best peak outside exclusion radius
            let exclRadius = max(5, bandRows / 4)
            var secondZNCC: Float = -2.0
            for item in scores where abs(item.shift - bestShift) > exclRadius {
                if item.zncc > secondZNCC {
                    secondZNCC = item.zncc
                }
            }
            if bestZNCC < 0.985 && secondZNCC > -1.0 && (bestZNCC - secondZNCC) < 0.08 {
                continue
            }

            // Level 2: Full-vertical-resolution 1-pixel refinement & full-overlap verification
            let approxFullShift = Int((Double(bestShift) * ref.scaleY).rounded())
            let radius = max(5, Int(ceil(ref.scaleY)) + 2)
            if let refined = refineAndVerifyFullRes(
                ref: ref,
                cur: cur,
                dynStartPx: dynStartPx,
                dynEndPx: dynEndPx,
                approxFullShift: approxFullShift,
                radius: radius,
                maxError: maxError,
                minShiftPixels: minShiftPixels
            ) {
                return refined
            }
        }
        return nil
    }

    private static func selectTemplateBandCandidates(
        sample: GrayscaleSample,
        dynStart: Int,
        dynEnd: Int,
        bandRows: Int
    ) -> [Int] {
        let w = sample.width
        let maxStart = dynEnd - bandRows
        guard maxStart >= dynStart else { return [] }

        let step = max(2, bandRows / 4)

        func bestInRange(lo: Int, hi: Int) -> Int? {
            guard lo <= hi else { return nil }
            var bestStart: Int?
            var bestScore: Float = -1
            var r = lo
            while r <= hi {
                var edgeSum: Float = 0
                for row in r..<(r + bandRows) {
                    edgeSum += sample.rowEdgeEnergy[row]
                }
                let meanEdge = edgeSum / Float(bandRows)
                let len = bandRows * w
                var mean: Float = 0
                var sq: Float = 0
                sample.luma.withUnsafeBufferPointer { buf in
                    let ptr = buf.baseAddress! + r * w
                    vDSP_meanv(ptr, 1, &mean, vDSP_Length(len))
                    var sumVar: Float = 0
                    for i in stride(from: 0, to: len, by: 2) {
                        let d = ptr[i] - mean
                        sumVar += d * d
                    }
                    sq = sumVar / Float(max(1, (len + 1) / 2))
                }
                let std = sqrt(sq)
                if std >= 2.5 {
                    let score = meanEdge * 2.0 + std
                    if score > bestScore {
                        bestScore = score
                        bestStart = r
                    }
                }
                r += step
            }
            return bestStart
        }

        let span = maxStart - dynStart
        var candidates: [Int] = []
        // 1. Lower band (maximizes downward shift range)
        if let low = bestInRange(lo: dynStart + (span * 5) / 10, hi: maxStart) {
            candidates.append(low)
        }
        // 2. Always include the bottom-most anchor if distinct (covers largest downward jumps)
        if !candidates.contains(maxStart) {
            candidates.append(maxStart)
        }
        // 3. Upper band (maximizes upward scroll / scroll-back recovery range)
        if let high = bestInRange(lo: dynStart, hi: dynStart + (span * 5) / 10),
           !candidates.contains(high) {
            candidates.append(high)
        }
        return candidates
    }

    private static func refineAndVerifyFullRes(
        ref: FrameFeature,
        cur: FrameFeature,
        dynStartPx: Int,
        dynEndPx: Int,
        approxFullShift: Int,
        radius: Int,
        maxError: Float,
        minShiftPixels: Int
    ) -> Int? {
        let w = ref.fineWidth
        let dynH = dynEndPx - dynStartPx
        let minOverlapPx = max(24, Int(Double(dynH) * 0.16))
        let maxShiftPx = dynH - minOverlapPx
        guard maxShiftPx >= 4 else { return nil }

        let lo = max(-maxShiftPx, approxFullShift - radius)
        let hi = min(maxShiftPx, approxFullShift + radius)
        guard lo <= hi else { return nil }

        var rowScratch = [Float](repeating: 0, count: w)

        func evaluateOverlap(shift: Int) -> (mad: Float, zncc: Float, rows: Int) {
            let refLo = max(dynStartPx, dynStartPx + shift)
            let refHi = min(dynEndPx, dynEndPx + shift)
            let ovH = refHi - refLo
            guard ovH >= minOverlapPx else { return (.greatestFiniteMagnitude, -1, 0) }

            let targetSamples = min(ovH, 96)
            let strideStep = max(1, ovH / targetSamples)

            var madSum: Float = 0
            var dot: Double = 0
            var refSum: Double = 0
            var curSum: Double = 0
            var refSq: Double = 0
            var curSq: Double = 0
            var usedRows = 0
            let colStep = max(1, w / 64)
            var pxCount = 0

            ref.fineLuma.withUnsafeBufferPointer { rBuf in
                cur.fineLuma.withUnsafeBufferPointer { cBuf in
                    var r = refLo
                    while r < refHi {
                        let cRow = r - shift
                        let rPtr = rBuf.baseAddress! + r * w
                        let cPtr = cBuf.baseAddress! + cRow * w

                        vDSP_vsub(cPtr, 1, rPtr, 1, &rowScratch, 1, vDSP_Length(w))
                        vDSP_vabs(rowScratch, 1, &rowScratch, 1, vDSP_Length(w))
                        var rMad: Float = 0
                        vDSP_sve(rowScratch, 1, &rMad, vDSP_Length(w))
                        madSum += rMad / Float(w)

                        var x = 0
                        while x < w {
                            let rv = Double(rPtr[x])
                            let cv = Double(cPtr[x])
                            refSum += rv
                            curSum += cv
                            refSq += rv * rv
                            curSq += cv * cv
                            dot += rv * cv
                            pxCount += 1
                            x += colStep
                        }

                        usedRows += 1
                        r += strideStep
                    }
                }
            }

            guard usedRows > 0, pxCount > 0 else { return (.greatestFiniteMagnitude, -1, 0) }
            let meanMAD = madSum / Float(usedRows)
            let invN = 1.0 / Double(pxCount)
            let refMean = refSum * invN
            let curMean = curSum * invN
            let refVar = max(0, refSq * invN - refMean * refMean)
            let curVar = max(0, curSq * invN - curMean * curMean)
            let denom = sqrt(refVar * curVar)
            let zncc: Float = denom > 1e-3 ? Float((dot * invN - refMean * curMean) / denom) : 0
            return (meanMAD, zncc, usedRows)
        }

        // First pick best integer shift by MAD (tightest pixel alignment)
        var bestShift = lo
        var bestMAD: Float = .greatestFiniteMagnitude
        var bestZNCC: Float = -1

        for s in lo...hi {
            let res = evaluateOverlap(shift: s)
            guard res.rows > 0 else { continue }
            if res.mad < bestMAD {
                bestMAD = res.mad
                bestZNCC = res.zncc
                bestShift = s
            }
        }

        guard bestMAD <= maxError else { return nil }
        guard bestZNCC >= 0.86 || (bestZNCC >= 0.78 && bestMAD <= 4.0) else { return nil }

        // If shift is sub-threshold and 0-shift matches equally well, treat as unchanged
        if abs(bestShift) < minShiftPixels {
            let zeroRes = evaluateOverlap(shift: 0)
            if zeroRes.mad <= bestMAD + 1.5 {
                return 0
            }
        }

        return bestShift
    }
}

public enum ScrollCaptureRenderer {
    public static func crop(_ image: CGImage, insets: ScrollCropInsets) -> CGImage? {
        if insets.isZero { return image }
        let rect = insets.croppedPixelRect(width: image.width, height: image.height)
        return image.cropping(to: rect)
    }

    public static func applyNativeMacShadow(
        to image: CGImage,
        cornerRadius: CGFloat = 12,
        padding: CGFloat = 34,
        scale: CGFloat = 1.0
    ) -> CGImage? {
        let w = CGFloat(image.width)
        let h = CGFloat(image.height)
        guard w > 4, h > 4 else { return image }

        let s = max(1.0, scale)
        let scaledPad = padding * s
        let scaledRadius = cornerRadius * s
        let canvasW = Int((w + scaledPad * 2).rounded())
        let canvasH = Int((h + scaledPad * 2).rounded())
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil,
                  width: canvasW,
                  height: canvasH,
                  bitsPerComponent: 8,
                  bytesPerRow: canvasW * 4,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            return image
        }

        ctx.clear(CGRect(x: 0, y: 0, width: canvasW, height: canvasH))
        let contentRect = CGRect(x: scaledPad, y: scaledPad, width: w, height: h)
        let effectiveRadius = min(scaledRadius, min(w, h) * 0.15)
        let clipPath = CGPath(roundedRect: contentRect, cornerWidth: effectiveRadius, cornerHeight: effectiveRadius, transform: nil)

        // Authentic macOS window capture drop shadow (scaled for Retina backingScaleFactor)
        ctx.saveGState()
        ctx.setShadow(
            offset: CGSize(width: 0, height: -10 * s),
            blur: 24 * s,
            color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.44)
        )
        ctx.addPath(clipPath)
        ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
        ctx.fillPath()
        ctx.restoreGState()

        ctx.saveGState()
        ctx.addPath(clipPath)
        ctx.clip()
        ctx.draw(image, in: contentRect)
        ctx.restoreGState()

        ctx.saveGState()
        ctx.addPath(clipPath)
        ctx.setStrokeColor(CGColor(red: 0, green: 0, blue: 0, alpha: 0.16))
        ctx.setLineWidth(1.0 * s)
        ctx.strokePath()
        ctx.restoreGState()

        return ctx.makeImage()
    }

    public static func renderFinalImage(
        from stitched: CGImage,
        cropInsets: ScrollCropInsets,
        includeShadow: Bool,
        backingScale: CGFloat = 1.0
    ) -> CGImage? {
        guard let cropped = crop(stitched, insets: cropInsets) else { return nil }
        return includeShadow ? applyNativeMacShadow(to: cropped, scale: backingScale) : cropped
    }

    public static func mergeOCRChunks(_ chunks: [ScrollOCRChunk], keptPixelRange: ClosedRange<Int>) -> String {
        let sorted = chunks
            .filter { $0.endY >= keptPixelRange.lowerBound && $0.startY <= keptPixelRange.upperBound }
            .sorted { $0.startY < $1.startY }

        var mergedLines: [String] = []
        var recentTailWindow: [String] = []

        for chunk in sorted {
            let lines = chunk.text
                .components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            guard !lines.isEmpty else { continue }

            var skipCount = 0
            if !recentTailWindow.isEmpty {
                let maxCheck = min(recentTailWindow.count, lines.count, 5)
                for overlapLen in stride(from: maxCheck, through: 1, by: -1) {
                    let prevSuffix = Array(recentTailWindow.suffix(overlapLen))
                    let curPrefix = Array(lines.prefix(overlapLen))
                    if prevSuffix == curPrefix {
                        skipCount = overlapLen
                        break
                    }
                }
            }

            let additions = lines.dropFirst(skipCount)
            mergedLines.append(contentsOf: additions)
            recentTailWindow = Array(mergedLines.suffix(8))
        }

        return mergedLines.joined(separator: "\n")
    }

    public static func copyToPasteboard(_ image: CGImage) {
        let rep = NSBitmapImageRep(cgImage: image)
        guard let pngData = rep.representation(using: .png, properties: [:]) else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setData(pngData, forType: .png)
    }

    @discardableResult
    public static func export(
        stitchedImage: CGImage,
        includeShadow: Bool,
        cropInsets: ScrollCropInsets,
        formats: Set<ScrollExportFormat>,
        outputDirectory: URL,
        baseName: String? = nil,
        markdownText: String? = nil,
        backingScale: CGFloat = 1.0
    ) throws -> [URL] {
        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        guard let finalImage = renderFinalImage(
            from: stitchedImage,
            cropInsets: cropInsets,
            includeShadow: includeShadow,
            backingScale: backingScale
        ) else {
            throw NSError(domain: "LocalOCR.ScrollCapture", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to render final stitched image"])
        }

        let stamp: String = {
            let fmt = DateFormatter()
            fmt.dateFormat = "yyyyMMdd_HHmmss"
            return fmt.string(from: Date())
        }()
        let stem = (baseName?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? baseName!
            : "LocalOCR_Scroll_\(stamp)"

        var written: [URL] = []

        for format in ScrollExportFormat.allCases where formats.contains(format) {
            let outURL = uniqueURL(in: outputDirectory, stem: stem, ext: format.fileExtension)
            switch format {
            case .png:
                try writeImage(finalImage, type: UTType.png.identifier, properties: [:], to: outURL)
                written.append(outURL)
            case .jpeg:
                let flattened = flattenToWhiteIfNeeded(finalImage)
                try writeImage(flattened, type: UTType.jpeg.identifier, properties: [kCGImageDestinationLossyCompressionQuality: 0.90], to: outURL)
                written.append(outURL)
            case .heic:
                let targetType = UTType.heic.identifier
                if (CGImageDestinationCopyTypeIdentifiers() as? [String])?.contains(targetType) == true {
                    try writeImage(finalImage, type: targetType, properties: [kCGImageDestinationLossyCompressionQuality: 0.88], to: outURL)
                    written.append(outURL)
                }
            case .pdf:
                try writePDF(image: finalImage, backingScale: backingScale, to: outURL)
                written.append(outURL)
            case .markdown:
                if let markdownText, !markdownText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    try markdownText.write(to: outURL, atomically: true, encoding: .utf8)
                    written.append(outURL)
                }
            }
        }

        return written
    }

    private static func uniqueURL(in dir: URL, stem: String, ext: String) -> URL {
        let fm = FileManager.default
        var candidate = dir.appendingPathComponent("\(stem).\(ext)")
        var suffix = 2
        while fm.fileExists(atPath: candidate.path) {
            candidate = dir.appendingPathComponent("\(stem)_\(suffix).\(ext)")
            suffix += 1
        }
        return candidate
    }

    private static func writeImage(
        _ image: CGImage,
        type: String,
        properties: [CFString: Any],
        to url: URL
    ) throws {
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, type as CFString, 1, nil) else {
            throw NSError(domain: "LocalOCR.ScrollCapture", code: 2, userInfo: [NSLocalizedDescriptionKey: "Cannot create destination for \(url.lastPathComponent)"])
        }
        CGImageDestinationAddImage(dest, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            throw NSError(domain: "LocalOCR.ScrollCapture", code: 3, userInfo: [NSLocalizedDescriptionKey: "Failed to finalize \(url.lastPathComponent)"])
        }
    }

    private static func flattenToWhiteIfNeeded(_ image: CGImage) -> CGImage {
        let w = image.width
        let h = image.height
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil,
                  width: w,
                  height: h,
                  bitsPerComponent: 8,
                  bytesPerRow: w * 4,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
              ) else {
            return image
        }
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage() ?? image
    }

    /// Writes a PDF scaled by `backingScale` into PDF points. Captures taller than 14,000 pt are
    /// paginated cleanly into slices <= 12,000 pt so Preview and Acrobat never clip or corrupt them.
    private static func writePDF(image: CGImage, backingScale: CGFloat, to url: URL) throws {
        let scale = max(1.0, backingScale)
        let pageW = CGFloat(image.width) / scale
        let totalPtH = CGFloat(image.height) / scale
        let singlePageLimitPt: CGFloat = 14_000
        let maxSlicePt: CGFloat = 12_000

        var initialMediaBox = CGRect(x: 0, y: 0, width: pageW, height: min(totalPtH, singlePageLimitPt))
        guard let consumer = CGDataConsumer(url: url as CFURL),
              let ctx = CGContext(consumer: consumer, mediaBox: &initialMediaBox, nil) else {
            throw NSError(domain: "LocalOCR.ScrollCapture", code: 4, userInfo: [NSLocalizedDescriptionKey: "Cannot create PDF context"])
        }

        if totalPtH <= singlePageLimitPt {
            var box = CGRect(x: 0, y: 0, width: pageW, height: totalPtH)
            ctx.beginPDFPage([kCGPDFContextMediaBox as String: NSData(bytes: &box, length: MemoryLayout<CGRect>.size)] as CFDictionary)
            ctx.draw(image, in: box)
            ctx.endPDFPage()
        } else {
            let maxSlicePx = max(1, Int((maxSlicePt * scale).rounded(.down)))
            var topPx = 0
            while topPx < image.height {
                let slicePxH = min(maxSlicePx, image.height - topPx)
                let slicePtH = CGFloat(slicePxH) / scale
                if let sliceImg = image.cropping(to: CGRect(x: 0, y: topPx, width: image.width, height: slicePxH)) {
                    var box = CGRect(x: 0, y: 0, width: pageW, height: slicePtH)
                    ctx.beginPDFPage([kCGPDFContextMediaBox as String: NSData(bytes: &box, length: MemoryLayout<CGRect>.size)] as CFDictionary)
                    ctx.draw(sliceImg, in: box)
                    ctx.endPDFPage()
                }
                topPx += slicePxH
            }
        }
        ctx.closePDF()
    }
}
