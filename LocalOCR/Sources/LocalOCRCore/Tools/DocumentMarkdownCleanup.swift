import Foundation

/// Cleanup utilities for reverse conversions (EPUB/HTML/DOCX → Markdown) and article extraction.
public enum DocumentMarkdownCleanup {
    private static let fencedDivLineRegex = try! NSRegularExpression(pattern: #"^\s*:{3,}(?:\s+\{[^}]*\})?\s*$"#)
    private static let headingAttrSuffixRegex = try! NSRegularExpression(pattern: #"^(#{1,6}\s+.*?)\s+\{[^}]*\}\s*$"#)
    private static let pandocSpanRegex = try! NSRegularExpression(pattern: #"\[([^\[\]]+)\]\{[^}]*\}"#)
    private static let trailingInlineAttrRegex = try! NSRegularExpression(pattern: #"\s*\{(?:[.#][^}]*|style="[^"]*"[^}]*)\}"#)
    private static let htmlNoiseContainerRegex = try! NSRegularExpression(
        pattern: #"</?(?:div|span)\b[^>]*>|<a\b[^>]*\b(?:id|name)="[^"]*"[^>]*>\s*</a>"#,
        options: [.caseInsensitive]
    )

    /// Strips Pandoc fenced-divs, calibre/style attributes, spans, and orphan HTML container tags while keeping code fences intact.
    public static func cleanPandocMarkdown(_ markdown: String) -> String {
        let normalized = TextEncodingDetector.normalizeLineEndings(TextEncodingDetector.stripLeadingBOM(markdown))
        let lines = normalized.components(separatedBy: "\n")

        var output: [String] = []
        var inCodeFence = false
        var fenceToken = ""

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if inCodeFence {
                output.append(line)
                if trimmed.hasPrefix(fenceToken) {
                    inCodeFence = false
                    fenceToken = ""
                }
                continue
            }
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                inCodeFence = true
                fenceToken = String(trimmed.prefix(3))
                output.append(line)
                continue
            }

            let fullRange = NSRange(line.startIndex..<line.endIndex, in: line)
            // Drop standalone Pandoc fenced-div lines (e.g. "::: {.calibre1}", ":::").
            if fencedDivLineRegex.firstMatch(in: line, range: fullRange) != nil {
                continue
            }

            var cleaned = line
            // Strip heading attribute suffixes like "# Title {#ch001 .calibre2}"
            cleaned = replaceRegex(cleaned, regex: headingAttrSuffixRegex, template: "$1")
            // Unwrap Pandoc bracketed spans like "[text]{.calibre3}" -> "text"
            // Loop once or twice for simple nested cases.
            for _ in 0..<2 {
                let next = replaceRegex(cleaned, regex: pandocSpanRegex, template: "$1")
                if next == cleaned { break }
                cleaned = next
            }
            // Strip leftover inline attribute blocks "{.underline}", "{#id .foo}"
            cleaned = replaceRegex(cleaned, regex: trailingInlineAttrRegex, template: "")
            // Remove orphan <div>, </div>, <span>, </span>, and empty <a id="..."></a> anchors.
            cleaned = replaceRegex(cleaned, regex: htmlNoiseContainerRegex, template: "")

            if cleaned.trimmingCharacters(in: .whitespaces).isEmpty && !line.trimmingCharacters(in: .whitespaces).isEmpty {
                continue
            }
            output.append(cleaned)
        }

        // Collapse 3+ consecutive newlines down to 2 (a single blank line).
        var joined = output.joined(separator: "\n")
        joined = joined.replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
        return joined.trimmingCharacters(in: .newlines)
    }

    /// Strips scripts, styles, nav, aside, footer, forms, and comments; extracts <article>/<main> when substantial.
    public static func extractMainArticleHTML(_ html: String) -> String {
        let headTitle = firstMatchCapture(in: html, pattern: #"<title\b[^>]*>([\s\S]*?)</title>"#) ?? ""
        var cleaned = html

        // Remove HTML comments and non-content elements.
        let stripPatterns = [
            #"<!--[\s\S]*?-->"#,
            #"<script\b[^>]*>[\s\S]*?</script>"#,
            #"<style\b[^>]*>[\s\S]*?</style>"#,
            #"<noscript\b[^>]*>[\s\S]*?</noscript>"#,
            #"<nav\b[^>]*>[\s\S]*?</nav>"#,
            #"<aside\b[^>]*>[\s\S]*?</aside>"#,
            #"<footer\b[^>]*>[\s\S]*?</footer>"#,
            #"<form\b[^>]*>[\s\S]*?</form>"#,
        ]
        for pat in stripPatterns {
            cleaned = removeRegexMatches(cleaned, pattern: pat)
        }

        // Prefer <article> or <main> when it holds substantial readable text.
        for containerPattern in [#"<article\b[^>]*>([\s\S]*?)</article>"#, #"<main\b[^>]*>([\s\S]*?)</main>"#] {
            if let inner = firstMatchCapture(in: cleaned, pattern: containerPattern) {
                let plainLen = stripHTMLTags(inner).trimmingCharacters(in: .whitespacesAndNewlines).count
                if plainLen >= 180 {
                    let safeTitle = DocumentConverterService.escapeHTML(stripHTMLTags(headTitle).trimmingCharacters(in: .whitespacesAndNewlines))
                    return """
                    <!DOCTYPE html>
                    <html>
                    <head>
                    <meta charset="utf-8">
                    <title>\(safeTitle)</title>
                    </head>
                    <body>
                    \(inner)
                    </body>
                    </html>
                    """
                }
            }
        }

        return cleaned
    }

    private static func replaceRegex(_ input: String, regex: NSRegularExpression, template: String) -> String {
        let range = NSRange(input.startIndex..<input.endIndex, in: input)
        return regex.stringByReplacingMatches(in: input, range: range, withTemplate: template)
    }

    private static func removeRegexMatches(_ input: String, pattern: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return input
        }
        let range = NSRange(input.startIndex..<input.endIndex, in: input)
        return regex.stringByReplacingMatches(in: input, range: range, withTemplate: "")
    }

    private static func firstMatchCapture(in input: String, pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }
        let range = NSRange(input.startIndex..<input.endIndex, in: input)
        guard let m = regex.firstMatch(in: input, range: range),
              m.numberOfRanges >= 2,
              let r = Range(m.range(at: 1), in: input) else {
            return nil
        }
        return String(input[r])
    }

    private static func stripHTMLTags(_ html: String) -> String {
        removeRegexMatches(html, pattern: #"<[^>]+>"#)
    }
}
