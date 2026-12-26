import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// MARK: - Text Encoding Detection

public enum TextEncodingDetector {
    /// Decodes raw text bytes trying BOMs, strict UTF-8, legacy CJK encodings, and Latin-1 fallback.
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

        // 3. Strict UTF-8
        if let utf8 = String(data: data, encoding: .utf8) {
            return (normalizeLineEndings(stripLeadingBOM(utf8)), "UTF-8")
        }

        // 4. GB18030 (superset of GBK / GB2312)
        let gbEnc = String.Encoding(
            rawValue: CFStringConvertEncodingToNSStringEncoding(
                CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
            )
        )
        if let gbText = String(data: data, encoding: gbEnc) {
            return (normalizeLineEndings(stripLeadingBOM(gbText)), "GB18030")
        }

        // 5. Big5
        let big5Enc = String.Encoding(
            rawValue: CFStringConvertEncodingToNSStringEncoding(
                CFStringEncoding(CFStringEncodings.big5.rawValue)
            )
        )
        if let big5Text = String(data: data, encoding: big5Enc) {
            return (normalizeLineEndings(stripLeadingBOM(big5Text)), "Big5")
        }

        // 6. Shift-JIS
        if let sjisText = String(data: data, encoding: .shiftJIS) {
            return (normalizeLineEndings(stripLeadingBOM(sjisText)), "Shift-JIS")
        }

        // 7. ISO-Latin-1 fallback
        if let latin = String(data: data, encoding: .isoLatin1) {
            return (normalizeLineEndings(stripLeadingBOM(latin)), "ISO-8859-1")
        }
        return nil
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
    private static let traditionalMarkers: Set<Unicode.Scalar> = Set("們這來個說時會為經學國發實與點動還開關書語體寫畫見現長門問間體總結".unicodeScalars)
    private static let simplifiedMarkers: Set<Unicode.Scalar> = Set("们这来个说时会为经学国发实与点动还开关书语体写画见现长门问间体总结".unicodeScalars)

    // Compiled regex patterns for chapter detection.
    private static let zhVolumeRegex = try! NSRegularExpression(
        pattern: #"^第[零一二三四五六七八九十百千万两〇0-9]+[卷部辑篇](?:[\s　:：·\-—]+.+)?$"#
    )
    private static let enVolumeRegex = try! NSRegularExpression(
        pattern: #"^(?:Volume|Vol\.?|Part|Book)\s+[0-9IVXLCDM]+(?:[\s:.\-—]+.+)?$"#,
        options: [.caseInsensitive]
    )
    private static let zhChapterRegex = try! NSRegularExpression(
        pattern: #"^第[零一二三四五六七八九十百千万两〇0-9]+[章节回集话幕](?:[\s　:：·\-—]+.+)?$"#
    )
    private static let zhSpecialRegex = try! NSRegularExpression(
        pattern: #"^(?:序[章言幕]?|楔子|引子|前言|尾声|后记|终章|完结感言|番外)(?:[\s　:：·\-—]+.+)?$"#
    )
    private static let enChapterRegex = try! NSRegularExpression(
        pattern: #"^(?:Chapter|Ch\.?)\s+[0-9IVXLCDM]+(?:[\s:.\-—]+.+)?$"#,
        options: [.caseInsensitive]
    )
    private static let enSpecialRegex = try! NSRegularExpression(
        pattern: #"^(?:Prologue|Epilogue|Introduction|Preface|Appendix)(?:[\s:.\-—]+.+)?$"#,
        options: [.caseInsensitive]
    )
    private static let numberedRegex = try! NSRegularExpression(
        pattern: #"^(?:[一二三四五六七八九十百]+、|\d{1,4}[\.、])\s*\S+"#
    )
    private static let quantifierSentenceRejectRegex = try! NSRegularExpression(
        pattern: #"^第[零一二三四五六七八九十百千万两〇0-9]+[章节回集话幕卷部辑篇][,，、。；]"#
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

    public static func parseYAMLFrontmatter(_ markdown: String) -> (title: String?, author: String?, lang: String?, body: String) {
        let normalized = TextEncodingDetector.normalizeLineEndings(TextEncodingDetector.stripLeadingBOM(markdown))
        guard normalized.hasPrefix("---\n") else {
            return (nil, nil, nil, normalized)
        }
        let lines = normalized.components(separatedBy: "\n")
        guard lines.count >= 3 else {
            return (nil, nil, nil, normalized)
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
            return (nil, nil, nil, normalized)
        }

        var title: String?
        var author: String?
        var lang: String?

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
            default: break
            }
        }

