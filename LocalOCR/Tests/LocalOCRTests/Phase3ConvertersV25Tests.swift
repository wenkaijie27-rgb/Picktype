import AppKit
import CoreGraphics
import CoreText
import Foundation
import PDFKit
import Testing
@testable import LocalOCRCore

@Suite("v2.5.0 Phase 3 · Encoding, Full-Format EPUB Chapters, Doc Pipeline & Media P0/P1 Fixes")
struct Phase3ConvertersV25Tests {
    // MARK: - 1. TextEncodingDetector

    @Test("TextEncodingDetector accurately identifies Big5, Shift-JIS, BOM-less UTF-16 LE, and GB18030")
    func encodingScoring() {
        // Big5 Traditional Chinese
        let tradSample = "第一章 赴任與竊賊\n\n到江戶的第一日，這是一個關於書籍、學習、經濟與國家發展的故事。"
        let big5Enc = String.Encoding(
            rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.big5.rawValue))
        )
        if let big5Data = tradSample.data(using: big5Enc) {
            let res = TextEncodingDetector.decodeData(big5Data)
            #expect(res?.encodingName == "Big5")
            #expect(res?.text == tradSample)
        } else {
            Issue.record("Failed to encode Big5 test sample")
        }

        // Shift-JIS Japanese
        let jaSample = "第一章 江戸の夜\n\n雨の降る静かな夜でした。彼は歩いて駅へ向かいました。"
        if let sjisData = jaSample.data(using: .shiftJIS) {
            let res = TextEncodingDetector.decodeData(sjisData)
            #expect(res?.encodingName == "Shift-JIS")
            #expect(res?.text == jaSample)
        } else {
            Issue.record("Failed to encode Shift-JIS test sample")
        }

        // BOM-less UTF-16 LE
        let asciiAndCJK = "Chapter One\nHello world from Picktype!\n"
        if let utf16Data = asciiAndCJK.data(using: .utf16LittleEndian) {
            #expect(utf16Data.prefix(2) != Data([0xFF, 0xFE]))
            let res = TextEncodingDetector.decodeData(utf16Data)
            #expect(res?.encodingName == "UTF-16")
            #expect(res?.text == asciiAndCJK)
        } else {
            Issue.record("Failed to encode UTF-16LE test sample")
        }

        // Simplified GB18030
        let simpSample = "第一章 赴任与窃贼\n\n这是一个关于书籍、学习、经济与国家发展的故事，他们说这很难。"
        let gbEnc = String.Encoding(
            rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
        )
        if let gbData = simpSample.data(using: gbEnc) {
            let res = TextEncodingDetector.decodeData(gbData)
            #expect(res?.encodingName == "GB18030")
            #expect(res?.text == simpSample)
        } else {
            Issue.record("Failed to encode GB18030 test sample")
        }
    }

    // MARK: - 2. Expanded Chapter Detection, Indentation & Markdown Escaping

    @Test("Expanded chapter rules detect compact ZH, bracketed, full-width digits, English words, and numbered fallback")
    func expandedChapterRules() {
        let novel = """
        卷一 初入江户

        第一章赴任

        正文第一段。

        【第二章】雨夜

        正文第二段。

        第３章（上）

        正文第三段。

        第一章、初见

        正文第四段。

        番外一 归途

        正文第五段。

        大结局

        第一回他说自己什么也不知道。
        """
        let res = PlainTextBookStructurer.analyzeChapters(rawText: novel, rulePreset: .auto)
        let titles = res.chapters.map(\.title)
        #expect(res.hasVolumes == true)
        #expect(titles.contains("卷一 初入江户"))
        #expect(titles.contains("第一章赴任"))
        #expect(titles.contains("【第二章】雨夜"))
        #expect(titles.contains("第３章（上）"))
        #expect(titles.contains("第一章、初见"))
        #expect(titles.contains("番外一 归途"))
        #expect(titles.contains("大结局"))
        #expect(!titles.contains { $0.contains("第一回他说") })

        // English spelled-out chapters
        let enBook = """
        Chapter One: Departure

        Morning fog covered the harbor.

        Chapter Two - The Crossing

        Waves broke gently against the bow.
        """
        let enRes = PlainTextBookStructurer.analyzeChapters(rawText: enBook, rulePreset: .auto)
        #expect(enRes.chapters.map(\.title) == ["Chapter One: Departure", "Chapter Two - The Crossing"])

        // .auto numbered fallback
        let numbered = """
        一、初见

        那是冬日清晨。

        二、再会

        雪已经停了。
        """
        let numRes = PlainTextBookStructurer.analyzeChapters(rawText: numbered, rulePreset: .auto)
        #expect(numRes.chapters.map(\.title) == ["一、初见", "二、再会"])
    }

    @Test("Indented Chinese paragraphs do not glue in blankLine mode and TXT metacharacters escape cleanly")
    func paragraphBreakAndEscaping() {
        let raw = """
        第一章 测试

        \u{3000}\u{3000}这是第一段比较长的中文内容，为了验证在空行分段模式下即使前一行超过四十五个字符只要结尾是句号且下一行缩进也不会被粘连在一起。
        \u{3000}\u{3000}这是第二段独立的中文内容，包含价格 $5 与 $10，还有 --- 分隔符和 <角色> 标签以及 ~波浪号~。
        """
        let res = PlainTextBookStructurer.structureToMarkdown(rawText: raw, paragraphMode: .blankLine)
        // Must split into heading + paragraph 1 + paragraph 2 (3 blocks separated by \n\n)
        let blocks = res.markdown.components(separatedBy: "\n\n")
        #expect(blocks.count == 3)
        #expect(blocks[2].contains("\\$5"))
        #expect(blocks[2].contains("\\<角色\\>"))
        #expect(blocks[2].contains("\\~波浪号\\~"))

        let dashOnly = PlainTextBookStructurer.escapePlainTextForMarkdown("---")
        #expect(dashOnly == "\\---")
    }

    @Test("TXT with ---, $...$, and <tag> converts cleanly to EPUB3 via Pandoc without dropping text")
    @MainActor
    func txtWithMarkdownTrapsToEPUB() async throws {
        guard LocalModelScanner.findExecutable("pandoc") != nil else { return }

        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("picktype_epub_escape_\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }

        let txtURL = dir.appendingPathComponent("traps.txt")
        let content = """
        第一章 起点

        ---

        价格从 $5 涨到了 $10，而且 <主角> 没有退缩。

        第二章 终点

        故事顺利结束。
        """
        try content.write(to: txtURL, atomically: true, encoding: .utf8)

        let defaults = UserDefaults(suiteName: "picktype.p3.escape.\(UUID().uuidString)")!
        let service = DocumentConverterService(defaults: defaults)
        service.addInputs([txtURL])

        var opt = DocumentConversionOptions()
        opt.outputFormat = .epub
        opt.epubAutoDetectChapters = true
        opt.includeTOC = true
        opt.outputDirectory = dir.path

        service.startConversion(options: opt, context: nil, lang: .zhHans, playSound: false)
        for _ in 0..<100 {
            if !service.isRunning { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        guard let item = service.items.first, case .completed(let outEPUB, _, _, _) = item.status else {
            Issue.record("Expected EPUB success, got: \(String(describing: service.items.first?.status))")
            return
        }

        let unpack = dir.appendingPathComponent("u", isDirectory: true)
        try fm.createDirectory(at: unpack, withIntermediateDirectories: true)
        try runSync("/usr/bin/unzip", ["-q", outEPUB.path, "-d", unpack.path])
        let textDir = unpack.appendingPathComponent("EPUB/text")
        let xhtml = try fm.contentsOfDirectory(at: textDir, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "xhtml" }
            .map { try String(contentsOf: $0, encoding: .utf8) }
            .joined(separator: "\n")
        #expect(xhtml.contains("$5"))
        #expect(xhtml.contains("$10"))
        #expect(xhtml.contains("&lt;主角&gt;"))
        #expect(xhtml.contains("故事顺利结束"))
    }

    // MARK: - 3. Full-Format EPUB Chapters (DOCX / MD with code fences / Vertical RTL)

    @Test("Markdown code fences ignored and ##-only docs get split-level=2; DOCX bold chapters split into EPUB3")
    @MainActor
    func fullFormatEPUBChapters() async throws {
        // Markdown with fake heading inside code fence and only H2 real headings
        let md = """
        ```bash
        # not a chapter
        echo hi
        ```

        ## 第一章 启程

        正文甲。

        ## 第二章 抵达

        正文乙。
        """
        let promoted = PlainTextBookStructurer.promoteMarkdownHeadingsIfNeeded(md)
        #expect(promoted.chapterCount == 2)
        #expect(promoted.splitLevel == 2)

        guard let pandoc = LocalModelScanner.findExecutable("pandoc") else { return }

        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("picktype_epub_formats_\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }

        // Build DOCX with bold paragraphs (no Word Heading styles)
        let seedMD = dir.appendingPathComponent("seed.md")
        try "**第一章 初见**\n\n那是春天的故事。\n\n**第二章 离别**\n\n车站响起了汽笛声。\n".write(to: seedMD, atomically: true, encoding: .utf8)
        let docxURL = dir.appendingPathComponent("bold_book.docx")
        try runSync(pandoc, [seedMD.path, "-o", docxURL.path])

        let defaults = UserDefaults(suiteName: "picktype.p3.docx.\(UUID().uuidString)")!
        let service = DocumentConverterService(defaults: defaults)
        service.addInputs([docxURL])

        var opt = DocumentConversionOptions()
        opt.outputFormat = .epub
        opt.epubAutoDetectChapters = true
        opt.epubVerticalWriting = true
        opt.includeTOC = true
        opt.outputDirectory = dir.path

        service.startConversion(options: opt, context: nil, lang: .zhHans, playSound: false)
        for _ in 0..<100 {
            if !service.isRunning { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        guard let item = service.items.first, case .completed(let outEPUB, _, _, _) = item.status else {
            Issue.record("Expected DOCX->EPUB success, got: \(String(describing: service.items.first?.status))")
            return
        }

        let unpack = dir.appendingPathComponent("u_docx", isDirectory: true)
        try fm.createDirectory(at: unpack, withIntermediateDirectories: true)
        try runSync("/usr/bin/unzip", ["-q", outEPUB.path, "-d", unpack.path])
        let nav = try String(contentsOf: unpack.appendingPathComponent("EPUB/nav.xhtml"), encoding: .utf8)
        #expect(nav.contains("第一章 初见"))
        #expect(nav.contains("第二章 离别"))

        let opf = try String(contentsOf: unpack.appendingPathComponent("EPUB/content.opf"), encoding: .utf8)
        #expect(opf.contains("page-progression-direction=\"rtl\""))

        // Build Pandoc args check for vertical RTL flag
        let vArgs = DocumentConverterService.buildPandocArguments(inputURL: seedMD, outputURL: outEPUB, options: opt)
        #expect(vArgs.contains("page-progression-direction=rtl"))
    }

    // MARK: - 4. Document Pipeline Hardening

    @Test("Polish fidelity protects headings; fallback HTML handles images; tables/images skipped in translation; resolvePlan edge cases")
    func documentPipelineHardening() throws {
        // Heading loss rejected
        let orig = "# 第一章\n\n正文内容非常完整。\n\n# 第二章\n\n第二章正文。"
        let dropped = "第一章\n\n正文内容非常完整。\n\n第二章\n\n第二章正文。"
        let f = PlainTextBookStructurer.evaluatePolishFidelity(original: orig, polished: dropped)
        #expect(f.accepted == false)
        #expect(f.reason == "headings_lost")

        // Image rendering in fallbackMarkdownToHTML
        let html = DocumentConverterService.fallbackMarkdownToHTML("![封面](cover.png) 与 [链接](https://example.com)", title: "T")
        #expect(html.contains("<img src=\"cover.png\" alt=\"封面\">"))
        #expect(html.contains("<a href=\"https://example.com\">链接</a>"))

        // Tables & standalone images skipped in splitTranslatableBlocks + blank line before bilingual quote
        let md = "![diagram](fig1.png)\n\n| A | B |\n|---|---|\n| 1 | 2 |\n\nHello world."
        let blocks = DocumentMarkdownPipeline.splitTranslatableBlocks(md)
        #expect(blocks.filter { $0.kind == .mediaOrTable }.count >= 4)
        let translatable = blocks.enumerated().filter { $0.element.isTranslatable }
        #expect(translatable.count == 1)
        let assembled = DocumentMarkdownPipeline.assembleTranslated(
            blocks: blocks,
            translations: [translatable[0].offset: "你好世界。"],
            mode: .bilingual
        )
        #expect(assembled.contains("Hello world.\n\n> 你好世界。"))

        // resolvePlan edge cases
        var epubOpt = DocumentConversionOptions()
        epubOpt.outputFormat = .epub
        if case .failure(.pandocRequired) = DocumentConverterService.resolvePlan(inputExtension: "pdf", options: epubOpt, hasPandoc: false, hasTypst: false) {
            // expected early fail
        } else {
            Issue.record("Expected early pandocRequired for pdf -> epub without Pandoc")
        }

        var mdOpt = DocumentConversionOptions()
        mdOpt.outputFormat = .md
        let mdPlan = try DocumentConverterService.resolvePlan(inputExtension: "md", options: mdOpt, hasPandoc: false, hasTypst: false).get()
        #expect(mdPlan.route == .nativeMarkdown)
    }

    @Test("extractPDFTextWithPDFKit merges wrapped lines inside the same page")
    func pdfKitIntraPageLineMerge() {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("picktype_pdfkit_wrap_\(UUID().uuidString)", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }

        let pdfURL = dir.appendingPathComponent("wrapped.pdf")
        var mediaBox = CGRect(x: 0, y: 0, width: 595, height: 842)
        guard let ctx = CGContext(pdfURL as CFURL, mediaBox: &mediaBox, nil) else {
            Issue.record("Failed to create PDF context")
            return
        }
        let font = NSFont.systemFont(ofSize: 12)
        ctx.beginPDFPage(nil)
        drawLine("This is a continuous English sentence that wraps across lines comput-", at: CGPoint(x: 50, y: 700), font: font, in: ctx)
        drawLine("er systems cleanly without breaking the paragraph apart.", at: CGPoint(x: 50, y: 682), font: font, in: ctx)
        ctx.endPDFPage()
        ctx.closePDF()

        let res = DocumentMarkdownPipeline.extractPDFTextWithPDFKit(at: pdfURL)
        #expect(res.markdown.contains("computer systems cleanly"))
    }

    // MARK: - 5. Media Converter P0/P1 Fixes

    @Test("MediaConverterService handles displaymatrix rotation, mixed subtitles, VT CBR, Opus SR clamp, and reserved paths")
    func mediaConverterArgAndSafetyChecks() {
        let encs: Set<String> = ["h264_videotoolbox", "hevc_videotoolbox", "aac_at", "libopus"]

        // displaymatrix -90° on 1920x1080 raw frame -> effective portrait 1080x1920 -> scale=720:-2
        let dispJSON = """
        {
          "format": {"format_name": "mov,mp4", "duration": "10.0", "size": "1000"},
          "streams": [
            {"codec_type": "video", "codec_name": "hevc", "width": 1920, "height": 1080, "side_data_list": [{"rotation": -90}]},
            {"codec_type": "subtitle", "codec_name": "hdmv_pgs_subtitle"},
            {"codec_type": "subtitle", "codec_name": "subrip"}
          ]
        }
        """
        let probe = MediaConverterService.parseProbeJSON(Data(dispJSON.utf8), fileSizeBytes: 1)!
        #expect(probe.rotationDegrees == -90)
        #expect(probe.textSubtitleStreamIndices == [1])
        let eff = MediaConverterService.effectiveDisplaySize(probe: probe, extraRotation: .none)
        #expect(eff?.w == 1080 && eff?.h == 1920)

        var opt = MediaConversionOptions()
        opt.container = .mp4
        opt.videoEncoder = .autoHardware
        opt.qualityMode = .cbr
        opt.resolution = .p720
        opt.subtitleStrategy = .preserve
        let args = MediaConverterService.buildFFmpegArguments(
            inputURL: URL(fileURLWithPath: "/tmp/in.mkv"),
            outputURL: URL(fileURLWithPath: "/tmp/out.mp4"),
            options: opt,
            probe: probe,
            availableEncoders: encs
        )
        let joined = args.joined(separator: " ")
        #expect(joined.contains("scale=720:-2"))
        #expect(joined.contains("-constant_bit_rate 1"))
        #expect(joined.contains("-map 0:s:1"))
        #expect(!joined.contains("-map 0:s?"))

        // Opus 44.1 kHz clamps to 48 kHz
        var opusOpt = MediaConversionOptions()
        opusOpt.container = .opus
        opusOpt.audioCodec = .opus
        opusOpt.audioSampleRate = 44100
        let opusArgs = MediaConverterService.buildFFmpegArguments(
            inputURL: URL(fileURLWithPath: "/tmp/a.wav"),
            outputURL: URL(fileURLWithPath: "/tmp/a.opus"),
            options: opusOpt,
            probe: nil,
            availableEncoders: encs
        )
        #expect(opusArgs.contains("-ar") && opusArgs.contains("48000"))

        // Preflight warnings for audio-only -> GIF & missing libwebp
        let audioOnlyProbe = MediaProbeInfo(durationSeconds: 10, fileSizeBytes: 1000, containerName: "mp3", audioCodec: "mp3")
        let audioItem = MediaConversionItem(inputURL: URL(fileURLWithPath: "/tmp/song.mp3"), probe: audioOnlyProbe)
        var gifOpt = MediaConversionOptions()
        gifOpt.container = .gif
        let audioGifWarnings = MediaConverterService.preflightWarnings(items: [audioItem], options: gifOpt, lang: .zhHans)
        #expect(audioGifWarnings.contains { $0.contains("纯音频") })

        var webpOpt = MediaConversionOptions()
        webpOpt.container = .webp
        let webpWarnings = MediaConverterService.preflightWarnings(items: [], options: webpOpt, lang: .zhHans, availableEncoders: ["libx264"])
        #expect(webpWarnings.contains { $0.contains("WebP") })

        // Concurrent resolveOutputURL respects reservedPaths
        var outOpt = MediaConversionOptions()
        outOpt.container = .mp4
        outOpt.outputDirectory = "/tmp/picktype_res_test_\(UUID().uuidString)"
        let first = MediaConverterService.resolveOutputURL(for: URL(fileURLWithPath: "/tmp/dirA/clip.mp4"), options: outOpt)
        let second = MediaConverterService.resolveOutputURL(
            for: URL(fileURLWithPath: "/tmp/dirB/clip.mp4"),
            options: outOpt,
            reservedPaths: [first.standardizedFileURL.path]
        )
        #expect(first.standardizedFileURL.path != second.standardizedFileURL.path)
        try? FileManager.default.removeItem(atPath: outOpt.outputDirectory)
    }

    @Test("Real FFmpeg smoke checks: loudnorm+aac_at, loudnorm+flac, libopus 44.1->48kHz, and odd dimensions")
    func realFFmpegP0Fixes() throws {
        guard let ffmpeg = LocalModelScanner.findExecutable("ffmpeg"),
              let ffprobe = LocalModelScanner.findExecutable("ffprobe") else { return }

        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("picktype_media_p3v25_\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }

        let wavURL = dir.appendingPathComponent("tone44k.wav")
        try runSync(ffmpeg, ["-hide_banner", "-y", "-f", "lavfi", "-i", "sine=frequency=440:sample_rate=44100:duration=1", wavURL.path])
        let audioProbe = MediaProbeInfo(durationSeconds: 1, fileSizeBytes: 88200, containerName: "wav", audioCodec: "pcm_s16le", audioSampleRate: 44100, audioChannels: 1)

        // 1. loudnorm + aac_at
        var aacOpt = MediaConversionOptions()
        aacOpt.container = .m4a
        aacOpt.audioCodec = .aac
        aacOpt.loudnessNormalize = true
        aacOpt.voiceDenoise = true
        let aacOut = dir.appendingPathComponent("out_ln.m4a")
        try runSync(ffmpeg, MediaConverterService.buildFFmpegArguments(inputURL: wavURL, outputURL: aacOut, options: aacOpt, probe: audioProbe, availableEncoders: ["aac_at"]))
        #expect((try fm.attributesOfItem(atPath: aacOut.path)[.size] as? Int ?? 0) > 1000)

        // 2. loudnorm + flac
        var flacOpt = MediaConversionOptions()
        flacOpt.container = .flac
        flacOpt.audioCodec = .flac
        flacOpt.loudnessNormalize = true
        let flacOut = dir.appendingPathComponent("out_ln.flac")
        try runSync(ffmpeg, MediaConverterService.buildFFmpegArguments(inputURL: wavURL, outputURL: flacOut, options: flacOpt, probe: audioProbe, availableEncoders: ["flac"]))
        #expect((try fm.attributesOfItem(atPath: flacOut.path)[.size] as? Int ?? 0) > 1000)

        // 3. libopus with 44.1 kHz requested -> clamped to 48 kHz
        var opusOpt = MediaConversionOptions()
        opusOpt.container = .opus
        opusOpt.audioCodec = .opus
        opusOpt.audioSampleRate = 44100
        let opusOut = dir.appendingPathComponent("out.opus")
        try runSync(ffmpeg, MediaConverterService.buildFFmpegArguments(inputURL: wavURL, outputURL: opusOut, options: opusOpt, probe: audioProbe, availableEncoders: ["libopus"]))
        #expect((try fm.attributesOfItem(atPath: opusOut.path)[.size] as? Int ?? 0) > 500)

        // 4. Odd video dimensions 361x640 -> libx264 even rounding (testsrc outputs rgb24, preserving exact odd width)
        let oddSrc = dir.appendingPathComponent("odd.mkv")
        try runSync(ffmpeg, [
            "-hide_banner", "-y",
            "-f", "lavfi", "-i", "testsrc=size=361x640:rate=24:duration=1",
            "-c:v", "ffv1", oddSrc.path
        ])
        let probeProc = Process()
        probeProc.executableURL = URL(fileURLWithPath: ffprobe)
        probeProc.arguments = ["-v", "quiet", "-print_format", "json", "-show_format", "-show_streams", oddSrc.path]
        let pOut = Pipe()
        probeProc.standardOutput = pOut
        probeProc.standardError = FileHandle.nullDevice
        try probeProc.run()
        let pData = pOut.fileHandleForReading.readDataToEndOfFile()
        probeProc.waitUntilExit()
        let oddProbe = MediaConverterService.parseProbeJSON(pData, fileSizeBytes: 1000)
        #expect(oddProbe?.width == 361)

        var oddOpt = MediaConversionOptions()
        oddOpt.container = .mp4
        oddOpt.videoEncoder = .cpuX264
        oddOpt.resolution = .original
        oddOpt.stripAudio = true
        let oddOut = dir.appendingPathComponent("odd_out.mp4")
        try runSync(ffmpeg, MediaConverterService.buildFFmpegArguments(inputURL: oddSrc, outputURL: oddOut, options: oddOpt, probe: oddProbe, availableEncoders: ["libx264"]))
        #expect((try fm.attributesOfItem(atPath: oddOut.path)[.size] as? Int ?? 0) > 1000)
    }

    private func drawLine(_ text: String, at point: CGPoint, font: NSFont, in ctx: CGContext) {
        let attr = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor.black])
        let line = CTLineCreateWithAttributedString(attr)
        ctx.saveGState()
        ctx.textMatrix = .identity
        ctx.textPosition = point
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }

    private func runSync(_ exe: String, _ args: [String]) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        let err = Pipe()
        p.standardOutput = FileHandle.nullDevice
        p.standardError = err
        try p.run()
        let errData = err.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        if p.terminationStatus != 0 {
            let msg = String(decoding: errData, as: UTF8.self)
            Issue.record("Command failed (\(p.terminationStatus)): \(msg.suffix(300))")
            throw NSError(domain: "phase3", code: Int(p.terminationStatus))
        }
    }
}
