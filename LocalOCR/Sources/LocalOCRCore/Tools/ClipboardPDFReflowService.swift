import AppKit
import CoreML
import Foundation
import Observation

public struct LineBreakFeatures: Sendable {
    public let prevLen: Double
    public let curLen: Double
    public let prevLenRatio: Double
    public let curLenRatio: Double
    public let prevEndsSentence: Double
    public let prevEndsCloseQuote: Double
    public let prevEndsHyphen: Double
    public let prevEndsColon: Double
    public let prevEndsComma: Double
    public let curStartsLower: Double
    public let curStartsUpper: Double
    public let curStartsOpenQuote: Double
    public let curStartsList: Double
    public let isCJKPair: Double
}

/// Lightweight 24 KB CoreML boosted-tree classifier for ambiguous PDF line-break boundaries.
public final class LineBreakCoreMLClassifier: @unchecked Sendable {
    public static let shared = LineBreakCoreMLClassifier()

    private let model: MLModel?
    public var isLoaded: Bool { model != nil }

    public init(modelURL: URL? = nil) {
        let resolved = modelURL ?? Self.findBundledModelURL()
        if let url = resolved {
            let cfg = MLModelConfiguration()
            cfg.computeUnits = .cpuOnly // Ultra-tiny 24 KB tree runs in microseconds on CPU (zero GPU wake)
            self.model = try? MLModel(contentsOf: url, configuration: cfg)
        } else {
            self.model = nil
        }
    }

