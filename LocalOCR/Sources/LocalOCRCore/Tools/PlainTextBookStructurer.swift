import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// MARK: - Text Encoding Detection

public enum TextEncodingDetector {
    // High-signal traditional vs simplified markers shared with PlainTextBookStructurer.
    fileprivate static let traditionalMarkers: Set<Unicode.Scalar> = Set("們這來個說時會為經學國發實與點動還開關書語體寫畫見現長門問間體總結".unicodeScalars)
    fileprivate static let simplifiedMarkers: Set<Unicode.Scalar> = Set("们这来个说时会为经学国发实与点动还开关书语体写画见现长门问间体总结".unicodeScalars)

    /// Decodes raw text bytes trying BOMs, strict UTF-8, BOM-less UTF-16, scored CJK legacy encodings, and Latin-1 fallback.
    public static func decodeData(_ data: Data) -> (text: String, encodingName: String)? {
        guard !data.isEmpty else { return ("", "UTF-8") }

        let bytes = [UInt8](data.prefix(4))
        // 1. UTF-8 BOM (EF BB BF)
        if bytes.count >= 3 && bytes[0] == 0xEF && bytes[1] == 0xBB && bytes[2] == 0xBF {
            if let decoded = String(data: data.dropFirst(3), encoding: .utf8) {
                return (normalizeLineEndings(stripLeadingBOM(decoded)), "UTF-8")
            }
        }
        // 2. UTF-16 LE / BE BOM
        if bytes.count >= 2 && bytes[0] == 0xFF && bytes[1] == 0xFE {
            if let decoded = String(data: data.dropFirst(2), encoding: .utf16LittleEndian) {
                return (normalizeLineEndings(stripLeadingBOM(decoded)), "UTF-16")
            }
        }
        if bytes.count >= 2 && bytes[0] == 0xFE && bytes[1] == 0xFF {
            if let decoded = String(data: data.dropFirst(2), encoding: .utf16BigEndian) {
                return (normalizeLineEndings(stripLeadingBOM(decoded)), "UTF-16")
            }
        }

        // 3. BOM-less UTF-16 LE / BE heuristic (must run BEFORE strict UTF-8 since NUL bytes are valid UTF-8)
        if data.count >= 8 && data.count % 2 == 0 {
            let sampleCount = min(data.count, 4096)
            let sample = [UInt8](data.prefix(sampleCount))
            let pairCount = sample.count / 2
            var evenZeros = 0
            var oddZeros = 0
            for i in 0..<pairCount {
                if sample[i * 2] == 0 { evenZeros += 1 }
                if sample[i * 2 + 1] == 0 { oddZeros += 1 }
            }
            let evenRatio = Double(evenZeros) / Double(max(1, pairCount))
            let oddRatio = Double(oddZeros) / Double(max(1, pairCount))
            if oddRatio > 0.30 && evenRatio < 0.05,
               let decoded = String(data: data, encoding: .utf16LittleEndian) {
                return (normalizeLineEndings(stripLeadingBOM(decoded)), "UTF-16")
            }
            if evenRatio > 0.30 && oddRatio < 0.05,
               let decoded = String(data: data, encoding: .utf16BigEndian) {
                return (normalizeLineEndings(stripLeadingBOM(decoded)), "UTF-16")
            }
        }

        // 3b. Strict UTF-8
        if let utf8 = String(data: data, encoding: .utf8) {
            return (normalizeLineEndings(stripLeadingBOM(utf8)), "UTF-8")
        }

        // 4. Scored legacy CJK decoding across GB18030, Big5, and Shift-JIS
        let gbEnc = String.Encoding(
            rawValue: CFStringConvertEncodingToNSStringEncoding(
                CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
            )
        )
        let big5Enc = String.Encoding(
            rawValue: CFStringConvertEncodingToNSStringEncoding(
                CFStringEncoding(CFStringEncodings.big5.rawValue)
            )
        )
        let candidates: [(name: String, encoding: String.Encoding, tieBreak: Double)] = [
            ("GB18030", gbEnc, 0.5),
            ("Big5", big5Enc, 0.0),
            ("Shift-JIS", .shiftJIS, 0.0),
        ]

        // Sample up to 16 KB aligned on a newline when the input is large.
        let sampleData: Data = {
            let cap = 16_384
            guard data.count > cap else { return data }
            let prefix = data.prefix(cap)
            if let lastNewline = prefix.lastIndex(of: 0x0A), lastNewline > 256 {
                return prefix[..<lastNewline]
            }
            return prefix
        }()

        var bestWinner: (name: String, encoding: String.Encoding, score: Double)? = nil
        for candidate in candidates {
            guard let sampleText = String(data: sampleData, encoding: candidate.encoding) else { continue }
            let score = scoreDecodedCandidate(sampleText, encodingName: candidate.name) + candidate.tieBreak
            if let current = bestWinner {
                if score > current.score {
                    bestWinner = (candidate.name, candidate.encoding, score)
                }
            } else {
                bestWinner = (candidate.name, candidate.encoding, score)
            }
        }

        if let winner = bestWinner {
            if let fullText = String(data: data, encoding: winner.encoding) {
                return (normalizeLineEndings(stripLeadingBOM(fullText)), winner.name)
            }
            for candidate in candidates where candidate.name != winner.name {
                if let fallback = String(data: data, encoding: candidate.encoding) {
                    return (normalizeLineEndings(stripLeadingBOM(fallback)), candidate.name)
                }
            }
        }

        // 5. ISO-Latin-1 fallback
        if let latin = String(data: data, encoding: .isoLatin1) {
            return (normalizeLineEndings(stripLeadingBOM(latin)), "ISO-8859-1")
        }
        return nil
    }

