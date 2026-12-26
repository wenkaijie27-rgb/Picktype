import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import LocalOCRCore

@Suite("v2.3.0 Phase 1 · Plain Text Book Structurer, EPUB 3 & AI Polish Guard")
struct DocumentConverterPhase1V23Tests {
    @Test("TextEncodingDetector decodes UTF-8 BOM, UTF-8, UTF-16 LE, and GB18030 accurately")
    func encodingDetection() {
        let sample = "第一章 赴任与窃贼\n\n到江户的第一日，米格的钱袋就丢了。"

        // UTF-8 BOM
        var bomData = Data([0xEF, 0xBB, 0xBF])
        bomData.append(Data(sample.utf8))
        let bomRes = TextEncodingDetector.decodeData(bomData)
        #expect(bomRes?.encodingName == "UTF-8")
        #expect(bomRes?.text == sample)

        // Plain UTF-8 with CRLF normalized
        let utf8CRLF = Data(sample.replacingOccurrences(of: "\n", with: "\r\n").utf8)
        let utf8Res = TextEncodingDetector.decodeData(utf8CRLF)
        #expect(utf8Res?.encodingName == "UTF-8")
        #expect(utf8Res?.text == sample)

        // UTF-16 LE with BOM
        var utf16Data = Data([0xFF, 0xFE])
        utf16Data.append(sample.data(using: .utf16LittleEndian) ?? Data())
        let utf16Res = TextEncodingDetector.decodeData(utf16Data)
        #expect(utf16Res?.encodingName == "UTF-16")
        #expect(utf16Res?.text == sample)

        // GB18030
        let gbEnc = String.Encoding(
            rawValue: CFStringConvertEncodingToNSStringEncoding(
                CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
            )
        )
        if let gbData = sample.data(using: gbEnc) {
            let gbRes = TextEncodingDetector.decodeData(gbData)
            #expect(gbRes?.encodingName == "GB18030")
            #expect(gbRes?.text == sample)
        } else {
            Issue.record("Failed to encode test sample as GB18030")
        }
    }

    @Test("PlainTextBookStructurer accurately detects chapters while rejecting narrative trap lines")
    func chapterDetectionAndTrapFiltering() {
        let raw = """
        第一章 赴任与窃贼

        到江户的第一日，米格的钱袋就丢了。

        第二章 雨夜

        　　屋里干净得看不出空了两年。

        第三章 柴

        第一回，米格以为是邻家哪位婶子见他一个人过日子，搭了把手，还特地去道了谢。

        第二天他真买了一包饴糖回来。米格捏着那块糖，眼睛一亮，病像是好了大半。
        """

        let result = PlainTextBookStructurer.structureToMarkdown(rawText: raw)
        #expect(result.analysis.hasVolumes == false)
        #expect(result.analysis.detectedLanguage == "zh-CN")
        #expect(result.analysis.chapters.map(\.title) == ["第一章 赴任与窃贼", "第二章 雨夜", "第三章 柴"])
        #expect(result.markdown.contains("# 第一章 赴任与窃贼"))
        #expect(result.markdown.contains("# 第二章 雨夜"))
        #expect(result.markdown.contains("# 第三章 柴"))
        #expect(!result.markdown.contains("# 第一回"))
        #expect(!result.markdown.contains("# 第二天"))
        // Leading full-width space stripped so EPUB CSS text-indent: 2em does not double indent.
        #expect(!result.markdown.contains("\u{3000}屋里"))
        #expect(result.markdown.contains("\n\n屋里干净得看不出空了两年。"))

        // Exclusion support
        let secondLineID = result.analysis.chapters[1].id
        let excluded = PlainTextBookStructurer.structureToMarkdown(rawText: raw, excludedLineIndices: [secondLineID])
        #expect(excluded.markdown.contains("# 第一章 赴任与窃贼"))
        #expect(!excluded.markdown.contains("# 第二章 雨夜"))
    }

    @Test("Volume + chapter hierarchy promotes volumes to H1 and chapters to H2")
    func volumeHierarchy() {
        let raw = """
        第一卷 江户初行

        第一章 赴任与窃贼

        正文第一段。

        第二章 雨夜

        正文第二段。

        第二卷 深冬

        第三章 雪落之前

        正文第三段。
        """
        let res = PlainTextBookStructurer.structureToMarkdown(rawText: raw)
        #expect(res.analysis.hasVolumes == true)
        #expect(res.markdown.contains("# 第一卷 江户初行"))
        #expect(res.markdown.contains("## 第一章 赴任与窃贼"))
        #expect(res.markdown.contains("# 第二卷 深冬"))
        #expect(res.markdown.contains("## 第三章 雪落之前"))
    }

