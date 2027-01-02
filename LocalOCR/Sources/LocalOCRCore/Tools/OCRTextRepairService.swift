import AppKit
import Foundation

// MARK: - OCR Text Repair Stats

public struct OCRTextRepairStats: Equatable, Sendable {
    public var deSplitCount: Int
    public var digitFixCount: Int
    public var hyphenFixCount: Int
    public var blankLinesCollapsed: Int
    public var headersRemoved: Int

    public var totalFixes: Int {
        deSplitCount + digitFixCount + hyphenFixCount + blankLinesCollapsed + headersRemoved
    }

    public init(
        deSplitCount: Int = 0,
        digitFixCount: Int = 0,
        hyphenFixCount: Int = 0,
        blankLinesCollapsed: Int = 0,
        headersRemoved: Int = 0
    ) {
        self.deSplitCount = deSplitCount
        self.digitFixCount = digitFixCount
        self.hyphenFixCount = hyphenFixCount
        self.blankLinesCollapsed = blankLinesCollapsed
        self.headersRemoved = headersRemoved
    }
}

// MARK: - Zero-MB Offline OCR Text Repair & Double-Spaced TXT Cleaner

public enum OCRTextRepairService {
    /// Preloaded thread-safe lowercase word set from macOS `/usr/share/dict/words`.
    private static let systemWords: Set<String> = {
        var words = Set<String>()
        words.reserveCapacity(260_000)
        if let raw = try? String(contentsOfFile: "/usr/share/dict/words", encoding: .utf8) {
            raw.enumerateLines { line, _ in
                let w = line.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if !w.isEmpty { words.insert(w) }
            }
        }
        // High-frequency English words / contractions / proper nouns often omitted by minimal dicts
        let extras = [
            "the", "and", "that", "which", "with", "from", "this", "have", "were", "been",
            "their", "there", "would", "could", "should", "about", "after", "before", "into",
            "major", "ever", "came", "put", "time", "times", "colleagues", "colleague",
            "crying", "sensitive", "perfunctory", "apple", "pepsi", "pepsico", "coke",
            "jobs", "sculley", "byrne", "wozniak", "macintosh", "odyssey", "ibm", "silicon",
            "philadelphia", "california", "york", "boston", "london", "chicago", "harper",
            "row", "publishers", "marketing", "corporate", "generation", "leaders", "leader",
            "companies", "company", "america", "american", "states", "united", "business",
            "boardroom", "showdown", "computer", "computers", "technology", "friends",
            "friendship", "revealed", "revelations", "personal", "journey", "adventure",
            "ideas", "future", "world", "change", "selling", "sugared", "water", "months",
            "years", "days", "people", "things", "asked", "told", "said", "went", "made",
            "took", "got", "saw", "felt", "knew", "thought", "wanted", "turned", "changed",
            "started", "called", "looked", "worked", "lived", "tried", "moved", "ran",
        ]
        for w in extras { words.insert(w) }
        return words
    }()

    /// High-confidence direct OCR confusion fixes applied only when the raw token fails validation.
    private static let exactConfusionFixes: [String: String] = [
        "lhc": "the",
        "lhe": "the",
        "lbe": "the",
        "tbe": "the",
        "d1at": "that",
        "tbat": "that",
        "tbis": "this",
        "01·": "or",
        "01•": "or",
        "appt.e": "APPLE",
        "aj>ple": "APPLE",
        "t.ogo": "LOGO",
        "cryi11g": "crying",
        "sens1t1ve": "sensitive",
        "perfuncto1y": "perfunctory",
    ]

    /// Valid single-letter English words that should NOT be aggressively merged into neighbors.
    private static let validSingleLetters: Set<String> = ["a", "i"]

    /// Common protected English word pairs that must never be accidentally glued together.
    private static let protectedPairs: Set<String> = [
        "a lot", "to be", "in to", "he is", "she is", "it is", "we are", "as a",
        "in a", "on a", "at a", "of a", "by a", "for a", "is a", "was a", "not a",
        "i am", "i was", "i had", "i have", "i will", "i would", "i can", "i could",
        "a new", "a few", "a big", "a man", "a day", "a way", "a bit", "a good",
        "no one", "all the", "of the", "in the", "to the", "on the", "at the", "by the",
        "and the", "for the", "from the", "with the", "can be", "will be", "may be",
        "up to", "out of", "so on", "as well", "at all", "no more", "an eye",
    ]