    public static func findBundledModelURL() -> URL? {
        if let url = Bundle.main.url(
            forResource: "LineBreakReflowClassifier",
            withExtension: "mlmodelc",
            subdirectory: "ml"
        ) {
            return url
        }
        // Fallback for `swift test` / development builds
        let candidates = [
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                .appendingPathComponent("LocalOCR/Resources/ml/LineBreakReflowClassifier.mlmodelc"),
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                .appendingPathComponent("Resources/ml/LineBreakReflowClassifier.mlmodelc"),
            URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent() // Tools
                .deletingLastPathComponent() // LocalOCRCore
                .deletingLastPathComponent() // Sources
                .deletingLastPathComponent() // LocalOCR
                .appendingPathComponent("Resources/ml/LineBreakReflowClassifier.mlmodelc"),
        ]
        return candidates.first { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// Returns `(decision, confidence)` where decision is `"MERGE"` or `"BREAK"`, or `nil` when unavailable.
    public func predict(_ features: LineBreakFeatures) -> (decision: String, confidence: Double)? {
        guard let model else { return nil }
        let dict: [String: Any] = [
            "prevLen": features.prevLen,
            "curLen": features.curLen,
            "prevLenRatio": features.prevLenRatio,
            "curLenRatio": features.curLenRatio,
            "prevEndsSentence": features.prevEndsSentence,
            "prevEndsCloseQuote": features.prevEndsCloseQuote,
            "prevEndsHyphen": features.prevEndsHyphen,
            "prevEndsColon": features.prevEndsColon,
            "prevEndsComma": features.prevEndsComma,
            "curStartsLower": features.curStartsLower,
            "curStartsUpper": features.curStartsUpper,
            "curStartsOpenQuote": features.curStartsOpenQuote,
            "curStartsList": features.curStartsList,
            "isCJKPair": features.isCJKPair,
        ]
        guard let provider = try? MLDictionaryFeatureProvider(dictionary: dict),
              let out = try? model.prediction(from: provider),
              let label = out.featureValue(for: "label")?.stringValue else {
            return nil
        }
        let probs = out.featureValue(for: "labelProbability")?.dictionaryValue as? [String: Double]
        let conf = probs?[label] ?? 0.5
        return (label, conf)
    }
}

public struct DocumentMarkdownReflowResult: Equatable, Sendable {
    public let markdown: String
    public let mergedBreaks: Int
    public let rejoinedHyphens: Int
    public let coremlBoundariesEvaluated: Int
    public let usedCoreML: Bool

    public init(
        markdown: String,
        mergedBreaks: Int,
        rejoinedHyphens: Int,
        coremlBoundariesEvaluated: Int,
        usedCoreML: Bool
    ) {
        self.markdown = markdown
        self.mergedBreaks = mergedBreaks
        self.rejoinedHyphens = rejoinedHyphens
        self.coremlBoundariesEvaluated = coremlBoundariesEvaluated
        self.usedCoreML = usedCoreML
    }
}

public struct ClipboardReflowResult: Equatable, Sendable {
    public let text: String
    public let mergedBreaks: Int
    public let rejoinedHyphens: Int
    public let usedCoreML: Bool

    public init(text: String, mergedBreaks: Int, rejoinedHyphens: Int, usedCoreML: Bool) {
        self.text = text
        self.mergedBreaks = mergedBreaks
        self.rejoinedHyphens = rejoinedHyphens
        self.usedCoreML = usedCoreML
    }
}

public enum ClipboardReflowOutcome: Equatable, Sendable {
    case empty
    case unchanged
    case reflowed(mergedBreaks: Int, rejoinedHyphens: Int, usedCoreML: Bool)
}

@MainActor
@Observable
public final class ClipboardPDFReflowService {
    public private(set) var lastMergedCount: Int = 0
    public private(set) var lastHyphensRejoined: Int = 0
    public private(set) var lastUpdatedAt: Date?
    public let autoReflowMonitor: PDFCopyAutoReflowMonitor

    @ObservationIgnored private let classifier: LineBreakCoreMLClassifier

    public init(classifier: LineBreakCoreMLClassifier = .shared) {
        self.classifier = classifier
        self.autoReflowMonitor = PDFCopyAutoReflowMonitor(classifier: classifier)
    }

    public func reflowPasteboard(playSound: Bool, lang: AppLanguage) -> ClipboardReflowOutcome {
        let pb = NSPasteboard.general
        guard let raw = pb.string(forType: .string), !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .empty
        }
        let result = Self.reflowPDFText(raw, classifier: classifier)
        guard result.mergedBreaks > 0 || result.rejoinedHyphens > 0 else {
            return .unchanged
        }
        pb.clearContents()
        pb.setString(result.text, forType: .string)
        lastMergedCount = result.mergedBreaks
        lastHyphensRejoined = result.rejoinedHyphens
        lastUpdatedAt = Date()
        SoundFeedbackService.shared.play(.copyClick, enabled: playSound)
        return .reflowed(
            mergedBreaks: result.mergedBreaks,
            rejoinedHyphens: result.rejoinedHyphens,
            usedCoreML: result.usedCoreML
        )
    }

    // MARK: - Pure Dictionary-Aware Reflow Engine (Full & Lite Shared)

    private nonisolated static let compoundPrefixes: Set<String> = [
        "twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety",
        "self", "co", "well", "high", "low", "long", "short", "full", "half",
        "multi", "anti", "non", "ex", "re", "pre", "post", "all", "cross", "mid",
        "old", "new", "first", "second", "third", "real", "one", "two", "three",
        "four", "five", "six", "seven", "eight", "nine", "ten", "free", "open",
        "hard", "soft", "wide", "narrow", "large", "small", "top", "end", "up",
        "down", "out", "in", "off", "on", "over", "under", "sub", "super",
        "also", "ever", "best", "worst", "fast", "slow", "single", "double",
        "triple", "part", "brand", "heavy", "light", "right", "left", "near",
        "far", "ill", "cost", "mind", "time", "life", "year", "day", "world", "mass",
    ]

    private nonisolated static let keepHyphenPrefixes: Set<String> = [
        "twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety",
        "self", "well", "high", "low", "long", "short", "full", "half", "real", "all",
        "first", "second", "third", "old", "new", "cross", "wide", "narrow", "large",
        "small", "free", "open", "hard", "soft", "also", "cost", "mind", "time", "life",
        "year", "day", "world", "mass", "fast", "slow", "single", "double", "triple",
        "part", "brand", "heavy", "light", "right", "left", "ill", "co", "ex", "non",
    ]

    private nonisolated static let englishDictionary: Set<String> = {
        for path in ["/usr/share/dict/words", "/usr/share/dict/american-english"] {
            if let text = try? String(contentsOfFile: path, encoding: .utf8) {
                var set = Set<String>()
                set.reserveCapacity(120_000)
                text.enumerateLines { line, _ in
                    let w = line.trimmingCharacters(in: .whitespaces).lowercased()
                    if !w.isEmpty && w.allSatisfy({ $0.isASCII && $0.isLetter }) {
                        set.insert(w)
                    }
                }
                return set
            }
        }
        return []
    }()

    private nonisolated static func inDict(_ word: String) -> Bool {
        let dict = englishDictionary
        guard !dict.isEmpty else { return false }
        let low = word.lowercased()
        if dict.contains(low) { return true }
        for suffix in ["s", "es", "ed", "ing", "ly", "er", "ers", "d"] {
            if low.count > suffix.count + 2 && low.hasSuffix(suffix) {
                let stem = String(low.dropLast(suffix.count))
                if dict.contains(stem) || ((suffix == "ed" || suffix == "ing") && dict.contains(stem + "e")) {
                    return true
                }
            }
        }
        return false
    }

    private nonisolated static func isCJKChar(_ ch: Character) -> Bool {
        for scalar in ch.unicodeScalars {
            let v = scalar.value
            if (0x2E80...0x2FFF).contains(v) || (0x3000...0x30FF).contains(v) ||
               (0x31F0...0x31FF).contains(v) || (0x3400...0x4DBF).contains(v) ||
               (0x4E00...0x9FFF).contains(v) || (0xF900...0xFAFF).contains(v) ||
               (0xFF00...0xFFEF).contains(v) {
                return true
            }
        }
        return false
    }

    private nonisolated static func isListStart(_ line: String) -> Bool {
        line.range(
            of: #"^(?:\d+[.)]|[-•·*▪▸‣]|（[一二三四五六七八九十百\d]+）|\([a-zA-Z\d]+\)|[一二三四五六七八九十]+[、.])\s+"#,
            options: .regularExpression
        ) != nil
    }

    private nonisolated static func isBlockBoundary(_ line: String) -> Bool {
        let s = line.trimmingCharacters(in: .whitespaces)
        if s.isEmpty { return true }
        if s.hasPrefix("#") || s.hasPrefix(">") || s.hasPrefix("|") ||
            s.hasPrefix("---") || s.hasPrefix("***") || s.hasPrefix("___") || s.hasPrefix("<!--") {
            return true
        }
        return isListStart(s)
    }

    private nonisolated static func endsSentence(_ line: String) -> Bool {
        line.range(of: #"(?:[.!?](?:["”’\')\]])?|[。！？](?:[”’」』）])?)\s*$"#, options: .regularExpression) != nil
    }

    private nonisolated static func endsHyphenWord(_ line: String) -> Bool {
        if line.hasSuffix("--") || line.hasSuffix("—") { return false }
        return line.range(of: #"[A-Za-z]+-$"#, options: .regularExpression) != nil
    }

    private nonisolated static func joinPair(_ prev: String, _ cur: String) -> (joined: String, hyphenRejoined: Bool) {
        if endsHyphenWord(prev),
           let prevMatch = prev.range(of: #"([A-Za-z]+)-$"#, options: .regularExpression),
           let curMatch = cur.range(of: #"^[a-z]+"#, options: .regularExpression) {
            let leftWord = String(prev[prevMatch].dropLast())
            let rightWord = String(cur[curMatch])
            let leftLow = leftWord.lowercased()
            let fused = leftWord + rightWord
            if compoundPrefixes.contains(leftLow) {
                if !englishDictionary.isEmpty && inDict(fused) && !keepHyphenPrefixes.contains(leftLow) {
                    return (String(prev.dropLast()) + cur, true)
                }
                return (prev + cur, true)
            }
            if !englishDictionary.isEmpty && (inDict(fused) || !inDict(leftWord)) {
                return (String(prev.dropLast()) + cur, true)
            }
            return (String(prev.dropLast()) + cur, true)
        }
        if let pLast = prev.last, let cFirst = cur.first, isCJKChar(pLast) || isCJKChar(cFirst) {
            return (prev + cur, false)
        }
        return (prev + " " + cur, false)
    }

    private nonisolated static func extractFeatures(prev: String, cur: String, medianLen: Double) -> LineBreakFeatures {
        let pLen = Double(prev.count)
        let cLen = Double(cur.count)
        let closeQuotes = CharacterSet(charactersIn: "\"”’」』")
        let openQuotes = CharacterSet(charactersIn: "\"“‘「『")
        let pLastScalar = prev.unicodeScalars.last
        let cFirstScalar = cur.unicodeScalars.first
        let endsCloseQ = pLastScalar.map { closeQuotes.contains($0) } ?? false
        let startsOpenQ = cFirstScalar.map { openQuotes.contains($0) } ?? false
        let endsColon = prev.hasSuffix(":") || prev.hasSuffix("：")
        let endsComma = prev.hasSuffix(",") || prev.hasSuffix("，") || prev.hasSuffix(";") || prev.hasSuffix("；") || prev.hasSuffix("、")
        let cFirst = cur.first
        let pLast = prev.last
        let isCJK = (pLast.map(isCJKChar) ?? false) || (cFirst.map(isCJKChar) ?? false)
        return LineBreakFeatures(
            prevLen: pLen,
            curLen: cLen,
            prevLenRatio: pLen / max(1.0, medianLen),
            curLenRatio: cLen / max(1.0, medianLen),
            prevEndsSentence: endsSentence(prev) ? 1.0 : 0.0,
            prevEndsCloseQuote: endsCloseQ ? 1.0 : 0.0,
            prevEndsHyphen: endsHyphenWord(prev) ? 1.0 : 0.0,
            prevEndsColon: endsColon ? 1.0 : 0.0,
            prevEndsComma: endsComma ? 1.0 : 0.0,
            curStartsLower: (cFirst?.isASCII == true && cFirst?.isLowercase == true) ? 1.0 : 0.0,
            curStartsUpper: (cFirst?.isASCII == true && cFirst?.isUppercase == true) ? 1.0 : 0.0,
            curStartsOpenQuote: startsOpenQ ? 1.0 : 0.0,
            curStartsList: isListStart(cur) ? 1.0 : 0.0,
            isCJKPair: isCJK ? 1.0 : 0.0
        )
    }

    public nonisolated static func reflowPDFText(
        _ rawText: String,
        classifier: LineBreakCoreMLClassifier? = .shared
    ) -> ClipboardReflowResult {
        let normalized = rawText
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        let proseLengths = lines
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.count >= 12 && !isBlockBoundary($0) }
            .map(\.count)
            .sorted()
        let medianLen: Double = proseLengths.isEmpty ? 64.0 : Double(proseLengths[proseLengths.count / 2])

        var outBlocks: [String] = []
        var paraBuf: String?
        var prevRawTrimmed = ""
        var inCodeFence = false
        var mergedBreaks = 0
        var rejoinedHyphens = 0
        var usedCoreML = false

        func flushPara() {
            if let p = paraBuf {
                outBlocks.append(p.trimmingCharacters(in: .whitespaces))
                paraBuf = nil
            }
            prevRawTrimmed = ""
        }

        for raw in lines {
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                flushPara()
                inCodeFence.toggle()
                outBlocks.append(raw)
                continue
            }
            if inCodeFence {
                outBlocks.append(raw)
                continue
            }
            if trimmed.isEmpty {
                flushPara()
                outBlocks.append("")
                continue
            }
            if isBlockBoundary(trimmed) {
                flushPara()
                outBlocks.append(raw)
                continue
            }

            if let currentBuf = paraBuf {
                let isAmbiguous = endsSentence(prevRawTrimmed) || prevRawTrimmed.hasSuffix(":") || prevRawTrimmed.hasSuffix("：")
                var shouldBreak = false

                if isAmbiguous, let clf = classifier, clf.isLoaded {
                    let feats = extractFeatures(prev: prevRawTrimmed, cur: trimmed, medianLen: medianLen)
                    if let pred = clf.predict(feats), pred.confidence >= 0.55 {
                        usedCoreML = true
                        shouldBreak = (pred.decision == "BREAK")
                    } else {
                        let cLower = trimmed.first.map { $0.isASCII && $0.isLowercase } ?? false
                        shouldBreak = endsSentence(prevRawTrimmed) && Double(prevRawTrimmed.count) < medianLen * 0.80 && !cLower
                    }
                } else if isAmbiguous {
                    let cLower = trimmed.first.map { $0.isASCII && $0.isLowercase } ?? false
                    shouldBreak = endsSentence(prevRawTrimmed) && Double(prevRawTrimmed.count) < medianLen * 0.80 && !cLower
                }

                if shouldBreak {
                    flushPara()
                    outBlocks.append("")
                    paraBuf = trimmed
                    prevRawTrimmed = trimmed
                } else {
                    let joined = joinPair(currentBuf, trimmed)
                    paraBuf = joined.joined
                    prevRawTrimmed = trimmed
                    mergedBreaks += 1
                    if joined.hyphenRejoined { rejoinedHyphens += 1 }
                }
            } else {
                paraBuf = trimmed
                prevRawTrimmed = trimmed
            }
        }
        flushPara()

        var collapsed: [String] = []
        var prevBlank = false
        for blk in outBlocks {
            if blk.isEmpty {
                if !prevBlank && !collapsed.isEmpty {
                    collapsed.append("")
                }
                prevBlank = true
            } else {
                collapsed.append(blk)
                prevBlank = false
            }
        }
        while collapsed.last?.isEmpty == true { collapsed.removeLast() }

        return ClipboardReflowResult(
            text: collapsed.joined(separator: "\n"),
            mergedBreaks: mergedBreaks,
            rejoinedHyphens: rejoinedHyphens,
            usedCoreML: usedCoreML
        )
    }

    /// Block-aware Markdown reflow powered by `LineBreakCoreMLClassifier`.
    /// Preserves headings, images, tables, blockquotes, lists, HTML comments, and fenced code verbatim.
    public nonisolated static func reflowDocumentMarkdown(
        _ markdown: String,
        classifier: LineBreakCoreMLClassifier? = .shared
    ) -> DocumentMarkdownReflowResult {
        let normalized = markdown
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        let proseLengths = lines
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.count >= 12 && !isBlockBoundary($0) && !$0.hasPrefix("![") }
            .map(\.count)
            .sorted()
        let medianLen: Double = proseLengths.isEmpty ? 64.0 : Double(proseLengths[proseLengths.count / 2])

        var outBlocks: [String] = []
        var paraBuf: String?
        var prevRawTrimmed = ""
        var inCodeFence = false
        var mergedBreaks = 0
        var rejoinedHyphens = 0
        var evaluatedCount = 0
        var usedCoreML = false

        func isMarkdownProtectedLine(_ trimmed: String) -> Bool {
            if isBlockBoundary(trimmed) { return true }
            if trimmed.hasPrefix("![") || trimmed.hasPrefix("<") { return true }
            return false
        }

        func flushPara() {
            if let p = paraBuf {
                outBlocks.append(p.trimmingCharacters(in: .whitespaces))
                paraBuf = nil
            }
            prevRawTrimmed = ""
        }

        for raw in lines {
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                flushPara()
                inCodeFence.toggle()
                outBlocks.append(raw)
                continue
            }
            if inCodeFence {
                outBlocks.append(raw)
                continue
            }
            if trimmed.isEmpty {
                flushPara()
                outBlocks.append("")
                continue
            }
            if isMarkdownProtectedLine(trimmed) {
                flushPara()
                outBlocks.append(raw)
                continue
            }

            if let currentBuf = paraBuf {
                let isAmbiguous = endsSentence(prevRawTrimmed)
                    || prevRawTrimmed.hasSuffix(":")
                    || prevRawTrimmed.hasSuffix("：")
                    || Double(prevRawTrimmed.count) < medianLen * 0.85
                var shouldBreak = false

                if isAmbiguous, let clf = classifier, clf.isLoaded {
                    let feats = extractFeatures(prev: prevRawTrimmed, cur: trimmed, medianLen: medianLen)
                    evaluatedCount += 1
                    if let pred = clf.predict(feats), pred.confidence >= 0.55 {
                        usedCoreML = true
                        shouldBreak = (pred.decision == "BREAK")
                    } else {
                        let cLower = trimmed.first.map { $0.isASCII && $0.isLowercase } ?? false
                        shouldBreak = endsSentence(prevRawTrimmed) && Double(prevRawTrimmed.count) < medianLen * 0.80 && !cLower
                    }
                } else if isAmbiguous {
                    let cLower = trimmed.first.map { $0.isASCII && $0.isLowercase } ?? false
                    shouldBreak = endsSentence(prevRawTrimmed) && Double(prevRawTrimmed.count) < medianLen * 0.80 && !cLower
                }

                if shouldBreak {
                    flushPara()
                    outBlocks.append("")
                    paraBuf = trimmed
                    prevRawTrimmed = trimmed
                } else {
                    let joined = joinPair(currentBuf, trimmed)
                    paraBuf = joined.joined
                    prevRawTrimmed = trimmed
                    mergedBreaks += 1
                    if joined.hyphenRejoined { rejoinedHyphens += 1 }
                }
            } else {
                paraBuf = trimmed
                prevRawTrimmed = trimmed
            }
        }
        flushPara()

        var collapsed: [String] = []
        var prevBlank = false
        for blk in outBlocks {
            if blk.isEmpty {
                if !prevBlank && !collapsed.isEmpty {
                    collapsed.append("")
                }
                prevBlank = true
            } else {
                collapsed.append(blk)
                prevBlank = false
            }
        }
        while collapsed.last?.isEmpty == true { collapsed.removeLast() }

        return DocumentMarkdownReflowResult(
            markdown: collapsed.joined(separator: "\n"),
            mergedBreaks: mergedBreaks,
            rejoinedHyphens: rejoinedHyphens,
            coremlBoundariesEvaluated: evaluatedCount,
            usedCoreML: usedCoreML
        )
    }
}