    private static func scoreDecodedCandidate(_ text: String, encodingName: String) -> Double {
        var score = 0.0
        var checked = 0
        var kanaCount = 0
        var badCount = 0

        for scalar in text.unicodeScalars {
            if scalar == "\n" || scalar == "\r" || scalar == "\t" || scalar == " " { continue }
            checked += 1
            let v = scalar.value
            if v == 0xFFFD {
                score -= 20.0
                badCount += 1
            } else if v < 0x20 || (0x7F...0x9F).contains(v) {
                score -= 15.0
                badCount += 1
            } else if (0xE000...0xF8FF).contains(v) {
                score -= 12.0
                badCount += 1
            } else if (0x00A1...0x00FF).contains(v) || (0xFF61...0xFF9F).contains(v) {
                score -= 2.0
            } else if (0x3040...0x309F).contains(v) || (0x30A0...0x30FF).contains(v) {
                kanaCount += 1
                if encodingName == "Shift-JIS" {
                    score += 6.0
                } else {
                    score += 1.0
                }
            } else if (0x4E00...0x9FFF).contains(v) {
                score += 2.0
                if encodingName == "Big5" && traditionalMarkers.contains(scalar) {
                    score += 4.0
                } else if encodingName == "GB18030" && simplifiedMarkers.contains(scalar) {
                    score += 4.0
                } else if encodingName == "GB18030" && traditionalMarkers.contains(scalar) {
                    score -= 1.0
                } else if encodingName == "Big5" && simplifiedMarkers.contains(scalar) {
                    score -= 1.0
                }
            } else if (0x3000...0x303F).contains(v) || (0xFF00...0xFFEF).contains(v) {
                score += 3.0
            } else if (0x3400...0x4DBF).contains(v) || (0xF900...0xFAFF).contains(v) {
                if encodingName == "Big5" {
                    score -= 3.0
                } else {
                    score -= 1.0
                }
            }
            if checked >= 4000 { break }
        }

        if encodingName == "Shift-JIS" && checked > 0 && badCount == 0 {
            let kanaRatio = Double(kanaCount) / Double(checked)
            if kanaRatio >= 0.05 {
                score += 50.0
            }
        }
        return score
    }

    public static func readTextFile(at url: URL) throws -> (text: String, encodingName: String) {
        let data = try Data(contentsOf: url)
        guard let decoded = decodeData(data) else {
            throw DocumentConverterError.fileWriteFailed("Unable to decode text file: \(url.lastPathComponent)")
        }
        return decoded
    }

    public static func stripLeadingBOM(_ text: String) -> String {
        text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
    }

    public static func normalizeLineEndings(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
    }
}

// MARK: - Book Structuring Types

public enum ChapterRulePreset: String, CaseIterable, Identifiable, Codable, Sendable {
    case auto
    case chineseNovel
    case englishBook
    case numbered
    case custom

    public var id: String { rawValue }

    public func localizedLabel(_ lang: AppLanguage) -> String {
        switch self {
        case .auto: L10n.t("自动中英文", "Auto (ZH/EN)", lang)
        case .chineseNovel: L10n.t("中文章回", "Chinese Chapters", lang)
        case .englishBook: L10n.t("英文书稿", "English Book", lang)
        case .numbered: L10n.t("数字序号", "Numbered Headings", lang)
        case .custom: L10n.t("自定义正则", "Custom Regex", lang)
        }
    }
}

public enum PlainTextParagraphMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case auto
    case blankLine
    case singleNewline

    public var id: String { rawValue }

    public func localizedLabel(_ lang: AppLanguage) -> String {
        switch self {
        case .auto: L10n.t("自动识别", "Auto", lang)
        case .blankLine: L10n.t("空行分段", "Blank Lines", lang)
        case .singleNewline: L10n.t("每行一段", "Single Newline", lang)
        }
    }
}

public struct DetectedChapter: Identifiable, Equatable, Sendable {
    public let id: Int
    public let lineNumber: Int
    public let level: Int
    public let title: String
    public let previewSnippet: String

    public init(id: Int, lineNumber: Int, level: Int, title: String, previewSnippet: String) {
        self.id = id
        self.lineNumber = lineNumber
        self.level = level
        self.title = title
        self.previewSnippet = previewSnippet
    }
}

public struct BookStructureAnalysis: Equatable, Sendable {
    public let chapters: [DetectedChapter]
    public let hasVolumes: Bool
    public let detectedLanguage: String
    public let resolvedParagraphMode: PlainTextParagraphMode

    public init(
        chapters: [DetectedChapter],
        hasVolumes: Bool,
        detectedLanguage: String,
        resolvedParagraphMode: PlainTextParagraphMode
    ) {
        self.chapters = chapters
        self.hasVolumes = hasVolumes
        self.detectedLanguage = detectedLanguage
        self.resolvedParagraphMode = resolvedParagraphMode
    }
}

public struct DocumentTextStats: Equatable, Sendable {
    public let cjkChars: Int
    public let latinWords: Int

    public var totalUnits: Int { cjkChars + latinWords }
    public var isMostlyCJK: Bool { cjkChars > latinWords * 2 }

    public init(cjkChars: Int, latinWords: Int) {
        self.cjkChars = cjkChars
        self.latinWords = latinWords
    }
}

public struct PolishFidelityResult: Equatable, Sendable {
    public let accepted: Bool
    public let charDeltaRatio: Double
    public let bigramSimilarity: Double
    public let reason: String?

    public init(accepted: Bool, charDeltaRatio: Double, bigramSimilarity: Double, reason: String?) {
        self.accepted = accepted
        self.charDeltaRatio = charDeltaRatio
        self.bigramSimilarity = bigramSimilarity
        self.reason = reason
    }
}

// MARK: - PlainTextBookStructurer

public enum PlainTextBookStructurer {
    // High-signal traditional vs simplified distinguishing characters for zh-TW vs zh-CN detection.
    private static let traditionalMarkers = TextEncodingDetector.traditionalMarkers
    private static let simplifiedMarkers = TextEncodingDetector.simplifiedMarkers