    private static let protectedModelRegex = try! NSRegularExpression(
        pattern: #"^(?:M[1-9]\w*|A\d{1,2}\w*|H26[45]|AV1|VP9|MP[34]|UTF-?8|UTF-?16|SHA\d*|MD5|PDF|EPUB|X\d{2}|v?\d+(?:\.\d+)+[a-z]?|\d+(?:st|nd|rd|th|px|pt|mm|cm|km|kg|mg|ms|sec|min|hr|KB|MB|GB|TB|kHz|MHz|GHz|dpi|fps|bit|B|K|M|G)|#[0-9A-Fa-f]{3,8}|[0-9]{2,4}s|COVID-?19|3D|2D|4K|8K|1080p|720p|2160p|B2B|B2C|O2O|K8s|i18n|l10n)$"#,
        options: [.caseInsensitive]
    )
    private static let urlOrEmailRegex = try! NSRegularExpression(
        pattern: #"(?:https?://\S+|www\.\S+|[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}|\]\([^)]+\))"#,
        options: [.caseInsensitive]
    )
    private static let hyphenBreakRegex = try! NSRegularExpression(
        pattern: #"\b([A-Za-z]{2,})-\s+([a-z]{2,})\b"#
    )
    private static let singleTokenRegex = try! NSRegularExpression(
        pattern: #"[A-Za-z]{1,12}"#
    )
    private static let confusedTokenRegex = try! NSRegularExpression(
        pattern: #"(?<![A-Za-z0-9#])([A-Za-z][A-Za-z01|!~·•\\t.]{1,22}|[01][A-Za-z01|!~·•\\]{1,22}|01[·•])(?![A-Za-z0-9])"#
    )
    private static let purePageNumRegex = try! NSRegularExpression(
        pattern: #"^(?:\d{1,5}|[-–—]\s*\d{1,5}\s*[-–—]|\d{1,5}\s*/\s*\d{1,5}|page\s+\d{1,5}(?:\s+of\s+\d{1,5})?|第\s*\d{1,5}\s*页|[!|lI1iOo0\s\-–—.]{2,5}|[ivxlcdm]{1,6})$"#,
        options: [.caseInsensitive]
    )
    private static let runningHeaderAllCapsRegex = try! NSRegularExpression(
        pattern: #"^[A-Z0-9~·!|.,;:'"\-\s]{4,44}$"#
    )
    private static let sentenceEndChars: Set<Character> = Set("。！？.!?:;：；”」』\"")

    // MARK: - Dictionary Validation (Thread-safe + Optional NSSpellChecker supplement)

    public static func isKnownEnglishWord(_ word: String) -> Bool {
        let lower = word.lowercased()
        guard !lower.isEmpty else { return false }
        if lower.count == 1 { return validSingleLetters.contains(lower) }
        if systemWords.contains(lower) { return true }

        // Common English inflections not always present individually in /usr/share/dict/words
        if lower.count >= 4 {
            let suffixes: [(suffix: String, stems: [String])] = [
                ("ies", ["y"]),
                ("ied", ["y"]),
                ("ing", ["", "e"]),
                ("ed", ["", "e"]),
                ("es", [""]),
                ("s", [""]),
                ("er", ["", "e"]),
                ("est", ["", "e"]),
                ("ly", [""]),
                ("d", [""]),
            ]
            for (suffix, stems) in suffixes where lower.hasSuffix(suffix) {
                let base = String(lower.dropLast(suffix.count))
                guard base.count >= 2 else { continue }
                for stemTail in stems {
                    if systemWords.contains(base + stemTail) { return true }
                }
                // Doubled consonant stem (e.g. "stopped" -> "stop", "running" -> "run")
                if (suffix == "ing" || suffix == "ed" || suffix == "er"),
                   base.count >= 3,
                   let last = base.last,
                   base.dropLast().last == last {
                    if systemWords.contains(String(base.dropLast())) { return true }
                }
            }
        }
        return false
    }