    @Test("Filename metadata, YAML frontmatter, and CJK text stats")
    func metadataAndStats() {
        let copyURL = URL(fileURLWithPath: "/tmp/雪落之前 (2).txt")
        let m1 = PlainTextBookStructurer.extractFilenameMetadata(from: copyURL)
        #expect(m1.title == "雪落之前")
        #expect(m1.author == nil)

        let authorURL = URL(fileURLWithPath: "/tmp/《雪落之前》作者：木木 (3).txt")
        let m2 = PlainTextBookStructurer.extractFilenameMetadata(from: authorURL)
        #expect(m2.title == "雪落之前")
        #expect(m2.author == "木木")

        let md = """
        ---
        title: "示例书名"
        author: '测试作者'
        lang: zh-TW
        ---

        # 序章

        這是一段繁體中文正文。
        """
        let fm = PlainTextBookStructurer.parseYAMLFrontmatter(md)
        #expect(fm.title == "示例书名")
        #expect(fm.author == "测试作者")
        #expect(fm.lang == "zh-TW")
        #expect(fm.body.contains("# 序章"))

        let tenK = String(repeating: "雪", count: 10_000)
        let stats = PlainTextBookStructurer.analyzeTextStats(tenK)
        #expect(stats.cjkChars == 10_000)
        #expect(stats.isMostlyCJK == true)
    }

    @Test("buildEPUBCSS respects reader themes and supports indent and vertical writing toggles")
    func epubCSSThemeRespect() {
        var opt = DocumentConversionOptions()
        opt.outputFormat = .epub
        opt.epubFirstLineIndent = true
        opt.epubVerticalWriting = false

        let css = DocumentConverterService.buildEPUBCSS(options: opt, language: "zh-CN")
        #expect(!css.contains("background: #ffffff"))
        #expect(!css.contains("color: #1c1c1e"))
        #expect(!css.contains("size: A4"))
        #expect(!css.contains("font-size: 11pt"))
        #expect(css.contains("text-indent: 2em"))
        #expect(!css.contains("vertical-rl"))

        opt.epubVerticalWriting = true
        let verticalCSS = DocumentConverterService.buildEPUBCSS(options: opt, language: "zh-TW")
        #expect(verticalCSS.contains("writing-mode: vertical-rl"))

        opt.epubFirstLineIndent = false
        let enCSS = DocumentConverterService.buildEPUBCSS(options: opt, language: "en-US")
        #expect(enCSS.contains("text-indent: 0"))
    }

    @Test("evaluatePolishFidelity accepts formatting fixes and rejects Hy-MT paraphrase rewrites")
    func polishFidelityGuard() {
        let orig = "到江户的第一日，米格的钱袋就丢了。彼时官道上人挤着人，挑夫的汗味混着马粪味。他正侧身让一队货担过去，袖口忽然一沉，又一轻。"
        let formatted = "# 第一章\n\n到江户的第一日，米格的钱袋就丢了。\n\n彼时官道上人挤着人，挑夫的汗味混着马粪味。他正侧身让一队货担过去，袖口忽然一沉，又一轻。"
        let rewrite = "到达江户的第一天，米格的钱袋就丢失了。当时，官道上人潮涌动，挑夫的汗水与马粪的气味混在一起。他试图让一队货物通过，突然，他的袖口变得沉重，又轻飘飘的。"

        let good = PlainTextBookStructurer.evaluatePolishFidelity(original: orig, polished: formatted)
        #expect(good.accepted == true)

        let bad = PlainTextBookStructurer.evaluatePolishFidelity(original: orig, polished: rewrite)
        #expect(bad.accepted == false)
        #expect(bad.reason == "content_rewrite" || bad.reason == "length_drift")
    }

    @Test("resolvePolishBackend blocks specialist MT models and permits general LLMs or BYOK API")
    @MainActor
    func polishBackendGating() {
        let suiteName = "picktype.polish.gate.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        settings.translationEngine = .localMLX
        settings.selectedTranslationModel = "mlx-community/HY-MT2-1.8B-4bit"
        settings.selectedProofreadModel = ""

        #expect(DocumentMarkdownPipeline.isSpecialistTranslationModel("mlx-community/HY-MT1.5-1.8B-4bit") == true)
        #expect(DocumentMarkdownPipeline.isSpecialistTranslationModel("mlx-community/HY-MT2-1.8B-4bit") == true)
        #expect(DocumentMarkdownPipeline.isSpecialistTranslationModel("mlx-community/Qwen3-4B-4bit") == false)

        if case .unavailableSpecialistOnly = DocumentMarkdownPipeline.resolvePolishBackend(settings: settings, isLite: false, hasAPIKey: false) {
            // expected
        } else {
            Issue.record("Expected unavailableSpecialistOnly for Hy-MT2 without API key")
        }

        settings.selectedProofreadModel = "mlx-community/Qwen3-4B-4bit"
        if case .localGeneralLLM(let model) = DocumentMarkdownPipeline.resolvePolishBackend(settings: settings, isLite: false, hasAPIKey: false) {
            #expect(model == "mlx-community/Qwen3-4B-4bit")
        } else {
            Issue.record("Expected localGeneralLLM for Qwen3")
        }

        #expect(DocumentMarkdownPipeline.resolvePolishBackend(settings: settings, isLite: true, hasAPIKey: false) == .unavailableNoAPIKey)
        if case .byokAPI = DocumentMarkdownPipeline.resolvePolishBackend(settings: settings, isLite: true, hasAPIKey: true) {
            // expected
        } else {
            Issue.record("Expected byokAPI for Lite with API key")
        }
    }