    // Compiled regex patterns for chapter detection (supports full-width digits ０-９).
    private static let zhVolumeRegex = try! NSRegularExpression(
        pattern: #"^(?:第[零一二三四五六七八九十百千万两〇0-9０-９]+[卷部辑篇]|卷[零一二三四五六七八九十百千万两〇0-9０-９]+)(?:[\s　:：·\-—、.（）()《》【】].+)?$"#
    )
    private static let enVolumeRegex = try! NSRegularExpression(
        pattern: #"^(?:Volume|Vol\.?|Part|Book)\s+(?:[0-9IVXLCDM]+|(?:One|Two|Three|Four|Five|Six|Seven|Eight|Nine|Ten|Eleven|Twelve|Thirteen|Fourteen|Fifteen|Sixteen|Seventeen|Eighteen|Nineteen|Twenty|Thirty|Forty|Fifty)(?:-[A-Za-z]+)?)(?:[\s:.\-—]+.+)?$"#,
        options: [.caseInsensitive]
    )
    private static let zhChapterDelimitedRegex = try! NSRegularExpression(
        pattern: #"^第[零一二三四五六七八九十百千万两〇0-9０-９]+[章节回集话幕](?:[\s　:：·\-—、.（）()《》【】]+.+)?$"#
    )
    private static let zhChapterCompactRegex = try! NSRegularExpression(
        pattern: #"^第[零一二三四五六七八九十百千万两〇0-9０-９]+[章节回集话幕]([^\s　:：·\-—、.，,。；！？].+)$"#
    )
    private static let compactNarrativePrefixes: [String] = [
        "已经", "开始", "结束",
        "里", "中", "说", "问", "道", "他", "她", "我", "你",
        "就", "才", "便", "又", "还", "也", "是", "在", "的",
        "把", "被", "让", "给", "时", "后", "前",
    ]
    private static let zhSpecialRegex = try! NSRegularExpression(
        pattern: #"^(?:序[章言幕一二三四五六七八九十0-9０-９]?|楔子|引子|前言|尾声|尾章|后记|终章|终幕|大结局|间章|跋|后日谈|完结感言|番外(?:篇|[零一二三四五六七八九十0-9０-９]+)?|外传|前传)(?:[\s　:：·\-—、.（）()【】]+.+)?$"#
    )
    private static let enChapterRegex = try! NSRegularExpression(
        pattern: #"^(?:Chapter|Ch\.?|Section)\s+(?:[0-9IVXLCDM]+|(?:One|Two|Three|Four|Five|Six|Seven|Eight|Nine|Ten|Eleven|Twelve|Thirteen|Fourteen|Fifteen|Sixteen|Seventeen|Eighteen|Nineteen|Twenty|Thirty|Forty|Fifty)(?:-[A-Za-z]+)?)(?:[\s:.\-—]+.+)?$"#,
        options: [.caseInsensitive]
    )
    private static let enSpecialRegex = try! NSRegularExpression(
        pattern: #"^(?:Prologue|Epilogue|Introduction|Preface|Appendix|Afterword|Foreword|Acknowledgments|Acknowledgements|Interlude)(?:[\s:.\-—]+.+)?$"#,
        options: [.caseInsensitive]
    )
    private static let numberedRegex = try! NSRegularExpression(
        pattern: #"^(?:(?:[一二三四五六七八九十百]+、|[0-9０-９]{1,4}[\.、])\s*\S.*|[0-9０-９]{2,3}\s+[^\d０-９\s].*)$"#
    )
    private static let dateLikeLineRegex = try! NSRegularExpression(
        pattern: #"^(?:19|20)\d{2}[\./\-年]\d{1,2}"#
    )
    private static let quantifierSentenceRejectRegex = try! NSRegularExpression(
        pattern: #"^第[零一二三四五六七八九十百千万两〇0-9０-９]+[章节回集话幕卷部辑篇][,，。；]"#
    )
    private static let atxHeadingRegex = try! NSRegularExpression(
        pattern: #"^(#{1,6})\s+(.+?)\s*$"#
    )
    private static let inlineEmphasisWrapRegex = try! NSRegularExpression(
        pattern: #"^(?:\*\*|__|\*)([\s\S]+?)(?:\*\*|__|\*)$"#
    )
    private static let htmlBoldWrapRegex = try! NSRegularExpression(
        pattern: #"^<(?:b|strong)\b[^>]*>([\s\S]+?)</(?:b|strong)>$"#,
        options: [.caseInsensitive]
    )
    private static let trailingCopySuffixRegex = try! NSRegularExpression(
        pattern: #"(?:\s*\(\d+\)|\s*（\d+）|\s*-\s*副本|\s+copy)$"#,
        options: [.caseInsensitive]
    )
    private static let bookMarksAuthorRegex = try! NSRegularExpression(
        pattern: #"《([^》]+)》.*?作者[:：]\s*(.+?)$"#
    )
    private static let plainAuthorRegex = try! NSRegularExpression(
        pattern: #"^(.+?)\s+作者[:：]\s*(.+?)$"#
    )

    public static func detectDocumentLanguage(_ text: String) -> String {
        var total = 0
        var kana = 0
        var cjk = 0
        var tradHits = 0
        var simpHits = 0

        for scalar in text.unicodeScalars {
            if CharacterSet.whitespacesAndNewlines.contains(scalar) { continue }
            total += 1
            let v = scalar.value
            if (0x3040...0x309F).contains(v) || (0x30A0...0x30FF).contains(v) || (0x31F0...0x31FF).contains(v) {
                kana += 1
            } else if (0x4E00...0x9FFF).contains(v) || (0x3400...0x4DBF).contains(v) {
                cjk += 1
                if traditionalMarkers.contains(scalar) { tradHits += 1 }
                if simplifiedMarkers.contains(scalar) { simpHits += 1 }
            }
            if total >= 6000 { break }
        }

        guard total > 0 else { return "zh-CN" }
        if Double(kana) / Double(total) > 0.03 { return "ja" }
        if Double(cjk) / Double(total) > 0.15 {
            return tradHits > simpHits ? "zh-TW" : "zh-CN"
        }
        return "en-US"
    }