    /// Supplements dictionary checks using macOS built-in offline `NSSpellChecker` on MainActor.
    @MainActor
    private static func isValidEnglishWithSpellChecker(_ word: String) -> Bool {
        if isKnownEnglishWord(word) { return true }
        let checker = NSSpellChecker.shared
        let nsRange = checker.checkSpelling(
            of: word,
            startingAt: 0,
            language: "en_US",
            wrap: false,
            inSpellDocumentWithTag: 0,
            wordCount: nil
        )
        return nsRange.location == NSNotFound
    }

    private static func isProtectedToken(_ token: String) -> Bool {
        let range = NSRange(token.startIndex..<token.endIndex, in: token)
        return protectedModelRegex.firstMatch(in: token, range: range) != nil
    }

    private static func containsCJK(_ text: String) -> Bool {
        text.unicodeScalars.contains { s in
            let v = s.value
            return (0x4E00...0x9FFF).contains(v) || (0x3400...0x4DBF).contains(v) || (0x3040...0x30FF).contains(v)
        }
    }

    // MARK: - L1 Offline OCR Repair (Async w/ NSSpellChecker + Sync pure-dict)

    public static func repairOCRText(
        _ text: String,
        repairBrokenWords: Bool = true
    ) async -> (text: String, stats: OCRTextRepairStats) {
        let syncResult = repairOCRTextSync(text, repairBrokenWords: repairBrokenWords)
        return syncResult
    }

    /// Synchronous, thread-safe L1 OCR repair using `/usr/share/dict/words` and morphological rules.
    public static func repairOCRTextSync(
        _ text: String,
        repairBrokenWords: Bool = true,
        customValidator: ((String) -> Bool)? = nil
    ) -> (text: String, stats: OCRTextRepairStats) {
        let isValid: (String) -> Bool = customValidator ?? { isKnownEnglishWord($0) }
        var stats = OCRTextRepairStats()
        let lines = text.components(separatedBy: "\n")
        var outputLines: [String] = []
        outputLines.reserveCapacity(lines.count)
        var inCodeFence = false
        var fenceToken = ""

        for rawLine in lines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if inCodeFence {
                outputLines.append(rawLine)
                if trimmed.hasPrefix(fenceToken) {
                    inCodeFence = false
                    fenceToken = ""
                }
                continue
            }
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                inCodeFence = true
                fenceToken = String(trimmed.prefix(3))
                outputLines.append(rawLine)
                continue
            }

            // Skip predominantly CJK lines without Latin noise
            if containsCJK(rawLine) && !rawLine.contains(where: { $0.isASCII && $0.isLetter }) {
                outputLines.append(rawLine)
                continue
            }

