import CoreGraphics
import Foundation
import PDFKit

// MARK: - PDF Health Inspection Models (Full & Lite shared)

public enum PDFInspectionVerdict: String, Codable, Equatable, Sendable {
    case nativeClean
    case scannedUnOCRd
    case partialOCR
    case dirtyOCR

    public func localizedTitle(_ lang: AppLanguage) -> String {
        switch self {
        case .nativeClean: L10n.t("原生文字层良好", "Clean native text", lang)
        case .scannedUnOCRd: L10n.t("扫描件（无文字层）", "Scanned (no text layer)", lang)
        case .partialOCR: L10n.t("半 OCR（部分缺字）", "Partial OCR (missing pages)", lang)
        case .dirtyOCR: L10n.t("旧版 OCR 错字较多", "Dirty OCR text layer", lang)
        }
    }

    public func localizedAdvice(_ lang: AppLanguage) -> String {
        switch self {
        case .nativeClean:
            L10n.t("可直接无损提取与排版转换", "Ready for clean extraction & conversion", lang)
        case .scannedUnOCRd:
            L10n.t("建议补跑异常页 OCR 或转入批量 OCR", "Run OCR on empty pages or send to Batch OCR", lang)
        case .partialOCR:
            L10n.t("部分页面缺少文字层，建议只补跑缺字页", "Some pages lack text; re-OCR only those pages", lang)
        case .dirtyOCR:
            L10n.t("检测到拆词、数字混字或抖动页眉，建议补跑或深度清洗", "Detected split words, digit noise or jittery headers", lang)
        }
    }
}

public enum PDFPageQualityKind: String, Codable, Equatable, Sendable {
    case cleanText
    case empty
    case dirtyOCR
    case photoPlate
}

public enum PDFInspectionActionChoice: String, Codable, Equatable, Sendable, CaseIterable, Identifiable {
    case reOCRAbnormalPages
    case deepCleanTextLayer
    case sendToBatchOCR

    public var id: String { rawValue }

    public func localizedTitle(_ lang: AppLanguage) -> String {
        switch self {
        case .reOCRAbnormalPages: L10n.t("补跑异常页 OCR", "Re-OCR Abnormal Pages", lang)
        case .deepCleanTextLayer: L10n.t("保留文字层深度清洗", "Deep-Clean Text Layer", lang)
        case .sendToBatchOCR: L10n.t("转入批量 OCR", "Send to Batch OCR", lang)
        }
    }
}

public struct PDFInspectionReport: Codable, Equatable, Sendable {
    public let pageCount: Int
    public let outlineCount: Int
    public let creator: String
    public let producer: String
    public let verdict: PDFInspectionVerdict
    public let healthScore: Int
    public let avgCharsPerPage: Double
    public let emptyPages: [Int]
    public let dirtyPages: [Int]
    public let photoPlatePages: [Int]
    public let embeddedImageCount: Int
    public let estimatedCorruptionRate: Double

    public init(
        pageCount: Int,
        outlineCount: Int = 0,
        creator: String = "",
        producer: String = "",
        verdict: PDFInspectionVerdict,
        healthScore: Int,
        avgCharsPerPage: Double,
        emptyPages: [Int] = [],
        dirtyPages: [Int] = [],
        photoPlatePages: [Int] = [],
        embeddedImageCount: Int = 0,
        estimatedCorruptionRate: Double = 0
    ) {
        self.pageCount = pageCount
        self.outlineCount = outlineCount
        self.creator = creator
        self.producer = producer
        self.verdict = verdict
        self.healthScore = healthScore
        self.avgCharsPerPage = avgCharsPerPage
        self.emptyPages = emptyPages
        self.dirtyPages = dirtyPages
        self.photoPlatePages = photoPlatePages
        self.embeddedImageCount = embeddedImageCount
        self.estimatedCorruptionRate = estimatedCorruptionRate
    }

    public var abnormalPages: [Int] {
        Array(Set(emptyPages).union(dirtyPages)).sorted()
    }

    public var needsUserAttention: Bool {
        verdict != .nativeClean
    }

    /// Formats 1-based page indices into compact human ranges (e.g. "1–3, 12, 191–193").
    public static func compactRangeSummary(_ pages: [Int], maxRanges: Int = 6) -> String {
        let sorted = Array(Set(pages)).sorted()
        guard !sorted.isEmpty else { return "" }
        var ranges: [String] = []
        var start = sorted[0]
        var end = sorted[0]
        for p in sorted.dropFirst() {
            if p == end + 1 {
                end = p
            } else {
                ranges.append(start == end ? "\(start)" : "\(start)–\(end)")
                start = p
                end = p
            }
        }
        ranges.append(start == end ? "\(start)" : "\(start)–\(end)")
        if ranges.count > maxRanges {
            let head = ranges.prefix(maxRanges).joined(separator: ", ")
            return "\(head)…"
        }
        return ranges.joined(separator: ", ")
    }

