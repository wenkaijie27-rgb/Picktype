import AppKit
import Foundation
import PDFKit

// MARK: - Layer 3 Document Intelligence Models

public enum DocumentParseFramework: String, CaseIterable, Identifiable, Codable, Sendable {
    case auto
    case nativeFast
    case picktypeVLM
    case markitdown
    case docling

    public var id: String { rawValue }

    public var isFullOnly: Bool {
        switch self {
        case .auto, .nativeFast: false
        case .picktypeVLM, .markitdown, .docling: true
        }
    }

    public func localizedLabel(_ lang: AppLanguage) -> String {
        switch self {
        case .auto: L10n.t("自动选择", "Auto", lang)
        case .nativeFast: L10n.t("快速纯规则", "Fast Rule-Based", lang)
        case .picktypeVLM: L10n.t("内置视觉版面", "Built-in Layout Vision", lang)
        case .markitdown: "MarkItDown"
        case .docling: "Docling"
        }
    }
}

public enum DocumentTranslateMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case off
    case translatedOnly
    case bilingual

    public var id: String { rawValue }

    public func localizedLabel(_ lang: AppLanguage) -> String {
        switch self {
        case .off: L10n.t("不翻译", "Off", lang)
        case .translatedOnly: L10n.t("转为译文", "Translated", lang)
        case .bilingual: L10n.t("双语对照", "Bilingual", lang)
        }
    }
}

public enum MarkdownBlockKind: String, Equatable, Sendable {
    case fencedCode
    case horizontalRule
    case blank
    case heading
    case mediaOrTable
    case figure
    case prose
}

public struct MarkdownBlock: Equatable, Sendable {
    public let kind: MarkdownBlockKind
    public let text: String
    public let headingPrefix: String
    public let imageTarget: String

    public init(kind: MarkdownBlockKind, text: String, headingPrefix: String = "", imageTarget: String = "") {
        self.kind = kind
        self.text = text
        self.headingPrefix = headingPrefix
        self.imageTarget = imageTarget
    }