// MARK: - Scoped Auto-Reflow Monitor for PDF Readers (Full & Lite Shared)

@MainActor
@Observable
public final class PDFCopyAutoReflowMonitor {
    public nonisolated static let allowedPDFReaderBundleIDs: Set<String> = [
        "com.apple.Preview",
        "com.readdle.PDFExpert-Mac",
        "com.adobe.Reader",
        "com.adobe.Acrobat.Pro",
        "net.sourceforge.skim-app.skim",
        "com.apple.iBooksX",
        "com.apple.Books",
    ]

    public nonisolated static let ignoredPasteboardTypeNames: Set<String> = [
        "org.nspasteboard.ConcealedType",
        "org.nspasteboard.TransientType",
        "org.nspasteboard.AutoGeneratedType",
        "public.file-url",
        "public.png",
        "public.tiff",
        "public.jpeg",
    ]

    public private(set) var isMonitoring = false
    public private(set) var lastRawClipboardText: String?
    public var canRestoreOriginal: Bool { lastRawClipboardText != nil }

    @ObservationIgnored private var monitorTask: Task<Void, Never>?
    @ObservationIgnored private var lastSeenChangeCount: Int = 0
    @ObservationIgnored private var lastWrittenChangeCount: Int = -1
    @ObservationIgnored private let classifier: LineBreakCoreMLClassifier