    public func localizedMetricsSummary(_ lang: AppLanguage) -> String {
        var parts: [String] = []
        if !emptyPages.isEmpty {
            let span = Self.compactRangeSummary(emptyPages)
            parts.append(L10n.t("缺字 \(emptyPages.count) 页 (\(span))", "\(emptyPages.count) empty (\(span))", lang))
        }
        if !dirtyPages.isEmpty {
            let span = Self.compactRangeSummary(dirtyPages, maxRanges: 4)
            parts.append(L10n.t("脏字 \(dirtyPages.count) 页 (\(span))", "\(dirtyPages.count) dirty (\(span))", lang))
        }
        if !photoPlatePages.isEmpty {
            parts.append(L10n.t("图版 \(photoPlatePages.count) 页", "\(photoPlatePages.count) photo plates", lang))
        }
        if embeddedImageCount > 0 && parts.isEmpty {
            parts.append(L10n.t("含 \(embeddedImageCount) 张插图", "\(embeddedImageCount) images", lang))
        }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Inspector & Pure-Swift Coordinate Extractor

public enum PDFDocumentInspector {
    private static let scannerKeywords = [
        "scansnap", "paper capture", "abbyy", "tesseract", "omnipage",
        "clearscan", "adobe capture", "kofax", "iris", "finereader",
    ]

    private static let digitAlphaConfuseRegex = try! NSRegularExpression(
        pattern: #"[A-Za-z][01|!~·\\]+[A-Za-z]|[A-Za-z]+[01|!~·\\]+[A-Za-z]+|\d[A-Za-z]{2,}"#
    )
    private static let protectedModelRegex = try! NSRegularExpression(
        pattern: #"^(?:M[1-9]\w*|A\d{1,2}\w*|H26[45]|AV1|VP9|MP[34]|UTF-?8|UTF-?16|SHA\d*|MD5|PDF|EPUB|X\d{2}|v?\d+(?:\.\d+)+[a-z]?|\d+(?:st|nd|rd|th|px|pt|mm|cm|km|kg|mg|ms|sec|min|hr|KB|MB|GB|TB|kHz|MHz|GHz|dpi|fps|bit|B|K|M|G)|#[0-9A-Fa-f]{3,8}|[0-9]{2,4}s|COVID-?19|3D|2D|4K|8K|1080p|720p|2160p|B2B|B2C|O2O|K8s|i18n|l10n)$"#,
        options: [.caseInsensitive]
    )
    private static let romanNumeralRegex = try! NSRegularExpression(
        pattern: #"^[ivxlcdm]{1,6}$"#,
        options: [.caseInsensitive]
    )
    private static let ocrPageNumRegex = try! NSRegularExpression(
        pattern: #"^[!|lI1iOo0\s\-–—.]{1,5}$"#
    )
    private static let initialTokenRegex = try! NSRegularExpression(
        pattern: #"^[\(\[\"'“‘]*[A-Z]\.[\)\],:;\"'”’]*$"#
    )
    private static let standaloneBulletChars: Set<Character> = Set("·•‣◦▪▫")
    private static let weirdSymbols: Set<Character> = Set("~·|\\`")
    private static let sentenceEndChars: Set<Character> = Set("。！？.!?:;：；”」』\"")

    // MARK: - Unified Inspection Entry (Full PyMuPDF / Lite Pure Swift)

    public static func inspectPDF(
        at url: URL,
        pythonPath: String? = nil,
        scriptPath: String? = nil
    ) -> PDFInspectionReport {
        if let py = pythonPath, let sc = scriptPath,
           FileManager.default.isExecutableFile(atPath: py),
           FileManager.default.fileExists(atPath: sc),
           let report = inspectWithPyMuPDF(at: url, pythonPath: py, scriptPath: sc) {
            return report
        }
        return inspectWithSwiftPDFKit(at: url)
    }

    private struct PyInspectDTO: Decodable {
        let page_count: Int
        let outline_count: Int?
        let creator: String?
        let producer: String?
        let verdict: String
        let health_score: Int
        let avg_chars_per_page: Double
        let empty_pages: [Int]?
        let dirty_pages: [Int]?
        let photo_plate_pages: [Int]?
        let embedded_image_count: Int?
        let estimated_corruption_rate: Double?
    }

    private static func inspectWithPyMuPDF(
        at url: URL,
        pythonPath: String,
        scriptPath: String
    ) -> PDFInspectionReport? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: pythonPath)
        proc.arguments = [scriptPath, "--inspect", url.path]
        let outPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            let data = outPipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            guard proc.terminationStatus == 0 else { return nil }
            let dto = try JSONDecoder().decode(PyInspectDTO.self, from: data)
            let verdict = PDFInspectionVerdict(rawValue: dto.verdict) ?? .nativeClean
            return PDFInspectionReport(
                pageCount: dto.page_count,
                outlineCount: dto.outline_count ?? 0,
                creator: dto.creator ?? "",
                producer: dto.producer ?? "",
                verdict: verdict,
                healthScore: dto.health_score,
                avgCharsPerPage: dto.avg_chars_per_page,
                emptyPages: dto.empty_pages ?? [],
                dirtyPages: dto.dirty_pages ?? [],
                photoPlatePages: dto.photo_plate_pages ?? [],
                embeddedImageCount: dto.embedded_image_count ?? 0,
                estimatedCorruptionRate: dto.estimated_corruption_rate ?? 0
            )
        } catch {
            return nil
        }
    }

    /// Pure-Swift PDF inspection fallback (zero Python, used by Lite and as fallback on Full).
    public static func inspectWithSwiftPDFKit(at url: URL) -> PDFInspectionReport {
        guard let doc = PDFDocument(url: url) else {
            return PDFInspectionReport(
                pageCount: 0,
                verdict: .scannedUnOCRd,
                healthScore: 0,
                avgCharsPerPage: 0
            )
        }
        let count = doc.pageCount
        let attrs = doc.documentAttributes ?? [:]
        let creator = (attrs[PDFDocumentAttribute.creatorAttribute] as? String) ?? ""
        let producer = (attrs[PDFDocumentAttribute.producerAttribute] as? String) ?? ""
        let outlineCount = countOutlineItems(doc.outlineRoot)

        var emptyPages: [Int] = []
        var dirtyPages: [Int] = []
        var totalChars = 0
        var nonEmptyChars: [Int] = []
        var noiseSum = 0.0
        var splitSum = 0.0
        var textPages = 0

        for idx in 0..<count {
            let text = doc.page(at: idx)?.string ?? ""
            let metrics = computeTextMetrics(text)
            totalChars += metrics.charCount
            if metrics.charCount > 0 { nonEmptyChars.append(metrics.charCount) }
            if metrics.charCount < 30 {
                emptyPages.append(idx + 1)
            } else {
                textPages += 1
                noiseSum += metrics.noiseScore
                splitSum += metrics.splitRatio
                if metrics.noiseScore >= 0.045 || metrics.splitRatio >= 0.030 {
                    dirtyPages.append(idx + 1)
                }
            }
        }

        let avgChars = count > 0 ? Double(totalChars) / Double(count) : 0
        let avgNonEmpty = nonEmptyChars.isEmpty ? 0 : Double(nonEmptyChars.reduce(0, +)) / Double(nonEmptyChars.count)
        let emptyRatio = Double(emptyPages.count) / Double(max(1, count))
        let dirtyRatio = Double(dirtyPages.count) / Double(max(1, count))
        let isPicktypeRepaired = producer.lowercased().contains("picktype")
        let isScanner = !isPicktypeRepaired && scannerKeywords.contains { "\(creator) \(producer)".lowercased().contains($0) }

        let verdict: PDFInspectionVerdict
        if count == 0 || emptyRatio >= 0.65 || (avgNonEmpty < 30 && !emptyPages.isEmpty) {
            verdict = .scannedUnOCRd
        } else if emptyRatio >= 0.10 || emptyPages.count >= 3 {
            verdict = .partialOCR
        } else if dirtyRatio >= 0.06
            || (dirtyPages.count >= 5 && dirtyRatio >= 0.015)
            || (isScanner && dirtyPages.count >= 5 && dirtyRatio >= 0.012) {
            verdict = .dirtyOCR
        } else {
            verdict = .nativeClean
        }

        let avgNoise = textPages > 0 ? noiseSum / Double(textPages) : 0
        let avgSplit = textPages > 0 ? splitSum / Double(textPages) : 0
        let corruption = min(1.0, max(avgNoise + avgSplit * 0.5, dirtyRatio * 0.7))
        let penalty = emptyRatio * 70.0
            + min(22.0, dirtyRatio * 80.0 + Double(dirtyPages.count) * 0.8)
            + min(35.0, corruption * 260.0)
            + ((isScanner && !dirtyPages.isEmpty) ? 6.0 : 0.0)
        let rawScore = Int((100.0 - penalty).rounded())
        let score: Int
        switch verdict {
        case .scannedUnOCRd: score = max(0, min(25, rawScore))
        case .partialOCR: score = max(15, min(75, rawScore))
        case .dirtyOCR: score = max(20, min(82, rawScore))
        case .nativeClean: score = max(83, min(100, rawScore))
        }

        return PDFInspectionReport(
            pageCount: count,
            outlineCount: outlineCount,
            creator: creator,
            producer: producer,
            verdict: verdict,
            healthScore: score,
            avgCharsPerPage: (avgChars * 100).rounded() / 100,
            emptyPages: emptyPages,
            dirtyPages: dirtyPages,
            photoPlatePages: [],
            embeddedImageCount: 0,
            estimatedCorruptionRate: (corruption * 10000).rounded() / 10000
        )
    }

    private static func countOutlineItems(_ node: PDFOutline?) -> Int {
        guard let node else { return 0 }
        var total = 0
        for i in 0..<node.numberOfChildren {
            if let child = node.child(at: i) {
                total += 1 + countOutlineItems(child)
            }
        }
        return total
    }

    private static func computeTextMetrics(_ text: String) -> (charCount: Int, noiseScore: Double, splitRatio: Double) {
        let nonWS = text.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) }.count
        guard nonWS > 0 else { return (0, 0, 0) }
        let tokens = text.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard !tokens.isEmpty else { return (nonWS, 0, 0) }

        var noisy = 0
        var weirdChars = 0
        var singleLetters = 0
        var alphaTokens = 0
        let trimPunct = CharacterSet.punctuationCharacters

        for tok in tokens {
            if tok.allSatisfy({ standaloneBulletChars.contains($0) }) { continue }
            let rawRange = NSRange(tok.startIndex..<tok.endIndex, in: tok)
            if initialTokenRegex.firstMatch(in: tok, range: rawRange) != nil {
                alphaTokens += 1
                continue
            }
            let s = tok.trimmingCharacters(in: trimPunct)
            guard !s.isEmpty, !s.allSatisfy({ standaloneBulletChars.contains($0) }) else { continue }
            if s.allSatisfy({ $0.isASCII && $0.isLetter }) {
                alphaTokens += 1
                if s.count == 1 && s != "a" && s != "A" && s != "I" {
                    singleLetters += 1
                }
                continue
            }
            let r = NSRange(s.startIndex..<s.endIndex, in: s)
            if protectedModelRegex.firstMatch(in: s, range: r) != nil { continue }
            let sForWeird = String(s.drop(while: { standaloneBulletChars.contains($0) }))
            let wCount = sForWeird.filter { weirdSymbols.contains($0) }.count
            if wCount > 0 {
                weirdChars += wCount
                noisy += 1
                continue
            }
            if digitAlphaConfuseRegex.firstMatch(in: s, range: r) != nil {
                noisy += 1
            }
        }
        let noise = min(1.0, (Double(noisy) + Double(weirdChars) * 0.5) / Double(max(1, tokens.count)))
        let split = alphaTokens >= 12 ? min(1.0, Double(singleLetters) / Double(alphaTokens)) : 0.0
        return (nonWS, noise, split)
    }

    // MARK: - Pure-Swift Coordinate PDF Extraction (Lite & Full Fallback)

    private struct SwiftPDFLine {
        let pageIdx: Int
        let text: String
        let minX: CGFloat
        let maxX: CGFloat
        let midYFromTopFrac: CGFloat
        let yFromTop: CGFloat
        let fontSize: CGFloat
    }

    public static func extractPDFWithCoordinatesSwift(
        at url: URL,
        skipHeadersFooters: Bool = true,
        pageOverrides: [Int: String] = [:],
        mediaDir: URL? = nil,
        embedPhotoPlates: Bool = false,
        photoPlatePages: Set<Int> = [],
        mediaPrefix: String = "media"
    ) -> (markdown: String, pageCount: Int, avgCharsPerPage: Double, headersRemoved: Int) {
        guard let doc = PDFDocument(url: url) else {
            return ("", 0, 0, 0)
        }
        let count = doc.pageCount
        guard count > 0 else { return ("", 0, 0, 0) }

        let extractedFiguresByPage: [Int: [ExtractedPDFFigure]] = {
            guard let mediaDir else { return [:] }
            return PDFMediaExtractor.extractEmbeddedImages(
                at: url,
                mediaDir: mediaDir,
                mediaPrefix: mediaPrefix,
                maxEdge: 1600,
                embedPhotoPlates: embedPhotoPlates,
                photoPlatePages: photoPlatePages
            )
        }()

        var rawPages: [[SwiftPDFLine]] = []
        var totalChars = 0
        for i in 0..<count {
            let page1 = i + 1
            if let override = pageOverrides[page1] {
                totalChars += override.count
                rawPages.append([])
                continue
            }
            guard let page = doc.page(at: i) else {
                rawPages.append([])
                continue
            }
            let lines = extractCoordinateLines(from: page, pageIdx: i)
            totalChars += lines.reduce(0) { $0 + $1.text.count }
            rawPages.append(lines)
        }

        // Top/bottom 10% fuzzy header/footer clustering
        let hfClusters = skipHeadersFooters ? findFuzzyHFClusters(pages: rawPages) : []
        var headersRemoved = 0

        var allFontSizes: [CGFloat] = []
        var allGaps: [CGFloat] = []
        var filteredPages: [[SwiftPDFLine]] = []
        for lines in rawPages {
            var kept: [SwiftPDFLine] = []
            var prev: SwiftPDFLine?
            for ln in lines {
                let isEdge = (ln.midYFromTopFrac <= 0.11 || ln.midYFromTopFrac >= 0.89)
                if skipHeadersFooters && isEdge {
                    if isPageNumberLike(ln.text) {
                        headersRemoved += 1
                        continue
                    }
                    if !hfClusters.isEmpty && ln.text.count <= 90 && matchesHFCluster(ln.text, clusters: hfClusters) {
                        headersRemoved += 1
                        continue
                    }
                }
                if ln.fontSize > 0 { allFontSizes.append(ln.fontSize) }
                if let p = prev, ln.yFromTop > p.yFromTop {
                    let gap = ln.yFromTop - p.yFromTop
                    if gap >= 4 && gap <= 48 { allGaps.append(gap) }
                }
                kept.append(ln)
                prev = ln
            }
            filteredPages.append(kept)
        }

        allFontSizes.sort()
        allGaps.sort()
        let medianFontSize: CGFloat = allFontSizes.isEmpty ? 11.0 : allFontSizes[allFontSizes.count / 2]
        let medianGap: CGFloat = allGaps.isEmpty ? (medianFontSize * 1.25) : allGaps[allGaps.count / 2]
        let headingThresh = medianFontSize * 1.25
        let indentThresh = max(8.0, 0.75 * medianFontSize)

        // Build native PDF outline lookup if present
        var tocByPage: [Int: [(level: Int, title: String)]] = [:]
        var hasNativeOutline = false
        if let root = doc.outlineRoot {
            Self.collectPDFOutline(root, level: 1, in: doc, into: &tocByPage)
            hasNativeOutline = !tocByPage.isEmpty
        }
        var contentsPages = Set<Int>()
        if !hasNativeOutline {
            let parsed = detectPrintedContentsAndAnchor(rawPages: rawPages, photoPlatePages: photoPlatePages)
            tocByPage = parsed.tocByPage
            contentsPages = parsed.contentsPages
        }
        let isLatinDominant = isLatinDominantDocument(rawPages)

        var blocks: [String] = []
        var blockIsHeading: [Bool] = []
        var seenTopHeading = false

        for pageIdx in 0..<count {
            let page1 = pageIdx + 1
            if let override = pageOverrides[page1] {
                let trimmed = override.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    blocks.append(trimmed)
                    blockIsHeading.append(trimmed.hasPrefix("#"))
                }
                continue
            }
            let kept = filteredPages[pageIdx]
            var pageFigs = extractedFiguresByPage[page1] ?? []
            guard !kept.isEmpty || !pageFigs.isEmpty else { continue }

            let isPhotoPlate = photoPlatePages.contains(page1)
            // Handle full-page photo plate replacement when enabled
            if embedPhotoPlates && isPhotoPlate,
               let plateIdx = pageFigs.firstIndex(where: { $0.isPhotoPlate }) {
                let capText = kept.map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                    .joined(separator: " ")
                    .prefix(200)
                let cleanedCap = String(capText).replacingOccurrences(of: "[", with: "\\[").replacingOccurrences(of: "]", with: "\\]")
                blocks.append("![\(cleanedCap)](\(pageFigs[plateIdx].relativePath))")
                blockIsHeading.append(true)
                continue
            }
            if isPhotoPlate {
                let plateText = kept.map { cleanHeadingArtifacts($0.text) }.filter { !$0.isEmpty }.joined(separator: " ")
                if !plateText.isEmpty {
                    blocks.append(plateText)
                    blockIsHeading.append(false)
                }
                continue
            }
            if contentsPages.contains(pageIdx) {
                if pageIdx == contentsPages.min() {
                    blocks.append("# Contents")
                    blockIsHeading.append(true)
                }
                let rows = kept.map { cleanHeadingArtifacts($0.text) }.filter {
                    !$0.isEmpty && !isContentsHeaderLine($0)
                }
                if !rows.isEmpty {
                    blocks.append(rows.joined(separator: "\n"))
                    blockIsHeading.append(false)
                }
                continue
            }

            // Spatial caption binding for native embedded figures
            var consumedCaptionLines = Set<Int>()
            if !pageFigs.isEmpty && !kept.isEmpty {
                let pageH = max(1.0, doc.page(at: pageIdx)?.bounds(for: .mediaBox).height ?? 842.0)
                for fIdx in pageFigs.indices {
                    if pageFigs[fIdx].isPhotoPlate { continue }
                    let fig = pageFigs[fIdx]
                    let fw = max(1.0, fig.maxX - fig.minX)
                    var bestIdx: Int?
                    var bestScore = CGFloat.infinity
                    for (lIdx, ln) in kept.enumerated() {
                        if consumedCaptionLines.contains(lIdx) { continue }
                        let t = ln.text.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !t.isEmpty, t.count <= 180 else { continue }
                        let lw = max(1.0, ln.maxX - ln.minX)
                        let overlapX = min(fig.maxX, ln.maxX) - max(fig.minX, ln.minX)
                        guard overlapX > 0, (overlapX / min(fw, lw)) >= 0.25 else { continue }
                        let isBelow = ln.yFromTop >= fig.bottomYFromTop - 8.0 && (ln.yFromTop - fig.bottomYFromTop) <= 0.08 * pageH
                        let isAbove = fig.yFromTop >= ln.yFromTop - 8.0 && (fig.yFromTop - ln.yFromTop) <= 0.05 * pageH
                        guard isBelow || isAbove else { continue }
                        let vDist = isBelow ? max(0, ln.yFromTop - fig.bottomYFromTop) : max(0, fig.yFromTop - ln.yFromTop)
                        let hasCapPrefix = t.range(of: #"^(?:fig(?:ure)?\.?|photo|plate|illustration|chart|table|image|图|表|插图)\s*[\dA-Za-z\-.:]*"#, options: [.regularExpression, .caseInsensitive]) != nil
                        let isSmaller = ln.fontSize > 0 && ln.fontSize <= medianFontSize * 0.96
                        let isShort = t.count <= 100
                        guard hasCapPrefix || isSmaller || (isShort && !endsWithSentenceTerminator(t)) || (isShort && isBelow && vDist <= 0.035 * pageH) else { continue }
                        let score = vDist + (isBelow ? 0 : 20) - (hasCapPrefix ? 18 : 0)
                        if score < bestScore {
                            bestScore = score
                            bestIdx = lIdx
                        }
                    }
                    if let bestIdx {
                        consumedCaptionLines.insert(bestIdx)
                        let cleanCap = kept[bestIdx].text.trimmingCharacters(in: .whitespacesAndNewlines)
                            .replacingOccurrences(of: "[", with: "\\[")
                            .replacingOccurrences(of: "]", with: "\\]")
                        pageFigs[fIdx].caption = cleanCap
                    }
                }
            }
            pageFigs.sort { $0.yFromTop < $1.yFromTop }
            var figCursor = 0

            let x0s = kept.filter { $0.text.count >= 18 }.map(\.minX).sorted()
            let x1s = kept.filter { $0.text.count >= 18 }.map(\.maxX).sorted()
            let pageLeftX: CGFloat = x0s.count >= 4 ? x0s[Int(Double(x0s.count) * 0.15)] : (x0s.first ?? 0)
            let pageRightX: CGFloat = x1s.count >= 4 ? x1s[Int(Double(x1s.count) * 0.90)] : (x1s.last ?? 500)
            let pageBodyW = max(120.0, pageRightX - pageLeftX)

            let pageAnchors = tocByPage[pageIdx] ?? []
            var usedAnchorIndices = Set<Int>()
            let totalTOCEntries = tocByPage.values.reduce(0) { $0 + $1.count }
            let suppressHeuristic = (totalTOCEntries >= 6)

            var prevLine: SwiftPDFLine?
            var idxInPage = 0
            while idxInPage < kept.count {
                if consumedCaptionLines.contains(idxInPage) {
                    idxInPage += 1
                    continue
                }
                let ln = kept[idxInPage]
                while figCursor < pageFigs.count && pageFigs[figCursor].yFromTop <= ln.yFromTop {
                    let fig = pageFigs[figCursor]
                    blocks.append("![\(fig.caption)](\(fig.relativePath))")
                    blockIsHeading.append(true)
                    prevLine = nil
                    figCursor += 1
                }
                let txt = cleanHeadingArtifacts(ln.text)
                guard !txt.isEmpty else {
                    idxInPage += 1
                    continue
                }

                // 1) TOC anchor match (single line or merged 2-3 consecutive lines)
                if !pageAnchors.isEmpty && txt.count <= 100 {
                    var spanCands: [(text: String, adv: Int)] = [(txt, 1)]
                    var comb = txt
                    for step in 1...2 {
                        let nxtI = idxInPage + step
                        guard nxtI < kept.count, !consumedCaptionLines.contains(nxtI) else { break }
                        let nxtLn = kept[nxtI]
                        if (nxtLn.yFromTop - kept[nxtI - 1].yFromTop) > max(ln.fontSize, nxtLn.fontSize, 12.0) * 2.5 { break }
                        if nxtLn.fontSize >= medianFontSize * 1.15 || isStandaloneChapterNumber(comb) != nil {
                            comb = mergeHeadingTexts(comb, cleanHeadingArtifacts(nxtLn.text))
                            spanCands.append((comb, step + 1))
                        } else {
                            break
                        }
                    }
                    var matched: (lvl: Int, title: String, adv: Int)?
                    for (aIdx, anchor) in pageAnchors.enumerated() where !usedAnchorIndices.contains(aIdx) {
                        let normAnchor = normalizeHFKey(anchor.title).lowercased()
                        for cand in spanCands.reversed() {
                            let normCand = normalizeHFKey(cand.text).lowercased()
                            if !normCand.isEmpty && !normAnchor.isEmpty &&
                                (normCand == normAnchor || normalizedSimilarity(normCand, normAnchor) >= 0.78) {
                                matched = (anchor.level, anchor.title, cand.adv)
                                usedAnchorIndices.insert(aIdx)
                                break
                            }
                        }
                        if matched != nil { break }
                    }
                    if let m = matched {
                        seenTopHeading = true
                        let hashes = String(repeating: "#", count: max(1, min(3, m.lvl)))
                        blocks.append("\(hashes) \(m.title)")
                        blockIsHeading.append(true)
                        prevLine = kept[idxInPage + m.adv - 1]
                        idxInPage += m.adv
                        continue
                    }
                }

                // 2) Strict-gated heuristic heading with multi-line merging
                let vGapHere = prevLine.map { ln.yFromTop - $0.yFromTop } ?? 999.0
                let isHeading = !suppressHeuristic
                    && ln.fontSize >= headingThresh
                    && isValidHeadingCandidate(
                        txt,
                        fontSize: ln.fontSize,
                        medianFontSize: medianFontSize,
                        x0: ln.minX,
                        pageLeftX: pageLeftX,
                        verticalGap: vGapHere,
                        medianLineGap: medianGap,
                        isLatinDominant: isLatinDominant
                    )
                if isHeading {
                    var merged = txt
                    var adv = 1
                    while idxInPage + adv < kept.count && adv <= 2 {
                        let nxtI = idxInPage + adv
                        if consumedCaptionLines.contains(nxtI) { break }
                        let nxtLn = kept[nxtI]
                        let nxtTxt = cleanHeadingArtifacts(nxtLn.text)
                        if nxtTxt.isEmpty { break }
                        let gapToNxt = nxtLn.yFromTop - kept[nxtI - 1].yFromTop
                        if gapToNxt <= max(ln.fontSize, nxtLn.fontSize) * 2.4
                            && nxtLn.fontSize >= headingThresh * 0.92
                            && isValidHeadingCandidate(
                                nxtTxt,
                                fontSize: nxtLn.fontSize,
                                medianFontSize: medianFontSize,
                                x0: nxtLn.minX,
                                pageLeftX: pageLeftX,
                                verticalGap: 999.0,
                                medianLineGap: medianGap,
                                isLatinDominant: isLatinDominant
                            ) {
                            merged = mergeHeadingTexts(merged, nxtTxt)
                            adv += 1
                        } else {
                            break
                        }
                    }
                    let isBareNumber = isStandaloneChapterNumber(merged) != nil &&
                        merged.range(of: #"^(?:Chapter|Part|Section|Appendix|第)"#, options: [.regularExpression, .caseInsensitive]) == nil
                    if !isBareNumber {
                        let prefix = seenTopHeading ? "## " : "# "
                        seenTopHeading = true
                        blocks.append("\(prefix)\(merged)")
                        blockIsHeading.append(true)
                        prevLine = kept[idxInPage + adv - 1]
                        idxInPage += adv
                        continue
                    }
                }

                let isIndented = (ln.minX - pageLeftX) > indentThresh
                let isList = isListMarkerLine(txt)

                if idxInPage == 0, !blocks.isEmpty, !blockIsHeading.last! {
                    if !isIndented && !isList && !endsWithSentenceTerminator(blocks.last!) {
                        blocks[blocks.count - 1] = joinWrappedPDFLines(blocks[blocks.count - 1], txt)
                        prevLine = ln
                        idxInPage += 1
                        continue
                    }
                    blocks.append(txt)
                    blockIsHeading.append(false)
                    prevLine = ln
                    idxInPage += 1
                    continue
                }

                if let prev = prevLine, !blocks.isEmpty, !blockIsHeading.last! {
                    let gap = ln.yFromTop - prev.yFromTop
                    let largeGap = gap > (1.38 * medianGap)
                    let prevShort = prev.maxX < (pageRightX - 0.16 * pageBodyW)
                    let prevEnded = endsWithSentenceTerminator(blocks.last!)

                    if largeGap || isIndented || isList || isListMarkerLine(blocks.last!) || (prevShort && prevEnded) {
                        blocks.append(txt)
                        blockIsHeading.append(false)
                    } else {
                        blocks[blocks.count - 1] = joinWrappedPDFLines(blocks[blocks.count - 1], txt)
                    }
                } else {
                    blocks.append(txt)
                    blockIsHeading.append(false)
                }
                prevLine = ln
                idxInPage += 1
            }
            while figCursor < pageFigs.count {
                let fig = pageFigs[figCursor]
                blocks.append("![\(fig.caption)](\(fig.relativePath))")
                blockIsHeading.append(true)
                figCursor += 1
            }
        }

        let avg = Double(totalChars) / Double(count)
        return (blocks.joined(separator: "\n\n"), count, avg, headersRemoved)
    }

    // MARK: - Industrial TOC & Heading Helpers (Shared by Full Fallback & Lite)

    public static func cleanHeadingArtifacts(_ text: String) -> String {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return "" }
        s = s.replacingOccurrences(of: #"\\\(\s*\^?\{?[^)]{1,8}\}?\s*\\\)"#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\(\s*\\?\^?\{?\s*[*†‡\d]{1,4}\s*\}?\s*\)"#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\$\s*\^?\{?[*†‡\d]{1,6}\}?\s*\$"#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\\?\^\{[^}]{1,8}\}"#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\(\s*\)"#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        s = s.replacingOccurrences(of: #"(?<=[A-Za-z0-9\p{Han}])[†‡*]+$"#, with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        if s.hasSuffix("\\") {
            s = String(s.dropLast()).trimmingCharacters(in: .whitespaces)
        }
        return s
    }

    private static func isCJKChar(_ ch: Character) -> Bool {
        for scalar in ch.unicodeScalars {
            let v = scalar.value
            if (0x3040...0x30FF).contains(v) || (0x31F0...0x31FF).contains(v) ||
               (0x3400...0x4DBF).contains(v) || (0x4E00...0x9FFF).contains(v) || (0xF900...0xFAFF).contains(v) {
                return true
            }
        }
        return false
    }

    private static func isPureCJKFragment(_ text: String) -> Bool {
        let compact = text.filter { !$0.isWhitespace }
        guard !compact.isEmpty, compact.count <= 3 else { return false }
        return compact.allSatisfy { isCJKChar($0) }
    }

    public static func isStandaloneChapterNumber(_ text: String) -> String? {
        let t = cleanHeadingArtifacts(text)
        guard !t.isEmpty, t.count <= 40 else { return nil }
        if t.range(of: #"^\d{1,3}\.?$"#, options: .regularExpression) != nil {
            return t.hasSuffix(".") ? String(t.dropLast()) : t
        }
        if t.range(of: #"^[IVXLCDM]{1,5}\.?$"#, options: .regularExpression) != nil {
            return t.hasSuffix(".") ? String(t.dropLast()) : t
        }
        if t.range(of: #"^(?:(?:Chapter|Part|Section|Appendix|Book)\s+[\dIVXLCDM]+:?|第[一二三四五六七八九十百千万\d]+[章节篇部卷回][:：]?)$"#, options: [.regularExpression, .caseInsensitive]) != nil {
            return t
        }
        return nil
    }

    public static func mergeHeadingTexts(_ first: String, _ second: String) -> String {
        let a = cleanHeadingArtifacts(first)
        let b = cleanHeadingArtifacts(second)
        if a.isEmpty { return b }
        if b.isEmpty { return a }
        if a.range(of: #"^(?:\d{1,3}|[IVXLCDM]{1,5})\.?$"#, options: .regularExpression) != nil {
            let core = a.hasSuffix(".") ? String(a.dropLast()) : a
            return "\(core). \(b)"
        }
        if a.hasSuffix(":") || a.hasSuffix("：") {
            return "\(a) \(b)"
        }
        if let lastA = a.last, let firstB = b.first, (isCJKChar(lastA) || isCJKChar(firstB)) {
            if a.range(of: #"^(?:Chapter|Part|Section|Appendix|Book)\s+"#, options: [.regularExpression, .caseInsensitive]) != nil {
                return "\(a) \(b)"
            }
            return "\(a)\(b)"
        }
        return "\(a) \(b)"
    }

    private static func balanceTitleQuotes(_ title: String, isNumbered: Bool = false) -> String {
        let t = title.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return t }
        var prefix = ""
        var core = t
        if let m = t.range(of: #"^\d{1,3}\.\s+"#, options: .regularExpression) {
            prefix = String(t[m])
            core = String(t[m.upperBound...]).trimmingCharacters(in: .whitespaces)
        }
        let openCnt = core.filter { $0 == "\u{201C}" }.count
        let closeCnt = core.filter { $0 == "\u{201D}" }.count
        let straightCnt = core.filter { $0 == "\"" }.count
        let hasPrefix = isNumbered || !prefix.isEmpty
        if straightCnt == 1 && openCnt == 0 && closeCnt == 0 {
            if core.hasSuffix("\"") && !core.hasPrefix("\"") {
                core = hasPrefix ? ("\u{201C}" + core.dropLast().trimmingCharacters(in: .whitespaces) + "\u{201D}") : String(core.dropLast()).trimmingCharacters(in: .whitespaces)
            } else if core.hasPrefix("\"") && !core.hasSuffix("\"") {
                core = String(core.dropFirst()).trimmingCharacters(in: .whitespaces)
            }
        } else if openCnt == 0 && closeCnt == 1 && straightCnt == 0 && core.hasSuffix("\u{201D}") {
            core = hasPrefix ? ("\u{201C}" + core) : String(core.dropLast()).trimmingCharacters(in: .whitespaces)
        } else if openCnt == 1 && closeCnt == 0 && straightCnt == 0 && core.hasPrefix("\u{201C}") {
            core = String(core.dropFirst()).trimmingCharacters(in: .whitespaces)
        }
        return (prefix + core).trimmingCharacters(in: .whitespaces)
    }

    private static let dialogueVerbRegex = try! NSRegularExpression(
        pattern: #"\b(?:asked|said|snapped|replied|explained|told|whispered|shouted|continued|added)\b"#,
        options: [.caseInsensitive]
    )
    private static let internalSentenceSplitRegex = try! NSRegularExpression(
        pattern: #"[.!?]["”’'\)]?\s+[A-Za-z"“‘]"#
    )
    private static let abbrevEndRegex = try! NSRegularExpression(
        pattern: #"(?:\b(?:Mr|Mrs|Ms|Dr|St|Jr|Sr|vs|No|Ch|Pt|Vol|Inc|Co|Ltd)|\bU\.S|\bU\.K|\b[A-Z])\.$"#,
        options: [.caseInsensitive]
    )

    private static func hasInternalSentenceBoundary(_ text: String) -> Bool {
        let body = text.replacingOccurrences(of: #"^\d{1,3}\.\s+"#, with: "", options: .regularExpression)
        let ns = body as NSString
        let matches = internalSentenceSplitRegex.matches(in: body, range: NSRange(location: 0, length: ns.length))
        for m in matches {
            let prefixLen = min(ns.length, m.range.location + 1)
            let prefix = ns.substring(to: prefixLen)
            if abbrevEndRegex.firstMatch(in: prefix, range: NSRange(location: 0, length: (prefix as NSString).length)) != nil {
                continue
            }
            return true
        }
        return false
    }

    private static func isTableDumpRow(_ text: String) -> Bool {
        let trimChars = CharacterSet.punctuationCharacters.union(.whitespaces).union(CharacterSet(charactersIn: "/"))
        let words = text.split(whereSeparator: { $0.isWhitespace })
            .map { $0.trimmingCharacters(in: trimChars) }
            .filter { !$0.isEmpty && $0.contains(where: { $0.isLetter }) }
        guard words.count >= 10 else { return false }
        let titleCase = words.filter { $0.count >= 2 && ($0.first?.isASCII == true) && ($0.first?.isUppercase == true) }.count
        let shortCols = words.filter { $0.count <= 12 }.count
        if titleCase >= 6 && Double(shortCols) / Double(words.count) >= 0.75 {
            let stops: Set<String> = ["the", "of", "and", "in", "to", "a", "for", "on", "with", "at", "by", "from", "as", "vs"]
            let stopCount = words.filter { stops.contains($0.lowercased()) }.count
            return stopCount <= 1
        }
        return false
    }

    private static func isAllCapsRunningHeader(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty, t.count <= 70 else { return false }
        let letters = t.filter { $0.isASCII && $0.isLetter }
        guard letters.count >= 3 else { return false }
        let upper = letters.filter(\.isUppercase).count
        return Double(upper) / Double(letters.count) >= 0.85
    }

    private static func stripRunningHeadersForTOC(_ pages: [[SwiftPDFLine]]) -> [[SwiftPDFLine]] {
        let allSizes = pages.flatMap { $0.map(\.fontSize) }.filter { $0 > 0 }.sorted()
        let medFS: CGFloat = allSizes.isEmpty ? 11.0 : allSizes[allSizes.count / 2]
        let hfClusters = findFuzzyHFClusters(pages: pages)
        return pages.map { lines in
            lines.filter { ln in
                let t = ln.text.trimmingCharacters(in: .whitespaces)
                if ln.midYFromTopFrac <= 0.11 || ln.midYFromTopFrac >= 0.89 {
                    if isPageNumberLike(t) { return false }
                    if !hfClusters.isEmpty && matchesHFCluster(t, clusters: hfClusters) && (ln.fontSize <= 0 || ln.fontSize <= medFS * 1.25) {
                        return false
                    }
                    if ln.midYFromTopFrac <= 0.11 && isAllCapsRunningHeader(t) && (ln.fontSize <= 0 || ln.fontSize <= medFS * 1.18) {
                        return false
                    }
                }
                return true
            }
        }
    }

    public static func isValidHeadingCandidate(
        _ text: String,
        fontSize: CGFloat = 0,
        medianFontSize: CGFloat = 11,
        x0: CGFloat = 0,
        pageLeftX: CGFloat = 0,
        verticalGap: CGFloat = 999,
        medianLineGap: CGFloat = 14,
        isLatinDominant: Bool = false
    ) -> Bool {
        let t = cleanHeadingArtifacts(text)
        guard !t.isEmpty, t.count <= 90 else { return false }
        guard t.range(of: #"[A-Za-z0-9\p{Han}]"#, options: .regularExpression) != nil else { return false }
        if t.range(of: #"^(?:1[5-9]|20)\d{2}$"#, options: .regularExpression) != nil { return false }
        if t.hasSuffix("-") || t.hasSuffix("\u{2013}") { return false }
        let badEnds = CharacterSet(charactersIn: ".。,，;；?？!！")
        if let last = t.unicodeScalars.last, badEnds.contains(last) { return false }
        if t.hasSuffix(":") || t.hasSuffix("：") {
            let core = String(t.dropLast()).trimmingCharacters(in: .whitespaces)
            guard !core.isEmpty, core.count <= 48 else { return false }
            if let f = core.first, f.isASCII, f.isLowercase { return false }
        }
        if let f = t.first, f.isASCII, f.isLowercase {
            let secondIsUpper = t.count >= 2 && t[t.index(after: t.startIndex)].isASCII && t[t.index(after: t.startIndex)].isUppercase
            if !secondIsUpper { return false }
        }
        if hasInternalSentenceBoundary(t) { return false }
        if (t.contains("\"") || t.contains("\u{201C}") || t.contains("\u{201D}")) &&
            dialogueVerbRegex.firstMatch(in: t, range: NSRange(location: 0, length: (t as NSString).length)) != nil {
            return false
        }
        let latinWords = t.split(whereSeparator: { $0.isWhitespace }).filter { w in w.contains { $0.isASCII && $0.isLetter } }
        if latinWords.count >= 9 {
            let stripOpen = CharacterSet(charactersIn: "\"\u{201C}\u{2018}([")
            let lowerAfter = latinWords.dropFirst().filter { w in
                let trimmed = String(w).trimmingCharacters(in: stripOpen)
                return trimmed.first.map { $0.isASCII && $0.isLowercase } ?? false
            }.count
            if Double(lowerAfter) / Double(max(1, latinWords.count - 1)) >= 0.55 {
                return false
            }
        }
        if isTableDumpRow(t) { return false }
        if isLatinDominant && isPureCJKFragment(t) { return false }
        let hasExplicitPrefix = isStandaloneChapterNumber(t) != nil ||
            t.range(of: #"^\d{1,3}\.\s+[A-Z\p{Han}]"#, options: .regularExpression) != nil
        if !hasExplicitPrefix && medianFontSize > 0 && fontSize > 0 &&
            fontSize < medianFontSize * 1.45 &&
            abs(x0 - pageLeftX) <= 6.0 &&
            verticalGap < medianLineGap * 1.35 {
            return false
        }
        return true
    }

    private static func isLatinDominantDocument(_ pages: [[SwiftPDFLine]]) -> Bool {
        var latin = 0
        var cjk = 0
        for pg in pages {
            for ln in pg {
                for ch in ln.text {
                    if ch.isASCII && ch.isLetter {
                        latin += 1
                    } else if isCJKChar(ch) {
                        cjk += 1
                    }
                }
            }
        }
        return latin >= 300 && (Double(cjk) / Double(max(1, latin + cjk))) < 0.02
    }

    private static func isContentsHeaderLine(_ text: String) -> Bool {
        let key = text.lowercased().filter { $0.isLetter || isCJKChar($0) }
        guard !key.isEmpty, key.count <= 20 else { return false }
        let cjkKeys = ["\u{76EE}\u{5F55}", "\u{76EE}\u{9304}", "\u{76EE}\u{6B21}"]
        if ["contents", "tableofcontents"].contains(key) || cjkKeys.contains(key) { return true }
        if key.allSatisfy(\.isASCII), (6...12).contains(key.count) {
            return normalizedSimilarity(key, "contents") >= 0.80
        }
        return false
    }

    private static func collectPDFOutline(
        _ node: PDFOutline,
        level: Int,
        in doc: PDFDocument,
        into map: inout [Int: [(level: Int, title: String)]]
    ) {
        if let label = node.label.map(cleanHeadingArtifacts), !label.isEmpty,
           let dest = node.destination, let page = dest.page {
            let pIdx = doc.index(for: page)
            if pIdx >= 0 && pIdx < doc.pageCount {
                map[pIdx, default: []].append((max(1, min(3, level)), label))
            }
        }
        for i in 0..<node.numberOfChildren {
            if let child = node.child(at: i) {
                collectPDFOutline(child, level: level + 1, in: doc, into: &map)
            }
        }
    }

    private static func detectPrintedContentsAndAnchor(
        rawPages: [[SwiftPDFLine]],
        photoPlatePages: Set<Int>
    ) -> (tocByPage: [Int: [(level: Int, title: String)]], contentsPages: Set<Int>) {
        let scanLimit = min(25, rawPages.count)
        var firstIdx: Int?
        for pIdx in 0..<scanLimit {
            for ln in rawPages[pIdx].prefix(10) where ln.midYFromTopFrac <= 0.38 {
                if isContentsHeaderLine(ln.text) {
                    firstIdx = pIdx
                    break
                }
            }
            if firstIdx != nil { break }
        }
        guard let startIdx = firstIdx else { return ([:], []) }
        var contentsPages: Set<Int> = [startIdx]
        for nxt in (startIdx + 1)..<min(rawPages.count, startIdx + 5) {
            let hasHeader = rawPages[nxt].prefix(4).contains { $0.midYFromTopFrac <= 0.22 && isContentsHeaderLine($0.text) }
            let numberedRows = rawPages[nxt].filter { $0.text.range(of: #"\d{1,4}$"#, options: .regularExpression) != nil }.count
            if hasHeader || numberedRows >= 4 {
                contentsPages.insert(nxt)
            } else {
                break
            }
        }

        // Parse simple Contents entries (`[chapterNum.] Title [printedPage]`)
        var entries: [(title: String, bodyNorm: String, printedPage: Int?, level: Int)] = []
        for pIdx in contentsPages.sorted() {
            let lines = rawPages[pIdx].sorted {
                if abs($0.yFromTop - $1.yFromTop) <= 6.0 { return $0.minX < $1.minX }
                return $0.yFromTop < $1.yFromTop
            }
            var rows: [[SwiftPDFLine]] = []
            for ln in lines {
                if let last = rows.last?.first, abs(ln.yFromTop - last.yFromTop) <= 6.0 {
                    rows[rows.count - 1].append(ln)
                } else {
                    rows.append([ln])
                }
            }
            for row in rows {
                let joined = row.map { $0.text.trimmingCharacters(in: .whitespaces) }.joined(separator: " ").trimmingCharacters(in: .whitespaces)
                if joined.isEmpty || isContentsHeaderLine(joined) { continue }
                if joined.range(of: #"^\d{1,4}$"#, options: .regularExpression) != nil { continue }
                var cells = row
                var pp: Int?
                if cells.count >= 2, let lastStr = cells.last?.text.trimmingCharacters(in: .whitespaces),
                   let pNum = Int(lastStr), (1...3000).contains(pNum) {
                    pp = pNum
                    cells.removeLast()
                }
                var textTitle = cells.map { $0.text.trimmingCharacters(in: .whitespaces) }.joined(separator: " ")
                if pp == nil, let m = textTitle.range(of: #"\s+(\d{1,4})$"#, options: .regularExpression) {
                    let numStr = textTitle[m].trimmingCharacters(in: .whitespaces)
                    if let pNum = Int(numStr), (1...3000).contains(pNum) {
                        pp = pNum
                        textTitle = String(textTitle[..<m.lowerBound]).trimmingCharacters(in: .whitespaces)
                    }
                }
                let cleanedRaw = cleanHeadingArtifacts(textTitle)
                let isNumbered = cleanedRaw.range(of: #"^\d{1,3}\.\s+"#, options: .regularExpression) != nil
                let cleaned = balanceTitleQuotes(cleanedRaw, isNumbered: isNumbered)
                guard cleaned.count >= 3, cleaned.count <= 90 else { continue }
                let bodyOnly = cleaned.replacingOccurrences(of: #"^\d{1,3}\.\s+"#, with: "", options: .regularExpression)
                let bodyNorm = normalizeHFKey(bodyOnly).lowercased()
                guard !bodyNorm.isEmpty else { continue }
                entries.append((cleaned, bodyNorm, pp, isNumbered ? 1 : 2))
            }
        }
        guard entries.count >= 3 else { return ([:], []) }

        let cleanedPages = stripRunningHeadersForTOC(rawPages)
        let firstBody = (contentsPages.max() ?? 0) + 1
        var rawAnchors: [(entryIdx: Int, printedPage: Int, pdfPage: Int, offset: Int)] = []
        for (eIdx, e) in entries.enumerated() {
            guard let pp = e.printedPage, e.bodyNorm.count >= 5 else { continue }
            var bestP: Int?
            var bestSc = 0.0
            for p in firstBody..<cleanedPages.count where !contentsPages.contains(p) && !photoPlatePages.contains(p + 1) {
                for ln in cleanedPages[p].prefix(8) where ln.midYFromTopFrac <= 0.55 || ln.fontSize >= 14.0 {
                    let kn = normalizeHFKey(ln.text).lowercased()
                    var sc = normalizedSimilarity(e.bodyNorm, kn)
                    if sc >= 0.78 && ln.fontSize >= 14.0 { sc += 0.06 }
                    if sc > bestSc {
                        bestSc = sc
                        bestP = p
                    }
                }
            }
            if let bp = bestP, bestSc >= 0.80 {
                rawAnchors.append((eIdx, pp, bp, (bp + 1) - pp))
            }
        }
        // Keep longest monotonically non-decreasing offset anchor chain
        let sortedA = rawAnchors.sorted { $0.entryIdx < $1.entryIdx }
        var anchors: [(entryIdx: Int, printedPage: Int, pdfPage: Int, offset: Int)] = []
        if !sortedA.isEmpty {
            var dp = Array(repeating: 1, count: sortedA.count)
            var prev = Array(repeating: -1, count: sortedA.count)
            for i in 0..<sortedA.count {
                for j in 0..<i where sortedA[j].pdfPage < sortedA[i].pdfPage && sortedA[j].offset <= sortedA[i].offset && (sortedA[i].offset - sortedA[j].offset) <= 80 {
                    if dp[j] + 1 > dp[i] {
                        dp[i] = dp[j] + 1
                        prev[i] = j
                    }
                }
            }
            var cur = dp.enumerated().max(by: { $0.element < $1.element })?.offset ?? 0
            while cur >= 0 {
                anchors.append(sortedA[cur])
                cur = prev[cur]
            }
            anchors.reverse()
        }
        let anchorByEntry = Dictionary(uniqueKeysWithValues: anchors.map { ($0.entryIdx, $0) })

        var tocByPage: [Int: [(level: Int, title: String)]] = [:]
        var lastAssigned = firstBody - 1
        for (eIdx, e) in entries.enumerated() {
            if let a = anchorByEntry[eIdx], a.pdfPage > lastAssigned {
                if !contentsPages.contains(a.pdfPage) && !photoPlatePages.contains(a.pdfPage + 1) {
                    tocByPage[a.pdfPage, default: []].append((e.level, e.title))
                    lastAssigned = max(lastAssigned, a.pdfPage)
                }
                continue
            }
            if let pp = e.printedPage, !anchors.isEmpty {
                let prevA = anchors.last { $0.printedPage <= pp }
                let nextA = anchors.first { $0.printedPage >= pp }
                let expected: Int
                if let pA = prevA, let nA = nextA, pA.offset != nA.offset {
                    let candP = max(firstBody, min(cleanedPages.count - 1, pp + pA.offset - 1))
                    let candN = max(firstBody, min(cleanedPages.count - 1, pp + nA.offset - 1))
                    var bestLocal = abs(pp - pA.printedPage) <= abs(nA.printedPage - pp) ? candP : candN
                    var bestLSc = -1.0
                    for baseIdx in [candP, candN] {
                        for p in max(firstBody, baseIdx - 2)...min(cleanedPages.count - 1, baseIdx + 2) where !contentsPages.contains(p) && !photoPlatePages.contains(p + 1) {
                            for ln in cleanedPages[p].prefix(8) {
                                let sc = normalizedSimilarity(e.bodyNorm, normalizeHFKey(ln.text).lowercased())
                                if sc > bestLSc { bestLSc = sc; bestLocal = p }
                            }
                        }
                    }
                    expected = bestLocal
                } else if let pA = prevA {
                    expected = max(firstBody, min(cleanedPages.count - 1, pp + pA.offset - 1))
                } else if let nA = nextA {
                    expected = max(firstBody, min(cleanedPages.count - 1, pp + nA.offset - 1))
                } else {
                    continue
                }
                let lo = max(lastAssigned, expected - 6)
                let hi = min(cleanedPages.count - 1, expected + 6)
                var bestP: Int?
                var bestSc = 0.0
                for p in lo...hi where !contentsPages.contains(p) && !photoPlatePages.contains(p + 1) {
                    let top = Array(cleanedPages[p].prefix(8))
                    for i in top.indices {
                        let cand1 = normalizeHFKey(top[i].text).lowercased()
                        var sc = normalizedSimilarity(e.bodyNorm, cand1)
                        if i + 1 < top.count {
                            let cand2 = normalizeHFKey(mergeHeadingTexts(top[i].text, top[i + 1].text)).lowercased()
                            sc = max(sc, normalizedSimilarity(e.bodyNorm, cand2))
                        }
                        if sc > bestSc {
                            bestSc = sc
                            bestP = p
                        }
                    }
                }
                let chosen = (bestP != nil && bestSc >= 0.62) ? bestP! : expected
                if !contentsPages.contains(chosen) && !photoPlatePages.contains(chosen + 1) {
                    tocByPage[chosen, default: []].append((e.level, e.title))
                    lastAssigned = max(lastAssigned, chosen)
                }
            }
        }
        return (tocByPage, contentsPages)
    }

    private static func extractCoordinateLines(from page: PDFPage, pageIdx: Int) -> [SwiftPDFLine] {
        let bounds = page.bounds(for: .mediaBox)
        let pageH = max(1.0, bounds.height)
        if let sel = page.selection(for: bounds) {
            let lineSels = sel.selectionsByLine()
            if !lineSels.isEmpty {
                var results: [SwiftPDFLine] = []
                results.reserveCapacity(lineSels.count)
                for ls in lineSels {
                    let raw = (ls.string ?? "").replacingOccurrences(of: "\r\n", with: " ")
                        .replacingOccurrences(of: "\n", with: " ")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !raw.isEmpty else { continue }
                    let r = ls.bounds(for: page)
                    var maxFont: CGFloat = 0
                    if let attr = ls.attributedString {
                        attr.enumerateAttribute(.font, in: NSRange(location: 0, length: attr.length), options: []) { val, _, _ in
                            if let f = val as? NSFont, f.pointSize > maxFont { maxFont = f.pointSize }
                        }
                    }
                    let yFromTop = max(0, bounds.maxY - r.maxY)
                    let midYFromTopFrac = min(1.0, max(0.0, (bounds.maxY - r.midY) / pageH))
                    results.append(SwiftPDFLine(
                        pageIdx: pageIdx,
                        text: raw,
                        minX: r.minX,
                        maxX: r.maxX,
                        midYFromTopFrac: midYFromTopFrac,
                        yFromTop: yFromTop,
                        fontSize: maxFont
                    ))
                }
                if !results.isEmpty {
                    return results.sorted {
                        if abs($0.yFromTop - $1.yFromTop) < 3.0 { return $0.minX < $1.minX }
                        return $0.yFromTop < $1.yFromTop
                    }
                }
            }
        }
        // Fallback when selection(for:) returns nil (e.g. non-standard PDFs)
        guard let raw = page.string else { return [] }
        let rows = raw.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let denom = CGFloat(max(1, rows.count - 1))
        return rows.enumerated().map { idx, text in
            SwiftPDFLine(
                pageIdx: pageIdx,
                text: text,
                minX: 0,
                maxX: 400,
                midYFromTopFrac: rows.count == 1 ? 0.5 : CGFloat(idx) / denom,
                yFromTop: CGFloat(idx) * 14.0,
                fontSize: 0
            )
        }
    }

    // MARK: - Fuzzy Header / Footer Clustering (Swift)

    private static func normalizeHFKey(_ text: String) -> String {
        text.replacingOccurrences(of: #"[\d~·!|\\.,;:'"()\[\]{}\-–—_/\s]+"#, with: "", options: .regularExpression)
            .uppercased()
    }

    private static func normalizedSimilarity(_ a: String, _ b: String) -> Double {
        if a == b { return 1.0 }
        let la = Array(a), lb = Array(b)
        if la.isEmpty || lb.isEmpty { return 0.0 }
        let maxLen = max(la.count, lb.count)
        if abs(la.count - lb.count) > max(4, Int(Double(maxLen) * 0.45)) { return 0.0 }
        var prev = Array(0...lb.count)
        var curr = [Int](repeating: 0, count: lb.count + 1)
        for i in 1...la.count {
            curr[0] = i
            for j in 1...lb.count {
                let cost = (la[i - 1] == lb[j - 1]) ? 0 : 1
                curr[j] = min(prev[j] + 1, min(curr[j - 1] + 1, prev[j - 1] + cost))
            }
            swap(&prev, &curr)
        }
        return 1.0 - Double(prev[lb.count]) / Double(maxLen)
    }

    private static func findFuzzyHFClusters(pages: [[SwiftPDFLine]]) -> [String] {
        guard pages.count >= 2 else { return [] }
        let minPages = pages.count > 5 ? 3 : 2
        var clusters: [(rep: String, pageSet: Set<Int>)] = []
        for (pIdx, lines) in pages.enumerated() {
            for ln in lines {
                guard ln.midYFromTopFrac <= 0.10 || ln.midYFromTopFrac >= 0.90 else { continue }
                guard ln.text.count <= 90, !isPageNumberLike(ln.text) else { continue }
                let norm = normalizeHFKey(ln.text)
                guard norm.count >= 3 && norm.count <= 60 else { continue }
                if let hitIdx = clusters.firstIndex(where: { normalizedSimilarity($0.rep, norm) >= 0.62 }) {
                    clusters[hitIdx].pageSet.insert(pIdx)
                } else {
                    clusters.append((rep: norm, pageSet: [pIdx]))
                }
            }
        }
        return clusters.filter { $0.pageSet.count >= minPages }.map(\.rep)
    }

    private static func matchesHFCluster(_ text: String, clusters: [String]) -> Bool {
        let norm = normalizeHFKey(text)
        guard norm.count >= 3 && norm.count <= 60 else { return false }
        return clusters.contains { normalizedSimilarity($0, norm) >= 0.62 }
    }

    private static func isPageNumberLike(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, t.count <= 28 else { return false }
        let patterns = [
            #"^\d{1,5}$"#,
            #"^[-–—]\s*\d{1,5}\s*[-–—]$"#,
            #"^\d{1,5}\s*/\s*\d{1,5}$"#,
            #"^第\s*\d{1,5}\s*页(?:\s*/\s*共\s*\d{1,5}\s*页)?$"#,
            #"^page\s+\d{1,5}(?:\s+of\s+\d{1,5})?$"#,
        ]
        for p in patterns where t.range(of: p, options: [.regularExpression, .caseInsensitive]) != nil {
            return true
        }
        let r = NSRange(t.startIndex..<t.endIndex, in: t)
        if romanNumeralRegex.firstMatch(in: t, range: r) != nil { return true }
        if ocrPageNumRegex.firstMatch(in: t, range: r) != nil {
            let compact = t.replacingOccurrences(of: " ", with: "")
            if compact.count <= 4 && compact.lowercased() != "i" && compact.lowercased() != "a" {
                return true
            }
        }
        return false
    }

    private static func isListMarkerLine(_ text: String) -> Bool {
        text.hasPrefix("- ") || text.hasPrefix("* ") || text.hasPrefix("• ")
            || text.range(of: #"^\d+[.)、]\s*"#, options: .regularExpression) != nil
    }

    private static func endsWithSentenceTerminator(_ text: String) -> Bool {
        guard let last = text.trimmingCharacters(in: .whitespaces).last else { return true }
        return sentenceEndChars.contains(last)
    }

    private static func joinWrappedPDFLines(_ lhs: String, _ rhs: String) -> String {
        if lhs.count >= 2, lhs.hasSuffix("-"),
           let beforeDash = lhs.dropLast().unicodeScalars.last,
           let nextFirst = rhs.unicodeScalars.first,
           CharacterSet.letters.contains(beforeDash), beforeDash.isASCII,
           CharacterSet.lowercaseLetters.contains(nextFirst), nextFirst.isASCII {
            return String(lhs.dropLast()) + rhs
        }
        let a = lhs.unicodeScalars.last
        let b = rhs.unicodeScalars.first
        let isCJK: (Unicode.Scalar?) -> Bool = { s in
            guard let s else { return false }
            let v = s.value
            return (0x4E00...0x9FFF).contains(v) || (0x3400...0x4DBF).contains(v) || (0x3000...0x303F).contains(v)
        }
        let joiner = (isCJK(a) || isCJK(b)) ? "" : " "
        return lhs + joiner + rhs
    }

    // MARK: - Targeted Page-Range Vision OCR Re-run (Full & Lite)

    public struct VisionOCRPagePayload: Sendable {
        public let page: Int
        public let width: Int
        public let height: Int
        public let text: String
        public let lines: [VisionLine]

        public init(page: Int, width: Int, height: Int, text: String, lines: [VisionLine]) {
            self.page = page
            self.width = width
            self.height = height
            self.text = text
            self.lines = lines
        }
    }

    public static func ocrAbnormalPagesDetailed(
        at url: URL,
        pages: [Int],
        cpuOnly: Bool = false,
        dpi: CGFloat = 200,
        progress: (@Sendable (Int, Int) -> Void)? = nil
    ) async -> [Int: VisionOCRPagePayload] {
        guard let doc = PDFDocument(url: url), !pages.isEmpty else { return [:] }
        let sorted = Array(Set(pages)).filter { $0 >= 1 && $0 <= doc.pageCount }.sorted()
        guard !sorted.isEmpty else { return [:] }
        let engine = VisionOCREngine()
        var results: [Int: VisionOCRPagePayload] = [:]
        for (i, pageNum) in sorted.enumerated() {
            if Task.isCancelled { break }
            guard let page = doc.page(at: pageNum - 1),
                  let cgImage = renderPageCGImage(page, dpi: dpi) else {
                progress?(i + 1, sorted.count)
                continue
            }
            if let res = try? await engine.recognize(cgImage: cgImage, cpuOnly: cpuOnly) {
                let text = res.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty {
                    results[pageNum] = VisionOCRPagePayload(
                        page: pageNum,
                        width: cgImage.width,
                        height: cgImage.height,
                        text: text,
                        lines: res.lines
                    )
                }
            }
            progress?(i + 1, sorted.count)
        }
        return results
    }

    public static func ocrAbnormalPages(
        at url: URL,
        pages: [Int],
        cpuOnly: Bool = false,
        dpi: CGFloat = 200,
        progress: (@Sendable (Int, Int) -> Void)? = nil
    ) async -> [Int: String] {
        let detailed = await ocrAbnormalPagesDetailed(
            at: url,
            pages: pages,
            cpuOnly: cpuOnly,
            dpi: dpi,
            progress: progress
        )
        return detailed.mapValues(\.text)
    }

    private static func renderPageCGImage(_ page: PDFPage, dpi: CGFloat) -> CGImage? {
        let bounds = page.bounds(for: .cropBox)
        let rot = ((page.rotation % 360) + 360) % 360
        let isSwapped = (rot == 90 || rot == 270)
        let targetW = max(1.0, isSwapped ? bounds.height : bounds.width)
        let targetH = max(1.0, isSwapped ? bounds.width : bounds.height)
        let scale = dpi / 72.0
        let w = max(1, Int((targetW * scale).rounded()))
        let h = max(1, Int((targetH * scale).rounded()))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                data: nil,
                width: w,
                height: h,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            return nil
        }
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.saveGState()
        ctx.scaleBy(x: scale, y: scale)
        page.draw(with: .cropBox, to: ctx)
        ctx.restoreGState()
        return ctx.makeImage()
    }
}
