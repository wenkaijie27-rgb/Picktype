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

            // Handle full-page photo plate replacement when enabled
            if embedPhotoPlates && photoPlatePages.contains(page1),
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

            var prevLine: SwiftPDFLine?
            for (idxInPage, ln) in kept.enumerated() {
                if consumedCaptionLines.contains(idxInPage) { continue }
                while figCursor < pageFigs.count && pageFigs[figCursor].yFromTop <= ln.yFromTop {
                    let fig = pageFigs[figCursor]
                    blocks.append("![\(fig.caption)](\(fig.relativePath))")
                    blockIsHeading.append(true)
                    prevLine = nil
                    figCursor += 1
                }
                let txt = ln.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !txt.isEmpty else { continue }

                let isHeading = ln.fontSize >= headingThresh
                    && txt.count <= 80
                    && !txt.hasSuffix(".") && !txt.hasSuffix("。") && !txt.hasSuffix(",") && !txt.hasSuffix("，")
                if isHeading {
                    let prefix = seenTopHeading ? "## " : "# "
                    seenTopHeading = true
                    blocks.append("\(prefix)\(txt)")
                    blockIsHeading.append(true)
                    prevLine = ln
                    continue
                }

                let isIndented = (ln.minX - pageLeftX) > indentThresh
                let isList = isListMarkerLine(txt)

                if idxInPage == 0, !blocks.isEmpty, !blockIsHeading.last! {
                    if !isIndented && !isList && !endsWithSentenceTerminator(blocks.last!) {
                        blocks[blocks.count - 1] = joinWrappedPDFLines(blocks[blocks.count - 1], txt)
                        prevLine = ln
                        continue
                    }
                    blocks.append(txt)
                    blockIsHeading.append(false)
                    prevLine = ln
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