    public init(classifier: LineBreakCoreMLClassifier = .shared) {
        self.classifier = classifier
    }

    public nonisolated static func shouldAutoReflow(
        bundleID: String?,
        text: String?,
        pasteboardTypes: [String]
    ) -> Bool {
        guard let bundleID, allowedPDFReaderBundleIDs.contains(bundleID) else { return false }
        for t in pasteboardTypes {
            if ignoredPasteboardTypeNames.contains(t) { return false }
        }
        guard let text, !text.isEmpty, text.count <= 50_000 else { return false }
        guard text.contains("\n") || text.contains("\r") else { return false }
        if text.contains("```") { return false }
        return true
    }

    public func start(
        playSound: @escaping @MainActor () -> Bool,
        onReflowed: @escaping @MainActor (ClipboardReflowOutcome) -> Void
    ) {
        guard monitorTask == nil else { return }
        isMonitoring = true
        lastSeenChangeCount = NSPasteboard.general.changeCount
        lastWrittenChangeCount = -1

        monitorTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(450))
                guard !Task.isCancelled, let self else { break }
                self.pollOnce(playSound: playSound(), onReflowed: onReflowed)
            }
        }
    }

    public func stop() {
        monitorTask?.cancel()
        monitorTask = nil
        isMonitoring = false
    }

    private func pollOnce(
        playSound: Bool,
        onReflowed: @MainActor (ClipboardReflowOutcome) -> Void
    ) {
        let pb = NSPasteboard.general
        let currentCount = pb.changeCount
        guard currentCount != lastSeenChangeCount else { return }
        lastSeenChangeCount = currentCount
        if currentCount == lastWrittenChangeCount { return }

        let bundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        let typeNames = (pb.types ?? []).map(\.rawValue)
        let rawText = pb.string(forType: .string)

        guard Self.shouldAutoReflow(bundleID: bundleID, text: rawText, pasteboardTypes: typeNames),
              let raw = rawText else {
            return
        }

        let result = ClipboardPDFReflowService.reflowPDFText(raw, classifier: classifier)
        guard result.mergedBreaks > 0 || result.rejoinedHyphens > 0 else { return }
        guard result.text != raw else { return }

        lastRawClipboardText = raw
        pb.clearContents()
        pb.setString(result.text, forType: .string)
        lastWrittenChangeCount = pb.changeCount
        lastSeenChangeCount = lastWrittenChangeCount
        SoundFeedbackService.shared.play(.copyClick, enabled: playSound)
        onReflowed(.reflowed(
            mergedBreaks: result.mergedBreaks,
            rejoinedHyphens: result.rejoinedHyphens,
            usedCoreML: result.usedCoreML
        ))
    }

    @discardableResult
    public func restoreLastOriginal() -> Bool {
        guard let original = lastRawClipboardText else { return false }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(original, forType: .string)
        lastWrittenChangeCount = pb.changeCount
        lastSeenChangeCount = lastWrittenChangeCount
        lastRawClipboardText = nil
        return true
    }
}
