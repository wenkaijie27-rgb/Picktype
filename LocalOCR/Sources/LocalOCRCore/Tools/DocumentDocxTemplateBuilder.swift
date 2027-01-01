import Foundation

/// Builds and caches lightweight Pandoc `reference.docx` templates tailored for CJK & Latin typography.
public enum DocumentDocxTemplateBuilder {
    public static func defaultCacheDirectory() -> URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return caches.appendingPathComponent("Picktype/doc_templates", isDirectory: true)
    }

    /// Patches Pandoc's default `word/styles.xml` with preset fonts, table borders, and code shading.
    public static func patchStylesXML(_ stylesXML: String, preset: DocumentStylePreset, fontSizePt: Int) -> String {
        let clampedPt = max(9, min(16, fontSizePt))
        let halfPt = clampedPt * 2
        let (latinFont, eastAsiaFont, bordersXML): (String, String, String) = {
            switch preset {
            case .print:
                return (
                    "Georgia",
                    "Songti SC",
                    """
                    <w:tblBorders>
                      <w:top w:val="single" w:sz="6" w:space="0" w:color="C7C7CC" />
                      <w:left w:val="single" w:sz="4" w:space="0" w:color="C7C7CC" />
                      <w:bottom w:val="single" w:sz="6" w:space="0" w:color="C7C7CC" />
                      <w:right w:val="single" w:sz="4" w:space="0" w:color="C7C7CC" />
                      <w:insideH w:val="single" w:sz="4" w:space="0" w:color="E5E5EA" />
                      <w:insideV w:val="single" w:sz="4" w:space="0" w:color="E5E5EA" />
                    </w:tblBorders>
                    """
                )
            case .academic:
                return (
                    "Times New Roman",
                    "Songti SC",
                    """
                    <w:tblBorders>
                      <w:top w:val="single" w:sz="12" w:space="0" w:color="1C1C1E" />
                      <w:left w:val="none" w:sz="0" w:space="0" w:color="auto" />
                      <w:bottom w:val="single" w:sz="12" w:space="0" w:color="1C1C1E" />
                      <w:right w:val="none" w:sz="0" w:space="0" w:color="auto" />
                      <w:insideH w:val="single" w:sz="4" w:space="0" w:color="C7C7CC" />
                      <w:insideV w:val="none" w:sz="0" w:space="0" w:color="auto" />
                    </w:tblBorders>
                    """
                )
            case .notes:
                return (
                    "Helvetica Neue",
                    "PingFang SC",
                    """
                    <w:tblBorders>
                      <w:top w:val="single" w:sz="6" w:space="0" w:color="D1D1D6" />
                      <w:left w:val="single" w:sz="4" w:space="0" w:color="D1D1D6" />
                      <w:bottom w:val="single" w:sz="6" w:space="0" w:color="D1D1D6" />
                      <w:right w:val="single" w:sz="4" w:space="0" w:color="D1D1D6" />
                      <w:insideH w:val="single" w:sz="4" w:space="0" w:color="E5E5EA" />
                      <w:insideV w:val="single" w:sz="4" w:space="0" w:color="E5E5EA" />
                    </w:tblBorders>
                    """
                )
            }
        }()

        var xml = stylesXML

        // 1. Replace default rFonts and font size inside <w:docDefaults>...</w:docDefaults>
        if let docDefaultsRange = xml.range(of: #"<w:docDefaults>[\s\S]*?</w:docDefaults>"#, options: .regularExpression) {
            var block = String(xml[docDefaultsRange])
            let fontReplacement = "<w:rFonts w:ascii=\"\(latinFont)\" w:hAnsi=\"\(latinFont)\" w:eastAsia=\"\(eastAsiaFont)\" w:cs=\"\(latinFont)\" />"
            block = replaceFirstRegex(
                in: block,
                pattern: #"<w:rFonts\b[^/>]*/>"#,
                with: fontReplacement
            )
            block = replaceFirstRegex(
                in: block,
                pattern: #"<w:sz\s+w:val="\d+"\s*/>"#,
                with: "<w:sz w:val=\"\(halfPt)\" />"
            )
            block = replaceFirstRegex(
                in: block,
                pattern: #"<w:szCs\s+w:val="\d+"\s*/>"#,
                with: "<w:szCs w:val=\"\(halfPt)\" />"
            )
            xml.replaceSubrange(docDefaultsRange, with: block)
        }

        // 2. Patch Table style borders and comfortable cell margins
        if let tableStyleRange = xml.range(
            of: #"<w:style\b[^>]*w:type="table"[^>]*w:styleId="Table"[^>]*>[\s\S]*?</w:style>"#,
            options: .regularExpression
        ) {
            var block = String(xml[tableStyleRange])
            if let bordersRange = block.range(of: #"<w:tblBorders>[\s\S]*?</w:tblBorders>"#, options: .regularExpression) {
                block.replaceSubrange(bordersRange, with: bordersXML)
            } else if let tblPrClose = block.range(of: "</w:tblPr>") {
                block.insert(contentsOf: "\n      \(bordersXML)\n    ", at: tblPrClose.lowerBound)
            }
            let marginReplacement = """
            <w:tblCellMar>
              <w:top w:w="72" w:type="dxa" />
              <w:left w:w="108" w:type="dxa" />
              <w:bottom w:w="72" w:type="dxa" />
              <w:right w:w="108" w:type="dxa" />
            </w:tblCellMar>
            """
            if let marRange = block.range(of: #"<w:tblCellMar>[\s\S]*?</w:tblCellMar>"#, options: .regularExpression) {
                block.replaceSubrange(marRange, with: marginReplacement)
            }
            xml.replaceSubrange(tableStyleRange, with: block)
        }

        // 2b. Patch Heading1..Heading3 font families so Word headings match the chosen CJK/Latin preset
        for headingID in ["Heading1", "Heading2", "Heading3"] {
            let pattern = "<w:style\\b[^>]*w:styleId=\"\(headingID)\"[^>]*>[\\s\\S]*?</w:style>"
            guard let headingRange = xml.range(of: pattern, options: .regularExpression) else { continue }
            var block = String(xml[headingRange])
            let fontReplacement = "<w:rFonts w:ascii=\"\(latinFont)\" w:hAnsi=\"\(latinFont)\" w:eastAsia=\"\(eastAsiaFont)\" w:cs=\"\(latinFont)\" />"
            if block.range(of: #"<w:rFonts\b[^/>]*/>"#, options: .regularExpression) != nil {
                block = replaceFirstRegex(in: block, pattern: #"<w:rFonts\b[^/>]*/>"#, with: fontReplacement)
            } else if let rPrClose = block.range(of: "</w:rPr>") {
                block.insert(contentsOf: "\n      \(fontReplacement)\n    ", at: rPrClose.lowerBound)
            } else if let styleClose = block.range(of: "</w:style>", options: .backwards) {
                block.insert(contentsOf: "\n    <w:rPr>\(fontReplacement)</w:rPr>\n  ", at: styleClose.lowerBound)
            }
            xml.replaceSubrange(headingRange, with: block)
        }

        // 3. Configure SourceCode paragraph style with monospace font and light gray shading
        let sourceCodeStyleXML = """
          <w:style w:type="paragraph" w:customStyle="1" w:styleId="SourceCode">
            <w:name w:val="Source Code" />
            <w:basedOn w:val="Normal" />
            <w:pPr>
              <w:shd w:val="clear" w:color="auto" w:fill="F5F5F7" />
              <w:spacing w:before="120" w:after="120" />
            </w:pPr>
            <w:rPr>
              <w:rFonts w:ascii="Menlo" w:hAnsi="Menlo" w:eastAsia="\(eastAsiaFont)" w:cs="Menlo" />
              <w:sz w:val="\(max(16, halfPt - 4))" />
              <w:szCs w:val="\(max(16, halfPt - 4))" />
            </w:rPr>
          </w:style>
        """
        if let existingCodeRange = xml.range(
            of: #"<w:style\b[^>]*w:styleId="SourceCode"[^>]*>[\s\S]*?</w:style>"#,
            options: .regularExpression
        ) {
            xml.replaceSubrange(existingCodeRange, with: sourceCodeStyleXML)
        } else if let stylesClose = xml.range(of: "</w:styles>", options: .backwards) {
            xml.insert(contentsOf: "\n\(sourceCodeStyleXML)\n", at: stylesClose.lowerBound)
        }

        return xml
    }

    /// Async wrapper so callers on `@MainActor` never block while generating a cached template.
    public static func prepareReferenceDocxAsync(
        pandocPath: String,
        preset: DocumentStylePreset,
        fontSizePt: Int,
        cacheDirectory: URL? = nil
    ) async -> URL? {
        await Task.detached(priority: .utility) {
            prepareReferenceDocx(
                pandocPath: pandocPath,
                preset: preset,
                fontSizePt: fontSizePt,
                cacheDirectory: cacheDirectory
            )
        }.value
    }

    /// Generates (or reuses a cached) styled `reference.docx` from Pandoc's built-in default data file.
    public static func prepareReferenceDocx(
        pandocPath: String,
        preset: DocumentStylePreset,
        fontSizePt: Int,
        cacheDirectory: URL? = nil
    ) -> URL? {
        let fm = FileManager.default
        let clampedPt = max(9, min(16, fontSizePt))
        let cacheDir = cacheDirectory ?? defaultCacheDirectory()
        let destURL = cacheDir.appendingPathComponent("reference_\(preset.rawValue)_\(clampedPt)pt_v2.docx")

        if let attrs = try? fm.attributesOfItem(atPath: destURL.path),
           let size = attrs[.size] as? Int64,
           size > 2048 {
            return destURL
        }

        let workDir = fm.temporaryDirectory.appendingPathComponent("picktype_docx_tpl_\(UUID().uuidString)", isDirectory: true)
        let unpackDir = workDir.appendingPathComponent("unpacked", isDirectory: true)
        let baseDocx = workDir.appendingPathComponent("base.docx")
        let builtDocx = workDir.appendingPathComponent("built.docx")
        defer { try? fm.removeItem(at: workDir) }

        do {
            try fm.createDirectory(at: unpackDir, withIntermediateDirectories: true)
            try fm.createDirectory(at: cacheDir, withIntermediateDirectories: true)

            // 1. Export Pandoc's default reference.docx
            guard let defaultBytes = runCaptureStdout(
                executable: pandocPath,
                arguments: ["--print-default-data-file", "reference.docx"]
            ), defaultBytes.count > 1000 else {
                return nil
            }
            try defaultBytes.write(to: baseDocx)

            // 2. Unzip
            guard runWait(executable: "/usr/bin/unzip", arguments: ["-q", baseDocx.path, "-d", unpackDir.path]) else {
                return nil
            }

            // 3. Patch word/styles.xml
            let stylesURL = unpackDir.appendingPathComponent("word/styles.xml")
            guard let rawXML = try? String(contentsOf: stylesURL, encoding: .utf8) else {
                return nil
            }
            let patchedXML = patchStylesXML(rawXML, preset: preset, fontSizePt: clampedPt)
            try patchedXML.write(to: stylesURL, atomically: true, encoding: .utf8)

            // 4. Re-zip into valid .docx preserving relative paths
            guard runWait(
                executable: "/usr/bin/zip",
                arguments: ["-qr", builtDocx.path, "."],
                currentDirectory: unpackDir
            ) else {
                return nil
            }

            try? fm.removeItem(at: destURL)
            try fm.moveItem(at: builtDocx, to: destURL)
            return destURL
        } catch {
            return nil
        }
    }

    private static func replaceFirstRegex(in text: String, pattern: String, with replacement: String) -> String {
        guard let range = text.range(of: pattern, options: .regularExpression) else { return text }
        var out = text
        out.replaceSubrange(range, with: replacement)
        return out
    }

    private static func runCaptureStdout(executable: String, arguments: [String]) -> Data? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = arguments
        let out = Pipe()
        let err = Pipe()
        proc.standardOutput = out
        proc.standardError = err
        do {
            try proc.run()
            let errGroup = DispatchGroup()
            errGroup.enter()
            DispatchQueue.global(qos: .utility).async {
                _ = err.fileHandleForReading.readDataToEndOfFile()
                errGroup.leave()
            }
            let data = out.fileHandleForReading.readDataToEndOfFile()
            errGroup.wait()
            proc.waitUntilExit()
            return proc.terminationStatus == 0 ? data : nil
        } catch {
            return nil
        }
    }

    private static func runWait(
        executable: String,
        arguments: [String],
        currentDirectory: URL? = nil
    ) -> Bool {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = arguments
        if let currentDirectory {
            proc.currentDirectoryURL = currentDirectory
        }
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            proc.waitUntilExit()
            return proc.terminationStatus == 0
        } catch {
            return false
        }
    }
}