        let body = lines[(endIdx + 1)...].joined(separator: "\n")
        return (title, author, lang, body)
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

    public static func structureToMarkdown(
        rawText: String,
        rulePreset: ChapterRulePreset = .auto,
        customRegex: String = "",
        paragraphMode: PlainTextParagraphMode = .auto,
        excludedLineIndices: Set<Int> = []
    ) -> (markdown: String, analysis: BookStructureAnalysis) {
        let normalized = TextEncodingDetector.normalizeLineEndings(TextEncodingDetector.stripLeadingBOM(rawText))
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
                blocks.append(joined)
            }
            paraBuffer.removeAll()
        }

        for (i, rawLine) in lines.enumerated() {
            let trimmed = rawLine.trimmingCharacters(in: trimChars)

            if let chapter = headingByLine[i] {
                flushBuffer()
                let hashes = String(repeating: "#", count: max(1, min(3, chapter.level)))
                blocks.append("\(hashes) \(chapter.title)")
                continue
            }

            if trimmed.isEmpty {
                flushBuffer()
                continue
            }

            if resolvedMode == .singleNewline {
                flushBuffer()
                blocks.append(trimmed)
            } else {
                // Blank-line mode: group consecutive lines unless they are short dialogue/standalone lines.
                if let prev = paraBuffer.last, shouldBreakInlineParagraph(previous: prev, current: trimmed) {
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

    private static func shouldBreakInlineParagraph(previous: String, current: String) -> Bool {
        // In blank-line mode with mixed Chinese hard wraps, keep merging wrapped lines (<45 chars without terminal punctuation).
        let prevLen = previous.count
        let curStartsIndent = current.hasPrefix("\u{3000}")
        if curStartsIndent { return true }
        if prevLen >= 45 { return false }
        let endsSentence = "。！？…”」』".contains(where: { previous.hasSuffix(String($0)) })
        return endsSentence
    }

    private static func matchHeadingLevel(
        trimmed: String,
        prevBlank: Bool,
        nextBlank: Bool,
        rulePreset: ChapterRulePreset,
        customRegex: NSRegularExpression?
    ) -> Int? {
        let range = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)

        if rulePreset == .custom {
            guard let customRegex else { return nil }
            guard trimmed.count <= 64 else { return nil }
            return customRegex.firstMatch(in: trimmed, range: range) != nil ? 2 : nil
        }

        // Reject prose sentences like "第一回，米格以为..."
        if quantifierSentenceRejectRegex.firstMatch(in: trimmed, range: range) != nil {
            return nil
        }

        let isEnglishMode = (rulePreset == .englishBook)
        let maxLen = isEnglishMode ? 64 : 42
        guard trimmed.count <= maxLen else { return nil }

        // Reject sentence-like lines containing periods/semicolons or ending with narrative punctuation when long.
        if trimmed.contains("。") || trimmed.contains("；") {
            return nil
        }
        if containsMidSentenceBangOrQuestion(trimmed) {
            return nil
        }
        if trimmed.count > 14 {
            let badEndings: [Character] = ["，", "、", "；", "。", "”", "」", ","]
            if let last = trimmed.last, badEndings.contains(last) {
                return nil
            }
        }

        if rulePreset == .auto || rulePreset == .chineseNovel {
            if zhVolumeRegex.firstMatch(in: trimmed, range: range) != nil { return 1 }
            if zhChapterRegex.firstMatch(in: trimmed, range: range) != nil { return 2 }
            if zhSpecialRegex.firstMatch(in: trimmed, range: range) != nil { return 2 }
        }

        if rulePreset == .auto || rulePreset == .englishBook {
            if enVolumeRegex.firstMatch(in: trimmed, range: range) != nil { return 1 }
            if enChapterRegex.firstMatch(in: trimmed, range: range) != nil { return 2 }
            if enSpecialRegex.firstMatch(in: trimmed, range: range) != nil { return 2 }
        }

        if rulePreset == .numbered {
            guard trimmed.count <= 32, (prevBlank || nextBlank) else { return nil }
            if numberedRegex.firstMatch(in: trimmed, range: range) != nil { return 2 }
        }

        return nil
    }

    private static func containsMidSentenceBangOrQuestion(_ text: String) -> Bool {
        let chars = Array(text)
        guard chars.count >= 2 else { return false }
        for i in 0..<(chars.count - 1) {
            let c = chars[i]
            if c == "！" || c == "？" {
                let next = chars[i + 1]
                if !next.isWhitespace && next != "”" && next != "」" {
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