    @Test("End-to-end TXT to EPUB3 splits chapters, sets real title/lang, uses theme-safe CSS, and compresses cover")
    @MainActor
    func endToEndTXTToEPUB3() async throws {
        guard LocalModelScanner.findExecutable("pandoc") != nil else { return }

        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("picktype_epub_e2e_\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }

        let novelURL = dir.appendingPathComponent("雪落之前 (2).txt")
        let chapters = (1...5).map { idx in
            "第\(idx)章 章节标题\(idx)\n\n　　这是第\(idx)章的正文内容，到江户的第一日，风雪落在屋檐上。"
        }.joined(separator: "\n\n")
        try (chapters + "\n\n第一回，米格以为是邻家婶子帮忙，绝不能拆成单独一章。").write(to: novelURL, atomically: true, encoding: .utf8)

        // Create a large 2400x3200 PNG cover
        let coverURL = dir.appendingPathComponent("cover_big.png")
        try Self.writeSolidPNG(to: coverURL, width: 2400, height: 3200)

        let suiteName = "picktype.epub.e2e.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let service = DocumentConverterService(defaults: defaults)
        service.addInputs([novelURL])

        var opt = DocumentConversionOptions()
        opt.outputFormat = .epub
        opt.includeTOC = true
        opt.epubCoverPath = coverURL.path
        opt.epubAutoDetectChapters = true
        opt.epubFirstLineIndent = true
        opt.epubOptimizeCover = true
        opt.outputDirectory = dir.path

        service.startConversion(options: opt, context: nil, lang: .zhHans, playSound: false)
        // Wait for async conversion task to finish
        for _ in 0..<100 {
            if !service.isRunning { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        guard let item = service.items.first,
              case .completed(let outEPUB, _, _, _) = item.status else {
            Issue.record("Expected completed EPUB conversion, got: \(String(describing: service.items.first?.status))")
            return
        }

        // Extract and inspect EPUB package
        let unpackDir = dir.appendingPathComponent("unpacked", isDirectory: true)
        try fm.createDirectory(at: unpackDir, withIntermediateDirectories: true)
        let unzip = Process()
        unzip.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        unzip.arguments = ["-q", outEPUB.path, "-d", unpackDir.path]
        try unzip.run()
        unzip.waitUntilExit()
        #expect(unzip.terminationStatus == 0)

        let opf = try String(contentsOf: unpackDir.appendingPathComponent("EPUB/content.opf"), encoding: .utf8)
        #expect(opf.contains("<dc:title id=\"epub-title-1\">雪落之前</dc:title>") || opf.contains(">雪落之前</dc:title>"))
        #expect(!opf.lowercased().contains("processed"))
        #expect(opf.contains("<dc:language>zh-CN</dc:language>"))

        let nav = try String(contentsOf: unpackDir.appendingPathComponent("EPUB/nav.xhtml"), encoding: .utf8)
        for idx in 1...5 {
            #expect(nav.contains("第\(idx)章 章节标题\(idx)"))
        }
        #expect(!nav.contains("第一回，米格"))

        let textFiles = try fm.contentsOfDirectory(at: unpackDir.appendingPathComponent("EPUB/text"), includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("ch") && $0.pathExtension == "xhtml" }
        #expect(textFiles.count >= 5)

        let cssFiles = try fm.contentsOfDirectory(at: unpackDir.appendingPathComponent("EPUB/styles"), includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "css" }
        let cssContent = try cssFiles.map { try String(contentsOf: $0, encoding: .utf8) }.joined(separator: "\n")
        #expect(!cssContent.contains("background: #ffffff"))
        #expect(cssContent.contains("text-indent: 2em"))

        // Verify cover image was resized down to <= 1600px long edge
        let mediaDir = unpackDir.appendingPathComponent("EPUB/media")
        let mediaFiles = (try? fm.contentsOfDirectory(at: mediaDir, includingPropertiesForKeys: nil)) ?? []
        #expect(!mediaFiles.isEmpty)
        if let coverOut = mediaFiles.first,
           let src = CGImageSourceCreateWithURL(coverOut as CFURL, nil),
           let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] {
            let w = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
            let h = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
            #expect(max(w, h) <= 1600)
        }
    }

    private static func writeSolidPNG(to url: URL, width: Int, height: Int) throws {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw DocumentConverterError.fileWriteFailed("Unable to allocate CGContext")
        }
        ctx.setFillColor(CGColor(red: 0.2, green: 0.35, blue: 0.65, alpha: 1.0))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        guard let img = ctx.makeImage(),
              let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw DocumentConverterError.fileWriteFailed("Unable to encode PNG")
        }
        CGImageDestinationAddImage(dest, img, nil)
        guard CGImageDestinationFinalize(dest) else {
            throw DocumentConverterError.fileWriteFailed("Unable to finalize PNG")
        }
    }
}