    public var isTranslatable: Bool {
        kind == .heading
            || kind == .prose
            || (kind == .figure && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    public var renderedOriginal: String {
        if kind == .figure {
            return "![\(text)](\(imageTarget))"
        }
        return headingPrefix + text
    }
}

public enum PolishBackendResolution: Equatable, Sendable {
    case localGeneralLLM(modelID: String)
    case byokAPI(model: String)
    case unavailableSpecialistOnly(currentModel: String)
    case unavailableNoAPIKey
}

// MARK: - Pure Markdown / PDF / BYOK Helpers

public enum DocumentMarkdownPipeline {
    private static let specialistMTTokens: [String] = [
        "hy-mt", "hy_mt", "hunyuan", "translategemma",
        "nllb", "madlad", "m2m100", "opus-mt", "seamless",
    ]

    /// Returns true for dedicated translation-only models that ignore formatting/proofread instructions.
    public static func isSpecialistTranslationModel(_ modelID: String) -> Bool {
        let low = modelID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if low.isEmpty { return false }
        if low == ModelCatalog.appleTranslationID.lowercased() { return true }
        return specialistMTTokens.contains(where: { low.contains($0) })
    }

    /// Resolves which backend can safely perform AI layout polishing without invoking specialist MT models.
    @MainActor
    public static func resolvePolishBackend(
        settings: AppSettings,
        isLite: Bool,
        hasAPIKey: Bool
    ) -> PolishBackendResolution {
        if isLite {
            return hasAPIKey ? .byokAPI(model: settings.customAPIModel) : .unavailableNoAPIKey
        }
        if settings.translationEngine == .customAPI && hasAPIKey {
            return .byokAPI(model: settings.customAPIModel)
        }
        let explicitProofread = settings.selectedProofreadModel.trimmingCharacters(in: .whitespacesAndNewlines)
        let localModel = explicitProofread.isEmpty
            ? ModelResolver.modelArgument(.translateLocal, settings: settings)
            : explicitProofread
        if !localModel.isEmpty && !isSpecialistTranslationModel(localModel) {
            return .localGeneralLLM(modelID: localModel)
        }
        if hasAPIKey {
            return .byokAPI(model: settings.customAPIModel)
        }
        let displayModel = localModel.isEmpty ? settings.selectedTranslationModel : localModel
        return .unavailableSpecialistOnly(currentModel: displayModel)
    }

    /// Calls Picktype's dedicated `/api/polish_markdown` endpoint backed by a general local LLM.
    public static func callLocalMLXPolish(
        baseURL: URL,
        modelID: String,
        systemPrompt: String,
        chunk: String
    ) async throws -> String {
        var request = URLRequest(url: baseURL.appendingPathComponent("api/polish_markdown"))
        BackendAuth.authorize(&request)
        request.httpMethod = "POST"
        request.timeoutInterval = 120
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let payload: [String: Any] = [
            "text": chunk,
            "system_prompt": systemPrompt,
            "model_id": modelID,
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? -1
            let detail = String(data: data.prefix(240), encoding: .utf8) ?? ""
            throw DocumentConverterError.aiStepFailed("Polish API \(code): \(detail)")
        }
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let polished = obj["polished_text"] as? String else {
            throw DocumentConverterError.aiStepFailed("Polish API response missing polished_text")
        }
        return polished.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public struct HeadingEntry: Equatable, Sendable {
        public let id: Int
        public let lineIndex: Int
        public let level: Int
        public let text: String

        public init(id: Int, lineIndex: Int, level: Int, text: String) {
            self.id = id
            self.lineIndex = lineIndex
            self.level = level
            self.text = text
        }
    }

    public struct TOCDecision: Equatable, Sendable {
        public let id: Int
        public let action: String // "keep" | "merge_with_next" | "drop"
        public let level: Int
        public let title: String

        public init(id: Int, action: String, level: Int, title: String) {
            self.id = id
            self.action = action
            self.level = level
            self.title = title
        }
    }

    /// Extracts ATX Markdown headings (`#`..`###`) outside fenced code blocks for 1-pass TOC review.
    public static func extractMarkdownHeadings(_ markdown: String) -> [HeadingEntry] {
        let lines = markdown.replacingOccurrences(of: "\r\n", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map(String.init)
        var inCode = false
        var out: [HeadingEntry] = []
        for (idx, raw) in lines.enumerated() {
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                inCode.toggle()
                continue
            }
            if inCode { continue }
            var level = 0
            for ch in trimmed {
                if ch == "#" { level += 1 } else { break }
            }
            if (1...3).contains(level),
               trimmed.count > level,
               trimmed[trimmed.index(trimmed.startIndex, offsetBy: level)] == " " {
                let text = trimmed.dropFirst(level + 1).trimmingCharacters(in: .whitespaces)
                if !text.isEmpty {
                    out.append(HeadingEntry(id: out.count, lineIndex: idx, level: level, text: text))
                }
            }
        }
        return out
    }

    /// Applies verified keep/merge_with_next/drop heading decisions without altering any body prose.
    public static func applyReviewedTOC(
        to markdown: String,
        headings: [HeadingEntry],
        decisions: [TOCDecision]
    ) -> String {
        guard !headings.isEmpty, !decisions.isEmpty else { return markdown }
        var byID: [Int: TOCDecision] = [:]
        for d in decisions { byID[d.id] = d }
        var lines = markdown.replacingOccurrences(of: "\r\n", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map(String.init)
        var keptCount = 0
        var dropLineIndices = Set<Int>()
        var replacements: [Int: String] = [:]

        var i = 0
        while i < headings.count {
            let cur = headings[i]
            guard let dec = byID[cur.id] else {
                keptCount += 1
                i += 1
                continue
            }
            let act = dec.action.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let lvl = max(1, min(3, dec.level))
            let hashes = String(repeating: "#", count: lvl)
            let cleanedTitle = dec.title.trimmingCharacters(in: .whitespacesAndNewlines)

            if act == "drop" {
                dropLineIndices.insert(cur.lineIndex)
                i += 1
                continue
            }
            if act == "merge_with_next", i + 1 < headings.count {
                let nxt = headings[i + 1]
                let mergedTitle = (!cleanedTitle.isEmpty && cleanedTitle != cur.text)
                    ? cleanedTitle
                    : PDFDocumentInspector.mergeHeadingTexts(cur.text, nxt.text)
                replacements[cur.lineIndex] = "\(hashes) \(mergedTitle)"
                dropLineIndices.insert(nxt.lineIndex)
                keptCount += 1
                i += 2
                continue
            }
            replacements[cur.lineIndex] = "\(hashes) \(cleanedTitle.isEmpty ? cur.text : cleanedTitle)"
            keptCount += 1
            i += 1
        }

        // Guard against catastrophic over-dropping on substantial TOCs
        if headings.count >= 5 && keptCount < max(1, Int(Double(headings.count) * 0.2)) {
            return markdown
        }

        for (idx, repl) in replacements where lines.indices.contains(idx) {
            lines[idx] = repl
        }
        if !dropLineIndices.isEmpty {
            lines = lines.enumerated().compactMap { dropLineIndices.contains($0.offset) ? nil : $0.element }
        }
        return lines.joined(separator: "\n")
    }

    /// Calls Picktype's `/api/review_toc` endpoint backed by a general local MLX LLM (or BYOK).
    public static func callLocalMLXReviewTOC(
        baseURL: URL,
        modelID: String,
        headings: [HeadingEntry]
    ) async throws -> [TOCDecision] {
        var request = URLRequest(url: baseURL.appendingPathComponent("api/review_toc"))
        BackendAuth.authorize(&request)
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let entriesPayload: [[String: Any]] = headings.prefix(180).map {
            ["id": $0.id, "level": $0.level, "text": $0.text]
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "entries": entriesPayload,
            "model_id": modelID,
        ])
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
              let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let used = obj["used_llm"] as? Bool, used,
              let cleaned = obj["entries"] as? [[String: Any]] else {
            return []
        }
        var decisions: [TOCDecision] = []
        var keptIDs = Set<Int>()
        for row in cleaned {
            guard let id = row["id"] as? Int else { continue }
            let lvl = (row["level"] as? Int) ?? 1
            let title = (row["title"] as? String) ?? (row["text"] as? String) ?? ""
            keptIDs.insert(id)
            decisions.append(TOCDecision(id: id, action: "keep", level: lvl, title: title))
        }
        for h in headings.prefix(180) where !keptIDs.contains(h.id) {
            decisions.append(TOCDecision(id: h.id, action: "drop", level: h.level, title: h.text))
        }
        return decisions
    }

    /// Calls a BYOK OpenAI-compatible `/chat/completions` endpoint for 1-pass JSON TOC review.
    public static func callBYOKReviewTOC(
        baseURL: String,
        model: String,
        apiKey: String,
        headings: [HeadingEntry]
    ) async throws -> [TOCDecision] {
        let sysPrompt = """
        You are a book table-of-contents editor. Clean OCR heading candidates without inventing chapters.
        Return ONLY a JSON array of objects: {"id": <int>, "action": "keep"|"merge_with_next"|"drop", "level": 1|2, "title": "<cleaned title>"}.
        """
        let compact = headings.prefix(180).map { h in
            ["id": h.id, "level": h.level, "text": h.text] as [String: Any]
        }
        let jsonData = try JSONSerialization.data(withJSONObject: compact)
        let userContent = "Candidate headings:\n" + (String(data: jsonData, encoding: .utf8) ?? "[]")
        let raw = try await callBYOKChatCompletion(
            baseURL: baseURL,
            model: model,
            apiKey: apiKey,
            systemPrompt: sysPrompt,
            userContent: userContent
        )
        guard let start = raw.firstIndex(of: "["), let end = raw.lastIndex(of: "]"), end > start else {
            return []
        }
        let slice = String(raw[start...end])
        guard let d = slice.data(using: .utf8),
              let arr = try JSONSerialization.jsonObject(with: d) as? [[String: Any]] else {
            return []
        }
        return arr.compactMap { row in
            guard let id = row["id"] as? Int else { return nil }
            let action = (row["action"] as? String) ?? "keep"
            let lvl = (row["level"] as? Int) ?? 1
            let title = (row["title"] as? String) ?? ""
            return TOCDecision(id: id, action: action, level: lvl, title: title)
        }
    }

    public static func polishSystemPrompt(_ lang: AppLanguage) -> String {
        L10n.t(
            "你是专业的文档排版精修助手。请仅修复原文因 PDF 抽取或 OCR 产生的错误断行、多余空格、错乱标题层级和损坏的 Markdown 表格结构；保持原意与所有专有名词不变，绝不删减内容，绝不改动代码块（```），直接返回精修后的 Markdown 正文，不要添加任何解释。",
            "You are a precise document formatting assistant. Fix broken PDF/OCR line wraps, stray spaces, heading hierarchy, and malformed Markdown tables. Preserve all meaning, terminology, and fenced code blocks (```) verbatim. Return only the cleaned Markdown without commentary.",
            lang
        )
    }

    public static let scannedPDFThresholdCharsPerPage: Double = 45.0

    /// Splits Markdown into structured blocks keeping fenced code blocks and horizontal rules intact.
    public static func splitTranslatableBlocks(_ markdown: String, translateFigureCaptions: Bool = false) -> [MarkdownBlock] {
        let figureRegex = try? NSRegularExpression(pattern: #"^!\[([^\]]*)\]\(([^)]+)\)$"#)
        let normalized = markdown.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = normalized.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var blocks: [MarkdownBlock] = []
        var proseBuffer: [String] = []
        var codeBuffer: [String] = []
        var inCodeFence = false
        var fenceToken = ""

        func flushProse() {
            guard !proseBuffer.isEmpty else { return }
            let joined = proseBuffer.joined(separator: "\n")
            blocks.append(MarkdownBlock(kind: .prose, text: joined))
            proseBuffer.removeAll()
        }

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if inCodeFence {
                codeBuffer.append(line)
                if trimmed.hasPrefix(fenceToken) {
                    blocks.append(MarkdownBlock(kind: .fencedCode, text: codeBuffer.joined(separator: "\n")))
                    codeBuffer.removeAll()
                    inCodeFence = false
                    fenceToken = ""
                }
                continue
            }

            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                flushProse()
                inCodeFence = true
                fenceToken = String(trimmed.prefix(3))
                codeBuffer.append(line)
                continue
            }

            if trimmed.isEmpty {
                flushProse()
                blocks.append(MarkdownBlock(kind: .blank, text: ""))
                continue
            }

            if trimmed == "---" || trimmed == "***" || trimmed == "___" {
                flushProse()
                blocks.append(MarkdownBlock(kind: .horizontalRule, text: line))
                continue
            }

            if let regex = figureRegex,
               let match = regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)),
               match.numberOfRanges >= 3,
               let altRange = Range(match.range(at: 1), in: trimmed),
               let targetRange = Range(match.range(at: 2), in: trimmed) {
                flushProse()
                let alt = String(trimmed[altRange])
                let target = String(trimmed[targetRange])
                if translateFigureCaptions && !alt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    blocks.append(MarkdownBlock(kind: .figure, text: alt, imageTarget: target))
                } else {
                    blocks.append(MarkdownBlock(kind: .mediaOrTable, text: line))
                }
                continue
            }

            if isMarkdownTableLine(trimmed) {
                flushProse()
                blocks.append(MarkdownBlock(kind: .mediaOrTable, text: line))
                continue
            }

            if let match = trimmed.range(of: #"^(#{1,6})\s+(.+)$"#, options: .regularExpression) {
                flushProse()
                let whole = String(trimmed[match])
                let level = whole.prefix(while: { $0 == "#" }).count
                let prefix = String(repeating: "#", count: level) + " "
                let content = whole.dropFirst(level).trimmingCharacters(in: .whitespaces)
                blocks.append(MarkdownBlock(kind: .heading, text: content, headingPrefix: prefix))
                continue
            }

            proseBuffer.append(line)
        }

