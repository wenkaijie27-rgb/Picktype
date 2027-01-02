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

    // MARK: - v2.6.0 Non-PDF Lossless Upgrades

    private static let obsidianWikiImageRegex = try! NSRegularExpression(
        pattern: #"!\[\[([^\]|]+)(?:\|([^\]]+))?\]\]"#
    )
    private static let wikiImageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "webp", "svg", "heic", "tiff", "tif", "bmp",
    ]
    private static let sizeAliasRegex = try! NSRegularExpression(
        pattern: #"^\d+(?:x\d+)?$"#,
        options: [.caseInsensitive]
    )
    private static let htmlImgTagRegex = try! NSRegularExpression(
        pattern: #"<img\b[^>]*>"#,
        options: [.caseInsensitive]
    )
    private static let docxBoldLineRegex = try! NSRegularExpression(
        pattern: #"^\*\*([^*]{2,64})\*\*$"#
    )
    private static let docxTopHeadingRegex = try! NSRegularExpression(
        pattern: #"^(?:第[0-9一二三四五六七八九十百千万]+[章卷部篇回]|chapter\s+\d+|part\s+[ivx\d]+|[一二三四五六七八九十]+[、.．]\s*\S+)"#,
        options: [.caseInsensitive]
    )
    private static let docxSubHeadingRegex = try! NSRegularExpression(
        pattern: #"^\d+(?:\.\d+)+\s+\S+"#
    )
    private static let docxNumHeadingRegex = try! NSRegularExpression(
        pattern: #"^\d+[、.．]\s+\S+"#
    )

    /// Resolves Obsidian-style `![[image.png|alias]]` embeds outside code fences into standard Markdown image links.
    public static func resolveObsidianWikiImages(
        _ markdown: String,
        sourceDir: URL
    ) -> (markdown: String, resolvedCount: Int) {
        let lines = markdown.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var output: [String] = []
        output.reserveCapacity(lines.count)
        var inCodeFence = false
        var fenceToken = ""
        var resolvedCount = 0
        var bfsIndex: [String: String]? = nil

        func findRelativeImagePath(for rawTarget: String) -> String? {
            let trimmed = rawTarget.trimmingCharacters(in: .whitespacesAndNewlines)
            let cleaned = trimmed.components(separatedBy: "#").first?.trimmingCharacters(in: .whitespaces) ?? trimmed
            guard !cleaned.isEmpty else { return nil }
            let ext = (cleaned as NSString).pathExtension.lowercased()
            guard wikiImageExtensions.contains(ext) else { return nil }

            let fm = FileManager.default
            // Direct path or common Obsidian attachment subfolders
            let candidatePrefixes = ["", "attachments", "assets", "images", "media", "files"]
            for prefix in candidatePrefixes {
                let rel = prefix.isEmpty ? cleaned : "\(prefix)/\(cleaned)"
                let candidate = sourceDir.appendingPathComponent(rel)
                if fm.fileExists(atPath: candidate.path) {
                    return rel
                }
            }
            // Lazy shallow BFS index inside sourceDir (max depth 3, max 400 entries)
            if bfsIndex == nil {
                bfsIndex = buildShallowImageIndex(root: sourceDir, maxDepth: 3, maxEntries: 400)
            }
            let fileName = (cleaned as NSString).lastPathComponent.lowercased()
            return bfsIndex?[fileName]
        }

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

            let nsLine = line as NSString
            let matches = obsidianWikiImageRegex.matches(in: line, range: NSRange(location: 0, length: nsLine.length))
            if matches.isEmpty {
                output.append(line)
                continue
            }

            var updated = line
            for match in matches.reversed() {
                guard match.numberOfRanges >= 2,
                      let fullRange = Range(match.range, in: updated),
                      let targetRange = Range(match.range(at: 1), in: updated) else { continue }
                let rawTarget = String(updated[targetRange])
                guard let relPath = findRelativeImagePath(for: rawTarget) else { continue }

                var alt = ""
                if match.numberOfRanges >= 3,
                   match.range(at: 2).location != NSNotFound,
                   let aliasRange = Range(match.range(at: 2), in: updated) {
                    let alias = String(updated[aliasRange]).trimmingCharacters(in: .whitespacesAndNewlines)
                    let isSizeAlias = sizeAliasRegex.firstMatch(
                        in: alias,
                        range: NSRange(alias.startIndex..<alias.endIndex, in: alias)
                    ) != nil
                    if !isSizeAlias {
                        alt = alias
                            .replacingOccurrences(of: "[", with: "\\[")
                            .replacingOccurrences(of: "]", with: "\\]")
                    }
                }
                let encodedPath = relPath
                    .split(separator: "/", omittingEmptySubsequences: false)
                    .map { seg in
                        seg.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String(seg)
                    }
                    .joined(separator: "/")
                updated.replaceSubrange(fullRange, with: "![\(alt)](\(encodedPath))")
                resolvedCount += 1
            }
            output.append(updated)
        }

        return (output.joined(separator: "\n"), resolvedCount)
    }

    private static func buildShallowImageIndex(root: URL, maxDepth: Int, maxEntries: Int) -> [String: String] {
        var index: [String: String] = [:]
        let fm = FileManager.default
        let rootPath = root.standardizedFileURL.path
        var queue: [(url: URL, depth: Int)] = [(root, 0)]
        var visited = 0

        while !queue.isEmpty && visited < maxEntries {
            let current = queue.removeFirst()
            guard let children = try? fm.contentsOfDirectory(
                at: current.url,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) else { continue }

            for child in children {
                visited += 1
                if visited > maxEntries { break }
                let isDir = (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
                if isDir {
                    if current.depth + 1 < maxDepth {
                        queue.append((child, current.depth + 1))
                    }
                    continue
                }
                let ext = child.pathExtension.lowercased()
                guard wikiImageExtensions.contains(ext) else { continue }
                let key = child.lastPathComponent.lowercased()
                if index[key] == nil {
                    let fullPath = child.standardizedFileURL.path
                    let rel = fullPath.hasPrefix(rootPath + "/")
                        ? String(fullPath.dropFirst(rootPath.count + 1))
                        : child.lastPathComponent
                    index[key] = rel
                }
            }
        }
        return index
    }

    /// Promotes lazy-loading `data-src` / `data-original` URLs into `src` when `src` is absent, empty, or a `data:` placeholder.
    public static func promoteLazyHTMLImageSources(_ html: String) -> String {
        let nsHTML = html as NSString
        let matches = htmlImgTagRegex.matches(in: html, range: NSRange(location: 0, length: nsHTML.length))
        guard !matches.isEmpty else { return html }

        var result = html
        for match in matches.reversed() {
            guard let range = Range(match.range, in: result) else { continue }
            let tag = String(result[range])
            let existingSrc = htmlAttributeValue(in: tag, name: "src")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let needsPromote = existingSrc.isEmpty || existingSrc.lowercased().hasPrefix("data:")
            guard needsPromote else { continue }

            let lazyURL = htmlAttributeValue(in: tag, name: "data-src")
                ?? htmlAttributeValue(in: tag, name: "data-original")
            guard let candidate = lazyURL?.trimmingCharacters(in: .whitespacesAndNewlines),
                  candidate.lowercased().hasPrefix("http://") || candidate.lowercased().hasPrefix("https://") else {
                continue
            }

            let updatedTag: String
            if let srcRange = htmlAttributeRange(in: tag, name: "src") {
                var copy = tag
                copy.replaceSubrange(srcRange, with: "src=\"\(candidate)\"")
                updatedTag = copy
            } else if tag.hasSuffix("/>") {
                updatedTag = String(tag.dropLast(2)) + " src=\"\(candidate)\" />"
            } else if tag.hasSuffix(">") {
                updatedTag = String(tag.dropLast(1)) + " src=\"\(candidate)\">"
            } else {
                updatedTag = tag
            }
            result.replaceSubrange(range, with: updatedTag)
        }
        return result
    }

    /// Rejects non-HTTP(S) schemes and loopback / link-local / private RFC1918 hosts to prevent SSRF during HTML image localization.
    public static func isSafeRemoteImageURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            return false
        }
        guard let rawHost = url.host?.lowercased(), !rawHost.isEmpty else {
            return false
        }
        let host = rawHost.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if host == "localhost" || host.hasSuffix(".local") || host == "0.0.0.0" || host == "::1" {
            return false
        }
        let octets = host.split(separator: ".").compactMap { Int($0) }
        if octets.count == 4 && octets.allSatisfy({ (0...255).contains($0) }) {
            let a = octets[0], b = octets[1]
            if a == 0 || a == 127 || a == 10 { return false }
            if a == 169 && b == 254 { return false }
            if a == 192 && b == 168 { return false }
            if a == 172 && (16...31).contains(b) { return false }
        }
        return true
    }

    /// Downloads remote HTTP(S) `<img>` assets referenced by an HTML document into `mediaDir` with strict SSRF, size, and timeout guards.
    public static func localizeRemoteHTMLImages(
        _ html: String,
        into mediaDir: URL,
        mediaPrefix: String = "media",
        maxImages: Int = 40,
        timeoutSeconds: TimeInterval = 6
    ) async -> (html: String, downloadedCount: Int, failedCount: Int) {
        let promoted = promoteLazyHTMLImageSources(html)
        let nsHTML = promoted as NSString
        let matches = htmlImgTagRegex.matches(in: promoted, range: NSRange(location: 0, length: nsHTML.length))
        guard !matches.isEmpty else { return (promoted, 0, 0) }

        var uniqueURLs: [String] = []
        var seen = Set<String>()
        for m in matches {
            guard let r = Range(m.range, in: promoted) else { continue }
            let tag = String(promoted[r])
            guard let src = htmlAttributeValue(in: tag, name: "src")?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !src.isEmpty,
                  let url = URL(string: src),
                  isSafeRemoteImageURL(url) else { continue }
            if seen.insert(src).inserted {
                uniqueURLs.append(src)
                if uniqueURLs.count >= maxImages { break }
            }
        }
        guard !uniqueURLs.isEmpty else { return (promoted, 0, 0) }

        try? FileManager.default.createDirectory(at: mediaDir, withIntermediateDirectories: true)
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeoutSeconds
        config.timeoutIntervalForResource = timeoutSeconds + 2
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        let cleanPrefix = mediaPrefix.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        var replacements: [String: String] = [:]
        var downloaded = 0
        var failed = 0
        let maxBytes = 10 * 1024 * 1024

        for (index, rawURL) in uniqueURLs.enumerated() {
            guard let url = URL(string: rawURL) else {
                failed += 1
                continue
            }
            do {
                var req = URLRequest(url: url)
                req.timeoutInterval = timeoutSeconds
                let (data, resp) = try await session.data(for: req)
                guard let http = resp as? HTTPURLResponse,
                      (200...299).contains(http.statusCode),
                      !data.isEmpty,
                      data.count <= maxBytes,
                      let ext = sniffImageExtension(data: data, mimeType: http.value(forHTTPHeaderField: "Content-Type")) else {
                    failed += 1
                    continue
                }
                let filename = String(format: "web_%03d.%@", index + 1, ext)
                let dst = mediaDir.appendingPathComponent(filename)
                try data.write(to: dst, options: .atomic)
                let rel = cleanPrefix.isEmpty ? filename : "\(cleanPrefix)/\(filename)"
                replacements[rawURL] = rel
                downloaded += 1
            } catch {
                failed += 1
            }
        }

        guard !replacements.isEmpty else {
            return (promoted, downloaded, failed)
        }

        var localized = promoted
        let postMatches = htmlImgTagRegex.matches(
            in: localized,
            range: NSRange(location: 0, length: (localized as NSString).length)
        )
        for m in postMatches.reversed() {
            guard let range = Range(m.range, in: localized) else { continue }
            let tag = String(localized[range])
            guard let src = htmlAttributeValue(in: tag, name: "src")?.trimmingCharacters(in: .whitespacesAndNewlines),
                  let localRel = replacements[src],
                  let srcRange = htmlAttributeRange(in: tag, name: "src") else { continue }
            var copy = tag
            copy.replaceSubrange(srcRange, with: "src=\"\(localRel)\"")
            localized.replaceSubrange(range, with: copy)
        }
        return (localized, downloaded, failed)
    }

    private static func sniffImageExtension(data: Data, mimeType: String?) -> String? {
        let bytes = [UInt8](data.prefix(12))
        if bytes.count >= 3 && bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF { return "jpg" }
        if bytes.count >= 8 && bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4E && bytes[3] == 0x47 { return "png" }
        if bytes.count >= 6 && bytes[0] == 0x47 && bytes[1] == 0x49 && bytes[2] == 0x46 { return "gif" }
        if bytes.count >= 12 && bytes[0] == 0x52 && bytes[1] == 0x49 && bytes[2] == 0x46 && bytes[3] == 0x46
            && bytes[8] == 0x57 && bytes[9] == 0x45 && bytes[10] == 0x42 && bytes[11] == 0x50 { return "webp" }
        if let mime = mimeType?.lowercased() {
            if mime.contains("jpeg") || mime.contains("jpg") { return "jpg" }
            if mime.contains("png") { return "png" }
            if mime.contains("gif") { return "gif" }
            if mime.contains("webp") { return "webp" }
            if mime.contains("svg") { return "svg" }
        }
        let head = String(decoding: data.prefix(200), as: UTF8.self).lowercased()
        if head.contains("<svg") { return "svg" }
        return nil
    }

    private static func htmlAttributeRange(in tag: String, name: String) -> Range<String.Index>? {
        let pat = #"\b"# + NSRegularExpression.escapedPattern(for: name) + #"\s*=\s*(?:"[^"]*"|'[^']*'|[^\s>]+)"#
        guard let rx = try? NSRegularExpression(pattern: pat, options: [.caseInsensitive]),
              let m = rx.firstMatch(in: tag, range: NSRange(tag.startIndex..<tag.endIndex, in: tag)) else {
            return nil
        }
        return Range(m.range, in: tag)
    }

    private static func htmlAttributeValue(in tag: String, name: String) -> String? {
        let pat = #"\b"# + NSRegularExpression.escapedPattern(for: name) + #"\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))"#
        guard let rx = try? NSRegularExpression(pattern: pat, options: [.caseInsensitive]),
              let m = rx.firstMatch(in: tag, range: NSRange(tag.startIndex..<tag.endIndex, in: tag)) else {
            return nil
        }
        for group in 1...3 where group < m.numberOfRanges && m.range(at: group).location != NSNotFound {
            if let r = Range(m.range(at: group), in: tag) {
                return String(tag[r])
            }
        }
        return nil
    }

    /// Promotes standalone bold heading lines (`**第1章 导论**`, `**1.1 背景**`) when a DOCX has fewer than 2 real `#` headings.
    /// Footnotes such as `[^1]` are preserved verbatim.
    public static func normalizeDocxBoldHeadings(_ markdown: String) -> (markdown: String, promotedCount: Int) {
        let lines = markdown.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var existingHeadings = 0
        var inCodeFence = false
        var fenceToken = ""
        for line in lines {
            let t = line.trimmingCharacters(in: .whitespaces)
            if inCodeFence {
                if t.hasPrefix(fenceToken) { inCodeFence = false; fenceToken = "" }
                continue
            }
            if t.hasPrefix("```") || t.hasPrefix("~~~") {
                inCodeFence = true
                fenceToken = String(t.prefix(3))
                continue
            }
            if t.range(of: #"^#{1,6}\s+\S"#, options: .regularExpression) != nil {
                existingHeadings += 1
            }
        }
        guard existingHeadings < 2 else { return (markdown, 0) }

        var output: [String] = []
        output.reserveCapacity(lines.count)
        inCodeFence = false
        fenceToken = ""
        var promoted = 0

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if inCodeFence {
                output.append(line)
                if trimmed.hasPrefix(fenceToken) { inCodeFence = false; fenceToken = "" }
                continue
            }
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                inCodeFence = true
                fenceToken = String(trimmed.prefix(3))
                output.append(line)
                continue
            }
            if let m = docxBoldLineRegex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)),
               m.numberOfRanges >= 2,
               let innerRange = Range(m.range(at: 1), in: trimmed) {
                let inner = String(trimmed[innerRange]).trimmingCharacters(in: .whitespacesAndNewlines)
                let badEnd = inner.hasSuffix(".") || inner.hasSuffix("。") || inner.hasSuffix(",") || inner.hasSuffix("，")
                if !badEnd && !inner.isEmpty {
                    let r = NSRange(inner.startIndex..<inner.endIndex, in: inner)
                    if docxTopHeadingRegex.firstMatch(in: inner, range: r) != nil {
                        output.append("# \(inner)")
                        promoted += 1
                        continue
                    }
                    if docxSubHeadingRegex.firstMatch(in: inner, range: r) != nil {
                        output.append("## \(inner)")
                        promoted += 1
                        continue
                    }
                    if docxNumHeadingRegex.firstMatch(in: inner, range: r) != nil {
                        output.append("# \(inner)")
                        promoted += 1
                        continue
                    }
                }
            }
            output.append(line)
        }
        return (output.joined(separator: "\n"), promoted)
    }
}