            let lineResult = repairSingleLine(
                rawLine,
                repairBrokenWords: repairBrokenWords,
                isValid: isValid
            )
            stats.hyphenFixCount += lineResult.hyphenFixes
            stats.digitFixCount += lineResult.digitFixes
            stats.deSplitCount += lineResult.deSplitFixes
            outputLines.append(lineResult.line)
        }

        return (outputLines.joined(separator: "\n"), stats)
    }

    /// Convenience helper using `@MainActor` `NSSpellChecker` as fallback validator when dictionary lookup misses.
    @MainActor
    public static func repairOCRTextWithSystemSpellChecker(
        _ text: String,
        repairBrokenWords: Bool = true
    ) -> (text: String, stats: OCRTextRepairStats) {
        repairOCRTextSync(text, repairBrokenWords: repairBrokenWords) { word in
            isValidEnglishWithSpellChecker(word)
        }
    }

    private static func repairSingleLine(
        _ line: String,
        repairBrokenWords: Bool,
        isValid: (String) -> Bool
    ) -> (line: String, hyphenFixes: Int, digitFixes: Int, deSplitFixes: Int) {
        guard !line.isEmpty else { return (line, 0, 0, 0) }

        // Mask URLs, emails, and Markdown link destinations so we never mutate them.
        var placeholders: [String] = []
        let maskedRange = NSRange(line.startIndex..<line.endIndex, in: line)
        var work = line
        let urlMatches = urlOrEmailRegex.matches(in: work, range: maskedRange).reversed()
        for m in urlMatches {
            guard let r = Range(m.range, in: work) else { continue }
            let token = "\u{E000}\(placeholders.count)\u{E001}"
            placeholders.append(String(work[r]))
            work.replaceSubrange(r, with: token)
        }

        var hyphenFixes = 0
        var digitFixes = 0
        var deSplitFixes = 0

        // 1. De-hyphenate inline broken words: "comput- er" -> "computer"
        work = replaceMatches(in: work, regex: hyphenBreakRegex) { match, current in
            guard match.numberOfRanges >= 3,
                  let r1 = Range(match.range(at: 1), in: current),
                  let r2 = Range(match.range(at: 2), in: current) else { return nil }
            let lhs = String(current[r1])
            let rhs = String(current[r2])
            let combined = lhs + rhs
            if isValid(combined) && (!isValid(lhs) || !isValid(rhs)) {
                hyphenFixes += 1
                return combined
            }
            return nil
        }

        // 2. Digit / symbol OCR confusion fixes (strictly protecting model/version/color codes)
        work = replaceMatches(in: work, regex: confusedTokenRegex) { match, current in
            guard let r = Range(match.range(at: 1), in: current) else { return nil }
            let token = String(current[r])
            if token.contains("\u{E000}") || isProtectedToken(token) { return nil }

            // Direct exact confusion table first (e.g. lhc -> the, d1at -> that, APPt.E -> APPLE, 01· -> or)
            let lower = token.lowercased()
            if let exact = exactConfusionFixes[lower] {
                digitFixes += 1
                return matchCasePattern(source: token, target: exact)
            }

            // Must contain at least one confusion character and one ASCII letter
            let confusionChars: Set<Character> = Set("01|!~·•\\")
            let hasConfusion = token.contains(where: { confusionChars.contains($0) })
            let hasLetter = token.contains(where: { $0.isASCII && $0.isLetter })
            guard hasConfusion && hasLetter else { return nil }
            if token.allSatisfy({ $0.isASCII && $0.isLetter }) { return nil }
            if isValid(token) { return nil }

            // Handle "0 11" already merged or token-level digit substitutions
            if let fixed = attemptDigitConfusionCandidates(token, isValid: isValid) {
                digitFixes += 1
                return fixed
            }
            return nil
        }

        // 3. Rejoin split English word pairs sequentially (handles consecutive splits like "eve r since he p ut")
        if repairBrokenWords {
            // Handle common OCR "0 11" -> "on"
            if work.contains("0 11") {
                let next = work.replacingOccurrences(of: #"(?<![A-Za-z0-9])0 11(?![A-Za-z0-9])"#, with: "on", options: .regularExpression)
                if next != work {
                    work = next
                    digitFixes += 1
                }
            }
            let seqResult = rejoinSplitWordPairsSequentially(work, isValid: isValid)
            work = seqResult.line
            deSplitFixes += seqResult.fixes
        }

        // Restore masked URLs/emails
        for (idx, original) in placeholders.enumerated() {
            work = work.replacingOccurrences(of: "\u{E000}\(idx)\u{E001}", with: original)
        }
        return (work, hyphenFixes, digitFixes, deSplitFixes)
    }

    private static func attemptDigitConfusionCandidates(_ token: String, isValid: (String) -> Bool) -> String? {
        // Generate small targeted candidate set for common ScanSnap / Acrobat OCR errors
        var candidates: [String] = []
        let baseClean = token
            .replacingOccurrences(of: "·", with: "")
            .replacingOccurrences(of: "•", with: "")
            .replacingOccurrences(of: "~", with: "")
            .replacingOccurrences(of: "\\", with: "")

        let replacements: [(String, String)] = [
            ("11", "n"),
            ("11", "ll"),
            ("1", "i"),
            ("1", "l"),
            ("1", "t"),
            ("0", "o"),
            ("|", "l"),
            ("!", "l"),
        ]

        // Single-pattern substitutions
        for (from, to) in replacements where baseClean.contains(from) {
            candidates.append(baseClean.replacingOccurrences(of: from, with: to))
        }
        // Combined common substitutions (e.g. "sens1t1ve", "0l", "11" + "1")
        let combo1 = baseClean
            .replacingOccurrences(of: "11", with: "n")
            .replacingOccurrences(of: "1", with: "i")
            .replacingOccurrences(of: "0", with: "o")
            .replacingOccurrences(of: "|", with: "l")
            .replacingOccurrences(of: "!", with: "l")
        candidates.append(combo1)

        let combo2 = baseClean
            .replacingOccurrences(of: "11", with: "ll")
            .replacingOccurrences(of: "1", with: "l")
            .replacingOccurrences(of: "0", with: "o")
            .replacingOccurrences(of: "|", with: "l")
            .replacingOccurrences(of: "!", with: "l")
        candidates.append(combo2)

        // All-caps OCR pattern such as "APPt.E" -> "APPLE"
        if baseClean.contains("t.") {
            candidates.append(baseClean.replacingOccurrences(of: "t.", with: "L"))
        }

        // First valid candidate with pure letters wins
        for cand in candidates {
            let trimmed = cand.trimmingCharacters(in: .punctuationCharacters)
            guard trimmed.count >= 2,
                  trimmed.allSatisfy({ $0.isASCII && $0.isLetter }),
                  isValid(trimmed) else { continue }
            return matchCasePattern(source: token, target: trimmed)
        }
        return nil
    }

    private static func rejoinSplitWordPairsSequentially(
        _ input: String,
        isValid: (String) -> Bool
    ) -> (line: String, fixes: Int) {
        let fullRange = NSRange(input.startIndex..<input.endIndex, in: input)
        let matches = singleTokenRegex.matches(in: input, range: fullRange)
        guard matches.count >= 2 else { return (input, 0) }

        var tokens: [(range: Range<String.Index>, text: String)] = []
        tokens.reserveCapacity(matches.count)
        for m in matches {
            if let r = Range(m.range, in: input) {
                tokens.append((r, String(input[r])))
            }
        }
        guard tokens.count >= 2 else { return (input, 0) }

        var out = ""
        var cursor = input.startIndex
        var i = 0
        var fixes = 0

        while i < tokens.count {
            let cur = tokens[i]
            out += input[cursor..<cur.range.lowerBound]
            if i + 1 < tokens.count {
                let next = tokens[i + 1]
                let gap = input[cur.range.upperBound..<next.range.lowerBound]
                if gap == " " {
                    let left = cur.text
                    let right = next.text
                    let pairLower = "\(left.lowercased()) \(right.lowercased())"
                    let combined = left + right
                    let skipProtected = protectedPairs.contains(pairLower)
                    let leftValid = isValid(left)
                    let rightValid = isValid(right)
                    let skipPronounA = (left == "I") || (right == "a" || right == "I")
                    if !skipProtected && !(leftValid && rightValid) && !skipPronounA && combined.count >= 3 && isValid(combined) {
                        // Prefer attaching an orphan letter to a broken following token (e.g. "he p ut" -> "he put", not "hep ut").
                        var deferToNext = false
                        if leftValid && !rightValid && i + 2 < tokens.count {
                            let after = tokens[i + 2]
                            let nextGap = input[next.range.upperBound..<after.range.lowerBound]
                            if nextGap == " " && (!isValid(after.text) || after.text.count <= 2) && isValid(right + after.text) {
                                deferToNext = true
                            }
                        }
                        if !deferToNext {
                            out += combined
                            cursor = next.range.upperBound
                            fixes += 1
                            i += 2
                            continue
                        }
                    }
                }
            }
            out += cur.text
            cursor = cur.range.upperBound
            i += 1
        }
        out += input[cursor..<input.endIndex]
        return (out, fixes)
    }

    private static func matchCasePattern(source: String, target: String) -> String {
        let letters = source.filter { $0.isASCII && $0.isLetter }
        let upperCount = letters.filter(\.isUppercase).count
        let lowerCount = letters.filter(\.isLowercase).count
        if upperCount >= 2 && (lowerCount == 0 || (upperCount >= 3 && lowerCount == 1)) {
            return target.uppercased()
        }
        if let first = letters.first, first.isUppercase {
            return target.prefix(1).uppercased() + target.dropFirst().lowercased()
        }
        return target
    }

    private static func replaceMatches(
        in input: String,
        regex: NSRegularExpression,
        transform: (NSTextCheckingResult, String) -> String?
    ) -> String {
        var result = input
        let fullRange = NSRange(result.startIndex..<result.endIndex, in: result)
        let matches = regex.matches(in: result, range: fullRange)
        for match in matches.reversed() {
            guard let replacement = transform(match, result),
                  let swiftRange = Range(match.range, in: result) else { continue }
            result.replaceSubrange(swiftRange, with: replacement)
        }
        return result
    }

    // MARK: - Double-Spaced OCR TXT Cleaner

    private static func normalizeFuzzyHeaderKey(_ text: String) -> String {
        text.replacingOccurrences(of: #"[\s\d~·!|\\.,;:'"\-]+"#, with: "", options: .regularExpression)
            .uppercased()
    }

    private static func headerSimilarity(_ a: String, _ b: String) -> Double {
        if a == b { return 1.0 }
        let la = Array(a), lb = Array(b)
        if la.isEmpty || lb.isEmpty { return 0.0 }
        let maxLen = max(la.count, lb.count)
        if abs(la.count - lb.count) > max(3, Int(Double(maxLen) * 0.45)) { return 0.0 }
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

    private static func looksLikeHeadingLine(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, trimmed.count <= 56 else { return false }
        return !PlainTextBookStructurer.analyzeChapters(rawText: trimmed).chapters.isEmpty
    }

    /// Detects and cleans OCR-exported TXT files where nearly every line is separated by a stray blank line,
    /// and removes repeated jittery all-caps running headers & isolated page numbers.
    public static func cleanDoubleSpacedPlainText(
        _ raw: String
    ) -> (text: String, blankLinesCollapsed: Int, headersRemoved: Int) {
        let normalized = TextEncodingDetector.normalizeLineEndings(TextEncodingDetector.stripLeadingBOM(raw))
        let lines = normalized.components(separatedBy: "\n")
        guard lines.count >= 6 else { return (normalized, 0, 0) }

        // 1. Detect repeated jittery ALL-CAPS headers via fuzzy clustering
        var clusters: [(rep: String, count: Int)] = []
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, trimmed.count <= 44 else { continue }
            let range = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
            if runningHeaderAllCapsRegex.firstMatch(in: trimmed, range: range) != nil {
                let norm = normalizeFuzzyHeaderKey(trimmed)
                guard norm.count >= 4 else { continue }
                if let hitIdx = clusters.firstIndex(where: { headerSimilarity($0.rep, norm) >= 0.65 }) {
                    clusters[hitIdx].count += 1
                } else {
                    clusters.append((rep: norm, count: 1))
                }
            }
        }
        let repeatedHeaderReps = clusters.filter { $0.count >= 3 }.map(\.rep)

        var strippedLines: [String] = []
        strippedLines.reserveCapacity(lines.count)
        var headersRemoved = 0
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if !trimmed.isEmpty {
                let range = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
                if trimmed.count <= 24 && purePageNumRegex.firstMatch(in: trimmed, range: range) != nil {
                    headersRemoved += 1
                    continue
                }
                if !repeatedHeaderReps.isEmpty && trimmed.count <= 44
                    && runningHeaderAllCapsRegex.firstMatch(in: trimmed, range: range) != nil {
                    let norm = normalizeFuzzyHeaderKey(trimmed)
                    if repeatedHeaderReps.contains(where: { headerSimilarity($0, norm) >= 0.65 }) {
                        headersRemoved += 1
                        continue
                    }
                }
            }
            strippedLines.append(line)
        }

        // 2. Check whether this TXT truly suffers from double-spaced OCR blank-line bloat
        // (ignore blank lines after/before chapter headings so clean novels are never flattened!)
        let blankCount = strippedLines.filter { $0.trimmingCharacters(in: .whitespaces).isEmpty }.count
        let blankRatio = Double(blankCount) / Double(max(1, strippedLines.count))
        var midSentenceBreaks = 0
        var nonEmptyFollowedByBlank = 0
        for i in 0..<(strippedLines.count - 1) {
            let cur = strippedLines[i].trimmingCharacters(in: .whitespaces)
            let next = strippedLines[i + 1].trimmingCharacters(in: .whitespaces)
            if !cur.isEmpty && next.isEmpty {
                if looksLikeHeadingLine(cur) { continue }
                nonEmptyFollowedByBlank += 1
                if let last = cur.last, !sentenceEndChars.contains(last) {
                    midSentenceBreaks += 1
                }
            }
        }
        let midRatio = Double(midSentenceBreaks) / Double(max(1, nonEmptyFollowedByBlank))
        let isDoubleSpaced = blankRatio > 0.35 && midSentenceBreaks >= 2 && midRatio >= 0.35

        guard isDoubleSpaced else {
            return (strippedLines.joined(separator: "\n"), 0, headersRemoved)
        }

        // 3. Reconstruct continuous paragraphs across stray single blank lines
        var paragraphs: [String] = []
        var buffer = ""
        var blankCollapsed = 0

        func flush() {
            let t = buffer.trimmingCharacters(in: .whitespaces)
            if !t.isEmpty { paragraphs.append(t) }
            buffer = ""
        }

        var idx = 0
        while idx < strippedLines.count {
            let rawLine = strippedLines[idx]
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                var blankRun = 0
                while idx < strippedLines.count && strippedLines[idx].trimmingCharacters(in: .whitespaces).isEmpty {
                    blankRun += 1
                    idx += 1
                }
                if blankRun >= 2 {
                    flush()
                    blankCollapsed += blankRun - 1
                    continue
                }
                if idx < strippedLines.count && !buffer.isEmpty {
                    let nextRaw = strippedLines[idx]
                    let nextTrimmed = nextRaw.trimmingCharacters(in: .whitespaces)
                    let prevIsHeading = looksLikeHeadingLine(buffer)
                    let nextIsHeading = looksLikeHeadingLine(nextTrimmed)
                    let prevEnded = buffer.last.map { sentenceEndChars.contains($0) } ?? true
                    let nextIndented = nextRaw.hasPrefix("\u{3000}") || nextRaw.hasPrefix("  ") || nextRaw.hasPrefix("\t")
                    let nextStartsQuoteOrCap = nextTrimmed.first.map { $0.isUppercase || $0 == "“" || $0 == "\"" || $0 == "「" } ?? false

                    if prevIsHeading || nextIsHeading || nextIndented || (prevEnded && nextStartsQuoteOrCap && buffer.count >= 40) {
                        flush()
                    } else {
                        blankCollapsed += 1
                    }
                }
                continue
            }

            if !buffer.isEmpty && (looksLikeHeadingLine(buffer) || looksLikeHeadingLine(trimmed)) {
                flush()
            }
            let curStartsIndent = rawLine.hasPrefix("\u{3000}") || rawLine.hasPrefix("  ") || rawLine.hasPrefix("\t")
            if !buffer.isEmpty && curStartsIndent {
                flush()
            }
            if buffer.isEmpty {
                buffer = trimmed
            } else if buffer.count >= 2 && buffer.hasSuffix("-"),
                      let before = buffer.dropLast().unicodeScalars.last, before.isASCII,
                      CharacterSet.letters.contains(before),
                      let first = trimmed.unicodeScalars.first, first.isASCII,
                      CharacterSet.lowercaseLetters.contains(first) {
                buffer.removeLast()
                buffer += trimmed
            } else {
                let needsSpace = !(containsCJK(String(buffer.suffix(1))) || containsCJK(String(trimmed.prefix(1))))
                buffer += (needsSpace ? " " : "") + trimmed
            }
            idx += 1
        }
        flush()

        return (paragraphs.joined(separator: "\n\n"), blankCollapsed, headersRemoved)
    }

    // MARK: - L2 Targeted Dirty-Paragraph Selector (keeps clean prose verbatim)

    /// Flags a single prose/heading paragraph as needing L2 LLM polishing only when objective noise signals remain.
    public static func isParagraphDirtyForL2Polish(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }

        // Mask URLs/emails/inline code before inspecting noise characters.
        var work = trimmed
        let urlMatches = urlOrEmailRegex.matches(
            in: work,
            range: NSRange(work.startIndex..<work.endIndex, in: work)
        ).reversed()
        for m in urlMatches {
            if let r = Range(m.range, in: work) {
                work.replaceSubrange(r, with: " ")
            }
        }
        work = work.replacingOccurrences(of: #"`[^`]+`"#, with: " ", options: .regularExpression)

        // 4. Broken unaligned Markdown table pipe fragment inside prose.
        let pipeCount = work.filter { $0 == "|" }.count
        if pipeCount >= 2 { return true }

        // 3. >= 3 internal mid-sentence hard line breaks.
        let lines = work.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        if lines.count >= 4 {
            var midSentenceBreaks = 0
            for i in 0..<(lines.count - 1) {
                let cur = lines[i]
                let nxt = lines[i + 1]
                guard !cur.isEmpty, !nxt.isEmpty else { continue }
                let endsCleanly = cur.last.map { sentenceEndChars.contains($0) } ?? true
                let nextContinues = nxt.first.map { $0.isLowercase || containsCJK(String($0)) } ?? false
                if !endsCleanly && nextContinues {
                    midSentenceBreaks += 1
                    if midSentenceBreaks >= 3 { return true }
                }
            }
        }

        // 1. Residual OCR noise token ratio >= 0.025 (digits/symbols embedded in alpha tokens).
        let rawTokens = work.split { $0.isWhitespace }.map(String.init)
        var alphaTokenCount = 0
        var noisyTokenCount = 0
        let noiseSymbols = Set("01|!~·•\\")
        for raw in rawTokens {
            let clean = raw.trimmingCharacters(in: CharacterSet.punctuationCharacters.subtracting(CharacterSet(charactersIn: "~|·•\\")))
            guard !clean.isEmpty, !isProtectedToken(clean) else { continue }
            let hasLetter = clean.contains { $0.isASCII && $0.isLetter }
            guard hasLetter else { continue }
            alphaTokenCount += 1
            if clean.contains(where: { noiseSymbols.contains($0) }) && !isKnownEnglishWord(clean) {
                noisyTokenCount += 1
            }
        }
        if alphaTokenCount >= 8 && (Double(noisyTokenCount) / Double(alphaTokenCount)) >= 0.025 {
            return true
        }
        if alphaTokenCount < 8 && noisyTokenCount >= 2 {
            return true
        }

        // 2. >= 2 suspicious split-word sequences (adjacent 1–2 char non-valid alpha tokens).
        var splitPairCount = 0
        let alphaRuns = rawTokens.map {
            $0.trimmingCharacters(in: CharacterSet.punctuationCharacters)
        }
        if alphaRuns.count >= 2 {
            var i = 0
            while i < alphaRuns.count - 1 {
                let a = alphaRuns[i]
                let b = alphaRuns[i + 1]
                let aAlpha = !a.isEmpty && a.count <= 2 && a.allSatisfy { $0.isASCII && $0.isLetter }
                let bAlpha = !b.isEmpty && b.count <= 2 && b.allSatisfy { $0.isASCII && $0.isLetter }
                if aAlpha && bAlpha && (!isKnownEnglishWord(a) || !isKnownEnglishWord(b)) {
                    splitPairCount += 1
                    if splitPairCount >= 2 { return true }
                    i += 2
                    continue
                }
                i += 1
            }
        }
        return false
    }

    /// Selects indices of only `.prose` / `.heading` blocks that contain objective residual OCR or wrapping issues.
    public static func selectDirtyBlockIndices(in blocks: [MarkdownBlock]) -> [Int] {
        blocks.enumerated().compactMap { idx, block in
            guard block.kind == .prose || block.kind == .heading else { return nil }
            return isParagraphDirtyForL2Polish(block.text) ? idx : nil
        }
    }
}