        if inCodeFence && !codeBuffer.isEmpty {
            blocks.append(MarkdownBlock(kind: .fencedCode, text: codeBuffer.joined(separator: "\n")))
        }
        flushProse()
        return blocks
    }

    private static func isMarkdownTableLine(_ trimmed: String) -> Bool {
        guard trimmed.contains("|") else { return false }
        if trimmed.hasPrefix("|") && trimmed.hasSuffix("|") && trimmed.count >= 3 {
            return true
        }
        if trimmed.range(of: #"^\|?\s*:?-{2,}:?\s*(\|\s*:?-{2,}:?\s*)+\|?$"#, options: .regularExpression) != nil {
            return true
        }
        return false
    }

    /// Groups Markdown blocks into chunks up to `maxChars` without splitting fenced code blocks.
    public static func chunkMarkdownForPolish(_ markdown: String, maxChars: Int = 3600) -> [String] {
        let limit = max(200, maxChars)
        let blocks = splitTranslatableBlocks(markdown)
        guard !blocks.isEmpty else { return [] }

        var chunks: [String] = []
        var current: [String] = []
        var currentLen = 0

        func flush() {
            let joined = current.joined(separator: "\n").trimmingCharacters(in: .newlines)
            if !joined.isEmpty {
                chunks.append(joined)
            }
            current.removeAll()
            currentLen = 0
        }

        for block in blocks {
            let raw = block.renderedOriginal
            let addLen = raw.count + (current.isEmpty ? 0 : 1)
            if !current.isEmpty && currentLen + addLen > limit {
                flush()
            }
            current.append(raw)
            currentLen += raw.count + 1
        }
        flush()
        return chunks
    }

    /// Assembles translated or bilingual Markdown while keeping code blocks and rules untouched.
    public static func assembleTranslated(
        blocks: [MarkdownBlock],
        translations: [Int: String],
        mode: DocumentTranslateMode
    ) -> String {
        guard mode != .off else {
            return blocks.map(\.renderedOriginal).joined(separator: "\n")
        }

        var output: [String] = []
        for (idx, block) in blocks.enumerated() {
            guard block.isTranslatable else {
                output.append(block.renderedOriginal)
                continue
            }
            let rawTr = (translations[idx] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if rawTr.isEmpty || rawTr == block.text.trimmingCharacters(in: .whitespacesAndNewlines) {
                output.append(block.renderedOriginal)
                continue
            }

            switch mode {
            case .off:
                output.append(block.renderedOriginal)
            case .translatedOnly:
                if block.kind == .heading {
                    let cleanTr = rawTr.replacingOccurrences(of: "\n", with: " ")
                    output.append(block.headingPrefix + cleanTr)
                } else if block.kind == .figure {
                    let escapedTr = rawTr
                        .replacingOccurrences(of: "\n", with: " ")
                        .replacingOccurrences(of: "[", with: "\\[")
                        .replacingOccurrences(of: "]", with: "\\]")
                    output.append("![\(escapedTr)](\(block.imageTarget))")
                } else {
                    output.append(rawTr)
                }
            case .bilingual:
                if block.kind == .heading {
                    let cleanTr = rawTr.replacingOccurrences(of: "\n", with: " ")
                    output.append("\(block.headingPrefix)\(block.text) / \(cleanTr)")
                } else if block.kind == .figure {
                    let escapedTr = rawTr
                        .replacingOccurrences(of: "\n", with: " ")
                        .replacingOccurrences(of: "[", with: "\\[")
                        .replacingOccurrences(of: "]", with: "\\]")
                    output.append("![\(block.text) / \(escapedTr)](\(block.imageTarget))")
                } else {
                    output.append(block.renderedOriginal)
                    output.append("")
                    let quoted = rawTr
                        .replacingOccurrences(of: "\r\n", with: "\n")
                        .split(separator: "\n", omittingEmptySubsequences: false)
                        .map { line -> String in
                            let s = String(line)
                            return s.trimmingCharacters(in: .whitespaces).isEmpty ? ">" : "> \(s)"
                        }
                        .joined(separator: "\n")
                    output.append(quoted)
                }
            }
        }
        return output.joined(separator: "\n")
    }

    /// Pure PDF text extraction via coordinate-aware PDFKit (works on both Full and Lite).
    /// Strips fuzzy-clustered headers/footers & page numbers, infers headings from font sizes, and merges cross-page sentences.
    public static func extractPDFTextWithPDFKit(
        at url: URL,
        skipHeadersFooters: Bool = true
    ) -> (markdown: String, pageCount: Int, avgCharsPerPage: Double) {
        let res = PDFDocumentInspector.extractPDFWithCoordinatesSwift(
            at: url,
            skipHeadersFooters: skipHeadersFooters
        )
        return (res.markdown, res.pageCount, res.avgCharsPerPage)
    }

    private static func extractLinesWithFontSizes(from page: PDFPage) -> [(text: String, maxFontSize: CGFloat)] {
        if let attr = page.attributedString, attr.length > 0 {
            let full = attr.string as NSString
            var results: [(String, CGFloat)] = []
            full.enumerateSubstrings(in: NSRange(location: 0, length: full.length), options: [.byLines]) { sub, range, _, _ in
                guard let sub else { return }
                let trimmed = sub.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return }
                var maxSize: CGFloat = 0
                attr.enumerateAttribute(.font, in: range, options: []) { val, _, _ in
                    if let font = val as? NSFont {
                        if font.pointSize > maxSize { maxSize = font.pointSize }
                    }
                }
                results.append((trimmed, maxSize))
            }
            if !results.isEmpty { return results }
        }
        guard let raw = page.string else { return [] }
        return raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .map { ($0, 0) }
    }

    private static func normalizeHeaderFooterTemplate(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: #"\d+"#, with: "#", options: .regularExpression)
    }

    private static func isPurePageNumberLine(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count <= 24 else { return false }
        let patterns = [
            #"^\d{1,5}$"#,
            #"^[-–—]\s*\d{1,5}\s*[-–—]$"#,
            #"^\d{1,5}\s*/\s*\d{1,5}$"#,
            #"^\u{7B2C}\s*\d{1,5}\s*\u{9875}(?:\s*/\s*\u{5171}\s*\d{1,5}\s*\u{9875})?$"#,
            #"^page\s+\d{1,5}(?:\s+of\s+\d{1,5})?$"#,
        ]
        for pat in patterns {
            if t.range(of: pat, options: [.regularExpression, .caseInsensitive]) != nil {
                return true
            }
        }
        return false
    }

    private static func isListMarkerLine(_ text: String) -> Bool {
        text.hasPrefix("- ") || text.hasPrefix("* ") || text.hasPrefix("• ")
            || text.range(of: #"^\d+[.)\u{3001}]\s*"#, options: .regularExpression) != nil
    }

    private static func endsWithSentenceTerminator(_ text: String) -> Bool {
        guard let last = text.trimmingCharacters(in: .whitespaces).last else { return true }
        return "\u{3002}\u{FF01}\u{FF1F}.!?:;\u{FF1A}\u{FF1B}\u{201D}\u{300D}\u{300F}".contains(last)
    }

    private static func joinWrappedPDFLines(_ lhs: String, _ rhs: String) -> String {
        // De-hyphenate ASCII word wraps such as "comput-" + "er" -> "computer".
        if lhs.count >= 2, lhs.hasSuffix("-"),
           let beforeDash = lhs.dropLast().unicodeScalars.last,
           let nextFirst = rhs.unicodeScalars.first,
           CharacterSet.letters.contains(beforeDash), beforeDash.isASCII,
           CharacterSet.lowercaseLetters.contains(nextFirst), nextFirst.isASCII {
            return String(lhs.dropLast()) + rhs
        }
        let joiner = shouldInsertSpaceBetweenLines(lhs, rhs) ? " " : ""
        return lhs + joiner + rhs
    }

    private static func isLongEnoughToBeWrappedLine(_ text: String) -> Bool {
        let hasCJK = text.unicodeScalars.contains {
            (0x4E00...0x9FFF).contains($0.value) || (0x3400...0x4DBF).contains($0.value)
        }
        return hasCJK ? text.count >= 18 : text.count >= 35
    }

    private static func looksLikeStandaloneChapterLine(_ text: String) -> Bool {
        let analysis = PlainTextBookStructurer.analyzeChapters(rawText: text)
        return !analysis.chapters.isEmpty
    }

    private static func shouldInsertSpaceBetweenLines(_ lhs: String, _ rhs: String) -> Bool {
        guard let a = lhs.unicodeScalars.last, let b = rhs.unicodeScalars.first else { return false }
        let cjkA = (0x4E00...0x9FFF).contains(a.value) || (0x3400...0x4DBF).contains(a.value) || (0x3000...0x303F).contains(a.value)
        let cjkB = (0x4E00...0x9FFF).contains(b.value) || (0x3400...0x4DBF).contains(b.value) || (0x3000...0x303F).contains(b.value)
        return !(cjkA || cjkB)
    }

    public static func shouldUseVisualOCRForPDF(
        avgCharsPerPage: Double,
        framework: DocumentParseFramework,
        isLite: Bool
    ) -> Bool {
        if isLite { return false }
        switch framework {
        case .nativeFast, .markitdown, .docling:
            return false
        case .picktypeVLM:
            return true
        case .auto:
            return avgCharsPerPage < scannedPDFThresholdCharsPerPage
        }
    }

    /// Calls an OpenAI-compatible `/chat/completions` endpoint for BYOK AI layout polishing.
    public static func callBYOKChatCompletion(
        baseURL: String,
        model: String,
        apiKey: String,
        systemPrompt: String,
        userContent: String
    ) async throws -> String {
        let trimmedBase = baseURL
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let endpointString = trimmedBase.hasSuffix("/chat/completions")
            ? trimmedBase
            : "\(trimmedBase)/chat/completions"
        guard let url = URL(string: endpointString), !trimmedBase.isEmpty else {
            throw DocumentConverterError.aiStepFailed(L10n.now(
                "无效的 API 接口地址：\(baseURL)",
                "Invalid API base URL: \(baseURL)"
            ))
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !apiKey.isEmpty {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }

        let maxTokens = min(8192, max(2048, userContent.count * 2))
        let payload: [String: Any] = [
            "model": model.trimmingCharacters(in: .whitespacesAndNewlines),
            "temperature": 0.1,
            "max_tokens": maxTokens,
            "messages": [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": userContent],
            ],
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? -1
            let detail = String(data: data.prefix(240), encoding: .utf8) ?? ""
            throw DocumentConverterError.aiStepFailed("API \(code): \(detail)")
        }

        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = obj["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let content = message["content"] as? String else {
            throw DocumentConverterError.aiStepFailed("API response missing choices[0].message.content")
        }
        return content.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