    public static func extractFilenameMetadata(from url: URL) -> (title: String, author: String?) {
        var stem = url.deletingPathExtension().lastPathComponent
            .trimmingCharacters(in: .whitespacesAndNewlines)
        // Strip trailing copy suffixes like " (2)", "（2）", " - 副本", " copy".
        let stemRange = NSRange(stem.startIndex..<stem.endIndex, in: stem)
        stem = trailingCopySuffixRegex.stringByReplacingMatches(in: stem, range: stemRange, withTemplate: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let cleanRange = NSRange(stem.startIndex..<stem.endIndex, in: stem)
        if let m = bookMarksAuthorRegex.firstMatch(in: stem, range: cleanRange),
           let tRange = Range(m.range(at: 1), in: stem),
           let aRange = Range(m.range(at: 2), in: stem) {
            let title = String(stem[tRange]).trimmingCharacters(in: .whitespacesAndNewlines)
            let author = String(stem[aRange]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !title.isEmpty {
                return (title, author.isEmpty ? nil : author)
            }
        }
        if let m = plainAuthorRegex.firstMatch(in: stem, range: cleanRange),
           let tRange = Range(m.range(at: 1), in: stem),
           let aRange = Range(m.range(at: 2), in: stem) {
            let title = String(stem[tRange]).trimmingCharacters(in: .whitespacesAndNewlines)
            let author = String(stem[aRange]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !title.isEmpty {
                return (title, author.isEmpty ? nil : author)
            }
        }
        let stripped = stem.trimmingCharacters(in: CharacterSet(charactersIn: "《》 "))
        return (stripped.isEmpty ? url.deletingPathExtension().lastPathComponent : stripped, nil)
    }

    public struct ParsedYAMLFrontmatter: Equatable, Sendable {
        public let title: String?
        public let author: String?
        public let lang: String?
        public let subtitle: String?
        public let date: String?
        public let cover: String?
        public let body: String

        public init(
            title: String? = nil,
            author: String? = nil,
            lang: String? = nil,
            subtitle: String? = nil,
            date: String? = nil,
            cover: String? = nil,
            body: String
        ) {
            self.title = title
            self.author = author
            self.lang = lang
            self.subtitle = subtitle
            self.date = date
            self.cover = cover
            self.body = body
        }
    }

    public static func parseYAMLFrontmatterFull(_ markdown: String) -> ParsedYAMLFrontmatter {
        let normalized = TextEncodingDetector.normalizeLineEndings(TextEncodingDetector.stripLeadingBOM(markdown))
        guard normalized.hasPrefix("---\n") else {
            return ParsedYAMLFrontmatter(body: normalized)
        }
        let lines = normalized.components(separatedBy: "\n")
        guard lines.count >= 3 else {
            return ParsedYAMLFrontmatter(body: normalized)
        }
        let searchLimit = min(lines.count, 42)
        var closingIdx: Int? = nil
        for i in 1..<searchLimit {
            let trimmed = lines[i].trimmingCharacters(in: .whitespaces)
            if trimmed == "---" || trimmed == "..." {
                closingIdx = i
                break
            }
        }
        guard let endIdx = closingIdx else {
            return ParsedYAMLFrontmatter(body: normalized)
        }

        var title: String?
        var author: String?
        var lang: String?
        var subtitle: String?
        var date: String?
        var cover: String?

        for i in 1..<endIdx {
            let line = lines[i]
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            var val = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if (val.hasPrefix("\"") && val.hasSuffix("\"")) || (val.hasPrefix("'") && val.hasSuffix("'")) {
                if val.count >= 2 {
                    val = String(val.dropFirst().dropLast())
                }
            }
            guard !val.isEmpty else { continue }
            switch key {
            case "title": title = val
            case "author": author = val
            case "lang", "language": lang = val
            case "subtitle": subtitle = val
            case "date": date = val
            case "cover", "cover-image", "cover_image": cover = val
            default: break
            }
        }

        let body = lines[(endIdx + 1)...].joined(separator: "\n")
        return ParsedYAMLFrontmatter(
            title: title,
            author: author,
            lang: lang,
            subtitle: subtitle,
            date: date,
            cover: cover,
            body: body
        )
    }

    public static func parseYAMLFrontmatter(_ markdown: String) -> (title: String?, author: String?, lang: String?, body: String) {
        let full = parseYAMLFrontmatterFull(markdown)
        return (full.title, full.author, full.lang, full.body)
    }

    public static func analyzeTextStats(_ text: String) -> DocumentTextStats {
        var cjk = 0
        var latinWords = 0
        var inWord = false

        for scalar in text.unicodeScalars {
            let v = scalar.value
            let isCJK = (0x4E00...0x9FFF).contains(v)
                || (0x3400...0x4DBF).contains(v)
                || (0x3040...0x30FF).contains(v)
                || (0xAC00...0xD7AF).contains(v)
            if isCJK {
                cjk += 1
                if inWord {
                    latinWords += 1
                    inWord = false
                }
            } else if CharacterSet.alphanumerics.contains(scalar) {
                inWord = true
            } else if inWord {
                latinWords += 1
                inWord = false
            }
        }
        if inWord { latinWords += 1 }
        return DocumentTextStats(cjkChars: cjk, latinWords: latinWords)
    }

    public static func resolveParagraphMode(lines: [String], requested: PlainTextParagraphMode) -> PlainTextParagraphMode {
        if requested != .auto { return requested }
        var nonEmpty = 0
        var separated = 0
        for i in lines.indices {
            if lines[i].trimmingCharacters(in: trimChars).isEmpty { continue }
            nonEmpty += 1
            let prevBlank = (i == 0) || lines[i - 1].trimmingCharacters(in: trimChars).isEmpty
            let nextBlank = (i == lines.count - 1) || lines[i + 1].trimmingCharacters(in: trimChars).isEmpty
            if prevBlank || nextBlank { separated += 1 }
        }
        guard nonEmpty > 0 else { return .blankLine }
        return Double(separated) / Double(nonEmpty) > 0.28 ? .blankLine : .singleNewline
    }

    private static let trimChars = CharacterSet.whitespaces.union(CharacterSet(charactersIn: "\u{3000}"))

    public static func analyzeChapters(
        rawText: String,
        rulePreset: ChapterRulePreset = .auto,
        customRegex: String = ""
    ) -> BookStructureAnalysis {
        let normalized = TextEncodingDetector.normalizeLineEndings(TextEncodingDetector.stripLeadingBOM(rawText))
        let lines = normalized.components(separatedBy: "\n")
        let lang = detectDocumentLanguage(normalized)
        let paraMode = resolveParagraphMode(lines: lines, requested: .auto)

        let compiledCustom: NSRegularExpression? = {
            let trimmed = customRegex.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            return try? NSRegularExpression(pattern: trimmed)
        }()

        var rawMatches: [(idx: Int, rawLevel: Int, title: String)] = []

        for (i, rawLine) in lines.enumerated() {
            let trimmed = rawLine.trimmingCharacters(in: trimChars)
            guard !trimmed.isEmpty else { continue }

            let prevBlank = (i == 0) || lines[i - 1].trimmingCharacters(in: trimChars).isEmpty
            let nextBlank = (i == lines.count - 1) || lines[i + 1].trimmingCharacters(in: trimChars).isEmpty

            if let rawLevel = matchHeadingLevel(
                trimmed: trimmed,
                prevBlank: prevBlank,
                nextBlank: nextBlank,
                rulePreset: rulePreset,
                customRegex: compiledCustom
            ) {
                rawMatches.append((idx: i, rawLevel: rawLevel, title: trimmed))
            }
        }

        // In .auto mode, if ZH/EN chapter patterns yielded < 2 matches, try numbered chapters as fallback.
        if rulePreset == .auto && rawMatches.count < 2 {
            var numberedMatches: [(idx: Int, rawLevel: Int, title: String)] = []
            for (i, rawLine) in lines.enumerated() {
                let trimmed = rawLine.trimmingCharacters(in: trimChars)
                guard !trimmed.isEmpty else { continue }
                let prevBlank = (i == 0) || lines[i - 1].trimmingCharacters(in: trimChars).isEmpty
                let nextBlank = (i == lines.count - 1) || lines[i + 1].trimmingCharacters(in: trimChars).isEmpty
                if let rawLevel = matchHeadingLevel(
                    trimmed: trimmed,
                    prevBlank: prevBlank,
                    nextBlank: nextBlank,
                    rulePreset: .numbered,
                    customRegex: nil
                ) {
                    numberedMatches.append((idx: i, rawLevel: rawLevel, title: trimmed))
                }
            }
            if numberedMatches.count >= 2 {
                rawMatches = numberedMatches
            }
        }

        let hasVolumes = rawMatches.contains { $0.rawLevel == 1 }
        let chapters: [DetectedChapter] = rawMatches.map { match in
            let level = hasVolumes ? match.rawLevel : 1
            let snippet = extractPreviewSnippet(lines: lines, afterLine: match.idx)
            return DetectedChapter(
                id: match.idx,
                lineNumber: match.idx + 1,
                level: level,
                title: match.title,
                previewSnippet: snippet
            )
        }

        return BookStructureAnalysis(
            chapters: chapters,
            hasVolumes: hasVolumes,
            detectedLanguage: lang,
            resolvedParagraphMode: paraMode
        )
    }

    /// Escapes Markdown/Pandoc metacharacters in plain-text prose paragraphs so Pandoc never drops
    /// `---` as YAML metadata, `$...$` as LaTeX math, or `<角色>` as raw HTML tags.
    public static func escapePlainTextForMarkdown(_ text: String) -> String {
        guard !text.isEmpty else { return text }
        var out = ""
        out.reserveCapacity(text.count + 8)
        for ch in text {
            switch ch {
            case "\\", "`", "$", "~", "<", ">", "*", "_", "[", "]":
                out.append("\\")
                out.append(ch)
            default:
                out.append(ch)
            }
        }
        // Guard leading block-level syntax triggers at the start of a paragraph.
        if out.hasPrefix("#") || out.hasPrefix("|") || out.hasPrefix("=") {
            out = "\\" + out
        } else if out.hasPrefix("- ") || out.hasPrefix("+ ") {
            out = "\\" + out
        } else if let r = out.range(of: #"^(\d+)(\.\s)"#, options: .regularExpression) {
            let prefix = String(out[r])
            let escaped = prefix.replacingOccurrences(of: ".", with: "\\.")
            out.replaceSubrange(r, with: escaped)
        } else if out == "---" || out == "***" || out == "___"
            || (out.count >= 3 && out.allSatisfy({ $0 == "-" })) {
            out = "\\" + out
        }
        return out
    }

    private static func escapeHeadingTitleForMarkdown(_ title: String) -> String {
        var out = ""
        out.reserveCapacity(title.count + 4)
        for ch in title {
            switch ch {
            case "\\", "`", "$", "<", ">":
                out.append("\\")
                out.append(ch)
            default:
                out.append(ch)
            }
        }
        return out
    }

    /// Analyzes Markdown (respecting fenced code blocks) to find existing ATX headings or promotable chapter lines.
    public static func analyzeMarkdownChapters(
        _ markdown: String,
        rulePreset: ChapterRulePreset = .auto,
        customRegex: String = ""
    ) -> (analysis: BookStructureAnalysis, hasExistingHeadings: Bool, minHeadingLevel: Int) {
        let normalized = TextEncodingDetector.normalizeLineEndings(TextEncodingDetector.stripLeadingBOM(markdown))
        let lines = normalized.components(separatedBy: "\n")
        let lang = detectDocumentLanguage(normalized)
        let paraMode = resolveParagraphMode(lines: lines, requested: .auto)

        let compiledCustom: NSRegularExpression? = {
            let trimmed = customRegex.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            return try? NSRegularExpression(pattern: trimmed)
        }()

        var inCodeFence = false
        var fenceToken = ""
        var existingHeadings: [(idx: Int, level: Int, title: String)] = []

        for (i, rawLine) in lines.enumerated() {
            let trimmed = rawLine.trimmingCharacters(in: trimChars)
            if inCodeFence {
                if trimmed.hasPrefix(fenceToken) {
                    inCodeFence = false
                    fenceToken = ""
                }
                continue
            }
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                inCodeFence = true
                fenceToken = String(trimmed.prefix(3))
                continue
            }
            let nsRange = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
            if let m = atxHeadingRegex.firstMatch(in: trimmed, range: nsRange),
               let hashRange = Range(m.range(at: 1), in: trimmed),
               let titleRange = Range(m.range(at: 2), in: trimmed) {
                let level = trimmed[hashRange].count
                let title = String(trimmed[titleRange]).trimmingCharacters(in: trimChars)
                if !title.isEmpty {
                    existingHeadings.append((idx: i, level: level, title: title))
                }
            }
        }

        if existingHeadings.count >= 2 {
            let minLevel = existingHeadings.map(\.level).min() ?? 1
            let hasH1 = existingHeadings.contains { $0.level == 1 }
            let hasH2 = existingHeadings.contains { $0.level == 2 }
            let chapters = existingHeadings.map { h in
                DetectedChapter(
                    id: h.idx,
                    lineNumber: h.idx + 1,
                    level: h.level,
                    title: h.title,
                    previewSnippet: extractPreviewSnippet(lines: lines, afterLine: h.idx)
                )
            }
            return (
                analysis: BookStructureAnalysis(
                    chapters: chapters,
                    hasVolumes: hasH1 && hasH2,
                    detectedLanguage: lang,
                    resolvedParagraphMode: paraMode
                ),
                hasExistingHeadings: true,
                minHeadingLevel: minLevel
            )
        }

        // Fall back to scanning non-code lines (unwrapping bold/HTML emphasis wrappers) for chapter patterns.
        func scanPromotable(preset: ChapterRulePreset) -> [(idx: Int, rawLevel: Int, title: String)] {
            var matches: [(idx: Int, rawLevel: Int, title: String)] = []
            var codeOpen = false
            var fence = ""
            for (i, rawLine) in lines.enumerated() {
                let trimmed = rawLine.trimmingCharacters(in: trimChars)
                if codeOpen {
                    if trimmed.hasPrefix(fence) { codeOpen = false; fence = "" }
                    continue
                }
                if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                    codeOpen = true
                    fence = String(trimmed.prefix(3))
                    continue
                }
                guard !trimmed.isEmpty, !trimmed.hasPrefix("#") else { continue }
                let unwrapped = unwrapInlineEmphasis(trimmed)
                let prevBlank = (i == 0) || lines[i - 1].trimmingCharacters(in: trimChars).isEmpty
                let nextBlank = (i == lines.count - 1) || lines[i + 1].trimmingCharacters(in: trimChars).isEmpty
                if let lvl = matchHeadingLevel(
                    trimmed: unwrapped,
                    prevBlank: prevBlank,
                    nextBlank: nextBlank,
                    rulePreset: preset,
                    customRegex: compiledCustom
                ) {
                    matches.append((idx: i, rawLevel: lvl, title: unwrapped))
                }
            }
            return matches
        }

        var rawMatches = scanPromotable(preset: rulePreset)
        if rulePreset == .auto && rawMatches.count < 2 {
            let numbered = scanPromotable(preset: .numbered)
            if numbered.count >= 2 { rawMatches = numbered }
        }

        let hasVolumes = rawMatches.contains { $0.rawLevel == 1 }
        let chapters = rawMatches.map { m in
            DetectedChapter(
                id: m.idx,
                lineNumber: m.idx + 1,
                level: hasVolumes ? m.rawLevel : 1,
                title: m.title,
                previewSnippet: extractPreviewSnippet(lines: lines, afterLine: m.idx)
            )
        }
        return (
            analysis: BookStructureAnalysis(
                chapters: chapters,
                hasVolumes: hasVolumes,
                detectedLanguage: lang,
                resolvedParagraphMode: paraMode
            ),
            hasExistingHeadings: false,
            minHeadingLevel: hasVolumes ? 1 : (chapters.isEmpty ? 1 : 1)
        )
    }

    /// Promotes chapter headings inside Markdown when needed and returns the exact Pandoc EPUB `--split-level`.
    public static func promoteMarkdownHeadingsIfNeeded(
        _ markdown: String,
        rulePreset: ChapterRulePreset = .auto,
        customRegex: String = "",
        excludedLineIndices: Set<Int> = []
    ) -> (markdown: String, splitLevel: Int?, chapterCount: Int, detectedLanguage: String) {
        let normalized = TextEncodingDetector.normalizeLineEndings(TextEncodingDetector.stripLeadingBOM(markdown))
        let res = analyzeMarkdownChapters(normalized, rulePreset: rulePreset, customRegex: customRegex)
        let lines = normalized.components(separatedBy: "\n")

        if res.hasExistingHeadings {
            var outLines = lines
            if !excludedLineIndices.isEmpty {
                for ch in res.analysis.chapters where excludedLineIndices.contains(ch.id) && outLines.indices.contains(ch.id) {
                    outLines[ch.id] = ch.title
                }
            }
            let remaining = res.analysis.chapters.filter { !excludedLineIndices.contains($0.id) }
            let hasH1 = remaining.contains { $0.level == 1 }
            let hasH2 = remaining.contains { $0.level == 2 }
            let minRemaining = remaining.map(\.level).min() ?? res.minHeadingLevel
            let splitLevel: Int? = {
                guard !remaining.isEmpty else { return nil }
                if hasH1 && hasH2 { return 2 }
                if minRemaining >= 2 { return min(3, minRemaining) }
                return 1
            }()
            return (
                markdown: outLines.joined(separator: "\n"),
                splitLevel: splitLevel,
                chapterCount: remaining.count,
                detectedLanguage: res.analysis.detectedLanguage
            )
        }

        let active = res.analysis.chapters.filter { !excludedLineIndices.contains($0.id) }
        guard !active.isEmpty else {
            return (
                markdown: normalized,
                splitLevel: nil,
                chapterCount: 0,
                detectedLanguage: res.analysis.detectedLanguage
            )
        }

        var byLine: [Int: DetectedChapter] = [:]
        for ch in active { byLine[ch.id] = ch }
        var outLines = lines
        for (idx, ch) in byLine where outLines.indices.contains(idx) {
            let hashes = String(repeating: "#", count: max(1, min(3, ch.level)))
            outLines[idx] = "\(hashes) \(ch.title)"
        }
        return (
            markdown: outLines.joined(separator: "\n"),
            splitLevel: res.analysis.hasVolumes ? 2 : 1,
            chapterCount: active.count,
            detectedLanguage: res.analysis.detectedLanguage
        )
    }

    private static func unwrapInlineEmphasis(_ trimmed: String) -> String {
        var cur = trimmed
        for _ in 0..<2 {
            let r = NSRange(cur.startIndex..<cur.endIndex, in: cur)
            if let m = htmlBoldWrapRegex.firstMatch(in: cur, range: r),
               let inner = Range(m.range(at: 1), in: cur) {
                cur = String(cur[inner]).trimmingCharacters(in: trimChars)
                continue
            }
            if let m = inlineEmphasisWrapRegex.firstMatch(in: cur, range: r),
               let inner = Range(m.range(at: 1), in: cur) {
                cur = String(cur[inner]).trimmingCharacters(in: trimChars)
                continue
            }
            break
        }
        return cur
    }

    public static func structureToMarkdown(
        rawText: String,
        rulePreset: ChapterRulePreset = .auto,
        customRegex: String = "",
        paragraphMode: PlainTextParagraphMode = .auto,
        excludedLineIndices: Set<Int> = []
    ) -> (markdown: String, analysis: BookStructureAnalysis) {
        var normalized = TextEncodingDetector.normalizeLineEndings(TextEncodingDetector.stripLeadingBOM(rawText))
        if paragraphMode == .auto {
            normalized = OCRTextRepairService.cleanDoubleSpacedPlainText(normalized).text
        }
        let lines = normalized.components(separatedBy: "\n")
        let analysis = analyzeChapters(rawText: normalized, rulePreset: rulePreset, customRegex: customRegex)
        let resolvedMode = resolveParagraphMode(lines: lines, requested: paragraphMode)

        var headingByLine: [Int: DetectedChapter] = [:]
        for chapter in analysis.chapters where !excludedLineIndices.contains(chapter.id) {
            headingByLine[chapter.id] = chapter
        }

        var blocks: [String] = []
        var paraBuffer: [String] = []

        func joinProseLines(_ buffer: [String]) -> String {
            guard !buffer.isEmpty else { return "" }
            var out = buffer[0]
            for next in buffer.dropFirst() {
                if let lastScalar = out.unicodeScalars.last,
                   let firstScalar = next.unicodeScalars.first,
                   isCJKScalar(lastScalar) || isCJKScalar(firstScalar) {
                    out += next
                } else {
                    out += " " + next
                }
            }
            return out
        }

        func flushBuffer() {
            guard !paraBuffer.isEmpty else { return }
            let joined = joinProseLines(paraBuffer).trimmingCharacters(in: trimChars)
            if !joined.isEmpty {
                blocks.append(escapePlainTextForMarkdown(joined))
            }
            paraBuffer.removeAll()
        }

        for (i, rawLine) in lines.enumerated() {
            let curStartsIndent = rawLine.hasPrefix("\u{3000}") || rawLine.hasPrefix("  ") || rawLine.hasPrefix("\t")
            let trimmed = rawLine.trimmingCharacters(in: trimChars)

            if let chapter = headingByLine[i] {
                flushBuffer()
                let hashes = String(repeating: "#", count: max(1, min(3, chapter.level)))
                blocks.append("\(hashes) \(escapeHeadingTitleForMarkdown(chapter.title))")
                continue
            }

            if trimmed.isEmpty {
                flushBuffer()
                continue
            }

            if resolvedMode == .singleNewline {
                flushBuffer()
                blocks.append(escapePlainTextForMarkdown(trimmed))
            } else {
                // Blank-line mode: respect indentation and CJK sentence endings so paragraphs never glue together.
                if let prev = paraBuffer.last, shouldBreakInlineParagraph(previous: prev, current: trimmed, curStartsIndent: curStartsIndent) {
                    flushBuffer()
                }
                paraBuffer.append(trimmed)
            }
        }
        flushBuffer()

        let finalAnalysis = BookStructureAnalysis(
            chapters: analysis.chapters,
            hasVolumes: analysis.hasVolumes,
            detectedLanguage: analysis.detectedLanguage,
            resolvedParagraphMode: resolvedMode
        )
        return (blocks.joined(separator: "\n\n"), finalAnalysis)
    }

    private static func isCJKScalar(_ s: Unicode.Scalar) -> Bool {
        let v = s.value
        return (0x4E00...0x9FFF).contains(v)
            || (0x3400...0x4DBF).contains(v)
            || (0x3000...0x303F).contains(v)
            || (0x3040...0x30FF).contains(v)
            || (0xFF00...0xFFEF).contains(v)
    }

    private static func shouldBreakInlineParagraph(previous: String, current: String, curStartsIndent: Bool) -> Bool {
        if curStartsIndent { return true }
        let hasCJK = previous.unicodeScalars.contains(where: isCJKScalar)
        let cjkEndsSentence = "。！？…”」』".contains(where: { previous.hasSuffix(String($0)) })
        if hasCJK && cjkEndsSentence { return true }
        let anyEndsSentence = cjkEndsSentence || ".!?".contains(where: { previous.hasSuffix(String($0)) })
        if !hasCJK && previous.count >= 55 && previous.count <= 85 {
            return false
        }
        if previous.count >= 45 { return false }
        return anyEndsSentence
    }

    private static func stripBalancedOuterBrackets(_ text: String) -> String {
        let pairs: [(String, String)] = [("【", "】"), ("[", "]"), ("（", "）")]
        for (open, close) in pairs where text.hasPrefix(open) {
            let afterOpen = text.index(text.startIndex, offsetBy: open.count)
            guard let closeRange = text.range(of: close, range: afterOpen..<text.endIndex) else { continue }
            let inner = String(text[afterOpen..<closeRange.lowerBound]).trimmingCharacters(in: trimChars)
            let rest = String(text[closeRange.upperBound...]).trimmingCharacters(in: trimChars)
            if !inner.isEmpty {
                return rest.isEmpty ? inner : "\(inner) \(rest)"
            }
        }
        return text
    }

    private static func hasBalancedQuotesOrBrackets(_ text: String) -> Bool {
        let pairs: [(Character, Character)] = [
            ("“", "”"), ("「", "」"), ("『", "』"), ("《", "》"), ("（", "）"), ("(", ")"), ("【", "】"),
        ]
        guard let last = text.last else { return false }
        for (open, close) in pairs where last == close {
            return text.contains(open)
        }
        return false
    }

    private static func matchHeadingLevel(
        trimmed: String,
        prevBlank: Bool,
        nextBlank: Bool,
        rulePreset: ChapterRulePreset,
        customRegex: NSRegularExpression?
    ) -> Int? {
        let candidate = stripBalancedOuterBrackets(trimmed)
        let range = NSRange(candidate.startIndex..<candidate.endIndex, in: candidate)

        if rulePreset == .custom {
            guard let customRegex else { return nil }
            guard candidate.count <= 80 else { return nil }
            return customRegex.firstMatch(in: candidate, range: range) != nil ? 2 : nil
        }

        // Reject prose sentences like "第一回，米格以为..."
        if quantifierSentenceRejectRegex.firstMatch(in: candidate, range: range) != nil {
            return nil
        }

        let isEnglishMode = (rulePreset == .englishBook)
        let maxLen = isEnglishMode ? 80 : 56
        guard candidate.count <= maxLen else { return nil }

        // Reject sentence-like lines containing periods/semicolons or ending with narrative punctuation.
        if candidate.contains("。") || candidate.contains("；") {
            return nil
        }
        if containsMidSentenceBangOrQuestion(candidate) {
            return nil
        }
        if candidate.count > 14 {
            let strictBadEndings: [Character] = ["，", "、", "；", "。", ","]
            if let last = candidate.last, strictBadEndings.contains(last) {
                return nil
            }
            let quoteBadEndings: [Character] = ["”", "」", "』", "》", "）", ")"]
            if let last = candidate.last, quoteBadEndings.contains(last), !hasBalancedQuotesOrBrackets(candidate) {
                return nil
            }
        }

        if rulePreset == .auto || rulePreset == .chineseNovel {
            if zhVolumeRegex.firstMatch(in: candidate, range: range) != nil { return 1 }
            if zhChapterDelimitedRegex.firstMatch(in: candidate, range: range) != nil { return 2 }
            if candidate.count <= 22,
               !candidate.contains("，"),
               !candidate.contains(","),
               !candidate.contains("！"),
               !candidate.contains("？"),
               let m = zhChapterCompactRegex.firstMatch(in: candidate, range: range),
               let tailRange = Range(m.range(at: 1), in: candidate) {
                let tail = String(candidate[tailRange])
                if !compactNarrativePrefixes.contains(where: { tail.hasPrefix($0) }) {
                    return 2
                }
            }
            if zhSpecialRegex.firstMatch(in: candidate, range: range) != nil { return 2 }
        }

        if rulePreset == .auto || rulePreset == .englishBook {
            if enVolumeRegex.firstMatch(in: candidate, range: range) != nil { return 1 }
            if enChapterRegex.firstMatch(in: candidate, range: range) != nil { return 2 }
            if enSpecialRegex.firstMatch(in: candidate, range: range) != nil { return 2 }
        }

        if rulePreset == .numbered {
            guard candidate.count <= 32, (prevBlank || nextBlank) else { return nil }
            guard !candidate.contains("。"), !candidate.contains("；"), !candidate.contains("，"), !candidate.contains(",") else { return nil }
            guard dateLikeLineRegex.firstMatch(in: candidate, range: range) == nil else { return nil }
            if numberedRegex.firstMatch(in: candidate, range: range) != nil { return 2 }
        }

        return nil
    }

    private static func containsMidSentenceBangOrQuestion(_ text: String) -> Bool {
        let chars = Array(text)
        guard chars.count >= 2 else { return false }
        let closers: Set<Character> = ["”", "」", "』", "》", "）", ")"]
        for i in 0..<(chars.count - 1) {
            let c = chars[i]
            if c == "！" || c == "？" {
                let next = chars[i + 1]
                if next.isWhitespace || closers.contains(next) { continue }
                if text.count > 22 {
                    return true
                }
            }
        }
        return false
    }

    private static func extractPreviewSnippet(lines: [String], afterLine: Int) -> String {
        var idx = afterLine + 1
        while idx < lines.count {
            let candidate = lines[idx].trimmingCharacters(in: trimChars)
            if !candidate.isEmpty {
                return candidate.count > 40 ? String(candidate.prefix(40)) + "…" : candidate
            }
            idx += 1
        }
        return ""
    }

    // MARK: - Cover Image Optimizer

    /// Resizes and compresses a cover image so EPUBs stay lightweight and fast on e-ink readers.
    public static func optimizeCoverImage(
        at sourceURL: URL,
        into destinationURL: URL,
        maxLongEdge: CGFloat = 1600,
        jpegQuality: CGFloat = 0.85
    ) -> URL {
        let fm = FileManager.default
        guard fm.fileExists(atPath: sourceURL.path) else { return sourceURL }
        guard let src = CGImageSourceCreateWithURL(sourceURL as CFURL, nil) else {
            return sourceURL
        }

        let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
        let width = (props?[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue ?? 0
        let height = (props?[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue ?? 0
        let maxDim = max(width, height)
        let ext = sourceURL.pathExtension.lowercased()
        let fileSize = (try? fm.attributesOfItem(atPath: sourceURL.path)[.size] as? Int64) ?? Int64.max

        // Already compact JPEG within bounds: copy directly.
        if (ext == "jpg" || ext == "jpeg") && maxDim > 0 && maxDim <= Double(maxLongEdge) && fileSize <= 500_000 {
            try? fm.removeItem(at: destinationURL)
            if (try? fm.copyItem(at: sourceURL, to: destinationURL)) != nil {
                return destinationURL
            }
            return sourceURL
        }

        let thumbOpts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: Int(max(200, maxLongEdge)),
        ]
        guard let thumb = CGImageSourceCreateThumbnailAtIndex(src, 0, thumbOpts as CFDictionary) else {
            return sourceURL
        }

        try? fm.removeItem(at: destinationURL)
        guard let dest = CGImageDestinationCreateWithURL(
            destinationURL as CFURL,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else {
            return sourceURL
        }
        let destProps: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: max(0.3, min(1.0, jpegQuality)),
        ]
        CGImageDestinationAddImage(dest, thumb, destProps as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            return sourceURL
        }
        return destinationURL
    }

    // MARK: - AI Layout Polish Fidelity Guard

    /// Ensures AI layout polishing only fixed formatting and never paraphrased or truncated prose.
    public static func evaluatePolishFidelity(original: String, polished: String) -> PolishFidelityResult {
        let origNorm = stripFormattingNoise(original)
        let polNorm = stripFormattingNoise(polished)

        guard !origNorm.isEmpty else {
            return PolishFidelityResult(accepted: true, charDeltaRatio: 0, bigramSimilarity: 1.0, reason: nil)
        }
        guard !polNorm.isEmpty else {
            return PolishFidelityResult(
                accepted: false,
                charDeltaRatio: 1.0,
                bigramSimilarity: 0.0,
                reason: "empty_output"
            )
        }

        let origCount = origNorm.count
        let polCount = polNorm.count
        let charDelta = Double(abs(origCount - polCount)) / Double(max(1, origCount))

        let similarity = bigramJaccard(origNorm, polNorm)
        let origHeadings = countATXHeadings(original)
        if origHeadings >= 1 {
            let polHeadings = countATXHeadings(polished)
            let droppedTooMany = polHeadings == 0 || Double(origHeadings - polHeadings) / Double(origHeadings) > 0.20
            if droppedTooMany {
                return PolishFidelityResult(
                    accepted: false,
                    charDeltaRatio: charDelta,
                    bigramSimilarity: similarity,
                    reason: "headings_lost"
                )
            }
        }
        if charDelta > 0.12 {
            return PolishFidelityResult(
                accepted: false,
                charDeltaRatio: charDelta,
                bigramSimilarity: similarity,
                reason: "length_drift"
            )
        }
        if similarity < 0.88 {
            return PolishFidelityResult(
                accepted: false,
                charDeltaRatio: charDelta,
                bigramSimilarity: similarity,
                reason: "content_rewrite"
            )
        }
        return PolishFidelityResult(
            accepted: true,
            charDeltaRatio: charDelta,
            bigramSimilarity: similarity,
            reason: nil
        )
    }

    private static func countATXHeadings(_ markdown: String) -> Int {
        var count = 0
        var inCode = false
        var fence = ""
        for line in markdown.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            let t = line.trimmingCharacters(in: trimChars)
            if inCode {
                if t.hasPrefix(fence) { inCode = false; fence = "" }
                continue
            }
            if t.hasPrefix("```") || t.hasPrefix("~~~") {
                inCode = true
                fence = String(t.prefix(3))
                continue
            }
            let r = NSRange(t.startIndex..<t.endIndex, in: t)
            if atxHeadingRegex.firstMatch(in: t, range: r) != nil {
                count += 1
            }
        }
        return count
    }

    private static let markdownNoiseChars: Set<Unicode.Scalar> = Set("#*_`>-|[]".unicodeScalars)

    private static func stripFormattingNoise(_ text: String) -> [Unicode.Scalar] {
        text.unicodeScalars.filter { scalar in
            if CharacterSet.whitespacesAndNewlines.contains(scalar) { return false }
            if markdownNoiseChars.contains(scalar) { return false }
            return true
        }
    }

    private static func bigramJaccard(_ a: [Unicode.Scalar], _ b: [Unicode.Scalar]) -> Double {
        if a.count < 2 || b.count < 2 {
            return a == b ? 1.0 : 0.0
        }
        var setA = Set<UInt64>()
        setA.reserveCapacity(a.count)
        for i in 0..<(a.count - 1) {
            setA.insert((UInt64(a[i].value) << 32) | UInt64(a[i + 1].value))
        }
        var setB = Set<UInt64>()
        setB.reserveCapacity(b.count)
        for i in 0..<(b.count - 1) {
            setB.insert((UInt64(b[i].value) << 32) | UInt64(b[i + 1].value))
        }
        let intersection = setA.intersection(setB).count
        let union = setA.union(setB).count
        guard union > 0 else { return 1.0 }
        return Double(intersection) / Double(union)
    }
}
