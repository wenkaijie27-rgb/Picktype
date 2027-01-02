import AppKit
import CoreText
import Foundation
import Observation
import PDFKit
import WebKit

// MARK: - Output Formats & Options

public enum DocumentOutputFormat: String, CaseIterable, Identifiable, Codable, Sendable {
    case md
    case docx
    case epub
    case pdf
    case html
    case txt
    case rtf

    public var id: String { rawValue }
    public var fileExtension: String { rawValue }

    public var shortBadge: String {
        rawValue.uppercased()
    }

    public func localizedLabel(_ lang: AppLanguage) -> String {
        switch self {
        case .md: "Markdown (.md)"
        case .docx: "Word (.docx)"
        case .epub: "EPUB (.epub)"
        case .pdf: "PDF (.pdf)"
        case .html: L10n.t("网页 (.html)", "HTML (.html)", lang)
        case .txt: L10n.t("纯文本 (.txt)", "Plain Text (.txt)", lang)
        case .rtf: L10n.t("富文本 (.rtf)", "Rich Text (.rtf)", lang)
        }
    }

    public var supportsTOC: Bool {
        switch self {
        case .pdf, .html, .epub, .docx, .md: true
        case .txt, .rtf: false
        }
    }
}

public enum DocumentPDFEngine: String, CaseIterable, Identifiable, Codable, Sendable {
    case nativeWebKit
    case typst

    public var id: String { rawValue }

    public func localizedLabel(_ lang: AppLanguage) -> String {
        switch self {
        case .nativeWebKit: L10n.t("系统原生排版", "Native WebKit", lang)
        case .typst: L10n.t("Typst 排版引擎", "Typst", lang)
        }
    }
}

public enum DocumentStylePreset: String, CaseIterable, Identifiable, Codable, Sendable {
    case print
    case academic
    case notes

    public var id: String { rawValue }

    public func localizedLabel(_ lang: AppLanguage) -> String {
        switch self {
        case .print: L10n.t("印刷风", "Print", lang)
        case .academic: L10n.t("学术风", "Academic", lang)
        case .notes: L10n.t("笔记风", "Notes", lang)
        }
    }
}

public enum DocumentPaperSize: String, CaseIterable, Identifiable, Codable, Sendable {
    case a4
    case letter
    case mobile

    public var id: String { rawValue }

    public var sizeInPoints: CGSize {
        switch self {
        case .a4: CGSize(width: 595, height: 842)
        case .letter: CGSize(width: 612, height: 792)
        case .mobile: CGSize(width: 420, height: 746)
        }
    }

    public var cssPageSize: String {
        switch self {
        case .a4: "A4"
        case .letter: "letter"
        case .mobile: "148mm 263mm"
        }
    }

    public var typstPaperName: String {
        switch self {
        case .a4: "a4"
        case .letter: "us-letter"
        case .mobile: "a5"
        }
    }

    public func localizedLabel(_ lang: AppLanguage) -> String {
        switch self {
        case .a4: "A4"
        case .letter: "Letter"
        case .mobile: L10n.t("移动端", "Mobile", lang)
        }
    }
}

public enum DocumentLineSpacing: String, CaseIterable, Identifiable, Codable, Sendable {
    case compact
    case standard
    case relaxed

    public var id: String { rawValue }

    public var cssValue: String {
        switch self {
        case .compact: "1.45"
        case .standard: "1.68"
        case .relaxed: "1.92"
        }
    }

    public func localizedLabel(_ lang: AppLanguage) -> String {
        switch self {
        case .compact: L10n.t("紧凑", "Compact", lang)
        case .standard: L10n.t("标准", "Standard", lang)
        case .relaxed: L10n.t("舒展", "Relaxed", lang)
        }
    }
}

public struct DocumentConversionOptions: Codable, Equatable, Sendable {
    public var outputFormat: DocumentOutputFormat = .pdf
    public var pdfEngine: DocumentPDFEngine = .nativeWebKit
    public var stylePreset: DocumentStylePreset = .print
    public var paperSize: DocumentPaperSize = .a4
    public var fontSizePt: Int = 11
    public var marginMillimeters: Int = 20
    public var pdfIncludeHeaderFooter: Bool = true
    public var pdfGenerateBookmarks: Bool = true
    public var pdfLineSpacing: DocumentLineSpacing = .standard
    public var htmlExtractArticle: Bool = true
    public var cleanConvertedMarkdown: Bool = true
    public var includeTOC: Bool = false
    public var tocDepth: Int = 3
    public var extractMedia: Bool = true
    public var useGFM: Bool = true
    public var epubTitle: String = ""
    public var epubAuthor: String = ""
    public var epubCoverPath: String = ""
    public var epubAutoDetectChapters: Bool = true
    public var epubChapterRule: ChapterRulePreset = .auto
    public var epubCustomChapterRegex: String = ""
    public var epubParagraphMode: PlainTextParagraphMode = .auto
    public var epubFirstLineIndent: Bool = true
    public var epubOptimizeCover: Bool = true
    public var epubVerticalWriting: Bool = false
    public var epubLanguageOverride: String = ""
    public var epubExcludedChapterLines: [Int] = []
    public var epubExcludedChapterLinesByPath: [String: [Int]] = [:]
    public var outputDirectory: String = ""
    // Layer 3 Document Intelligence options
    public var parseFramework: DocumentParseFramework = .auto
    public var skipHeadersFooters: Bool = true
    public var pdfEmbedFullPagePhotoPlates: Bool = false
    public var pdfSaveRepairedSearchablePDF: Bool = false
    public var aiPolishLayout: Bool = false
    public var translateMode: DocumentTranslateMode = .off
    public var useCustomTargetLanguage: Bool = false
    public var targetLanguage: TranslationLanguage = .zhHans

    public init() {}

    public func excludedChapterLines(for fileURL: URL) -> Set<Int> {
        let key = fileURL.standardizedFileURL.path
        if let perFile = epubExcludedChapterLinesByPath[key] {
            return Set(perFile)
        }
        if epubExcludedChapterLinesByPath.isEmpty {
            return Set(epubExcludedChapterLines)
        }
        return []
    }

    public var usesStagedLayer3Pipeline: Bool {
        aiPolishLayout
            || translateMode != .off
            || parseFramework == .markitdown
            || parseFramework == .docling
            || parseFramework == .picktypeVLM
    }

    private enum CodingKeys: String, CodingKey {
        case outputFormat, pdfEngine, stylePreset, paperSize, fontSizePt, marginMillimeters
        case pdfIncludeHeaderFooter, pdfGenerateBookmarks, pdfLineSpacing, htmlExtractArticle, cleanConvertedMarkdown
        case includeTOC, tocDepth, extractMedia, useGFM, epubTitle, epubAuthor, epubCoverPath, outputDirectory
        case epubAutoDetectChapters, epubChapterRule, epubCustomChapterRegex, epubParagraphMode
        case epubFirstLineIndent, epubOptimizeCover, epubVerticalWriting, epubLanguageOverride, epubExcludedChapterLines, epubExcludedChapterLinesByPath
        case parseFramework, skipHeadersFooters, pdfEmbedFullPagePhotoPlates, pdfSaveRepairedSearchablePDF, aiPolishLayout, translateMode, useCustomTargetLanguage, targetLanguage
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        outputFormat = try c.decodeIfPresent(DocumentOutputFormat.self, forKey: .outputFormat) ?? .pdf
        pdfEngine = try c.decodeIfPresent(DocumentPDFEngine.self, forKey: .pdfEngine) ?? .nativeWebKit
        stylePreset = try c.decodeIfPresent(DocumentStylePreset.self, forKey: .stylePreset) ?? .print
        paperSize = try c.decodeIfPresent(DocumentPaperSize.self, forKey: .paperSize) ?? .a4
        fontSizePt = try c.decodeIfPresent(Int.self, forKey: .fontSizePt) ?? 11
        marginMillimeters = try c.decodeIfPresent(Int.self, forKey: .marginMillimeters) ?? 20
        pdfIncludeHeaderFooter = try c.decodeIfPresent(Bool.self, forKey: .pdfIncludeHeaderFooter) ?? true
        pdfGenerateBookmarks = try c.decodeIfPresent(Bool.self, forKey: .pdfGenerateBookmarks) ?? true
        pdfLineSpacing = try c.decodeIfPresent(DocumentLineSpacing.self, forKey: .pdfLineSpacing) ?? .standard
        htmlExtractArticle = try c.decodeIfPresent(Bool.self, forKey: .htmlExtractArticle) ?? true
        cleanConvertedMarkdown = try c.decodeIfPresent(Bool.self, forKey: .cleanConvertedMarkdown) ?? true
        includeTOC = try c.decodeIfPresent(Bool.self, forKey: .includeTOC) ?? false
        tocDepth = try c.decodeIfPresent(Int.self, forKey: .tocDepth) ?? 3
        extractMedia = try c.decodeIfPresent(Bool.self, forKey: .extractMedia) ?? true
        useGFM = try c.decodeIfPresent(Bool.self, forKey: .useGFM) ?? true
        epubTitle = try c.decodeIfPresent(String.self, forKey: .epubTitle) ?? ""
        epubAuthor = try c.decodeIfPresent(String.self, forKey: .epubAuthor) ?? ""
        epubCoverPath = try c.decodeIfPresent(String.self, forKey: .epubCoverPath) ?? ""
        epubAutoDetectChapters = try c.decodeIfPresent(Bool.self, forKey: .epubAutoDetectChapters) ?? true
        epubChapterRule = try c.decodeIfPresent(ChapterRulePreset.self, forKey: .epubChapterRule) ?? .auto
        epubCustomChapterRegex = try c.decodeIfPresent(String.self, forKey: .epubCustomChapterRegex) ?? ""
        epubParagraphMode = try c.decodeIfPresent(PlainTextParagraphMode.self, forKey: .epubParagraphMode) ?? .auto
        epubFirstLineIndent = try c.decodeIfPresent(Bool.self, forKey: .epubFirstLineIndent) ?? true
        epubOptimizeCover = try c.decodeIfPresent(Bool.self, forKey: .epubOptimizeCover) ?? true
        epubVerticalWriting = try c.decodeIfPresent(Bool.self, forKey: .epubVerticalWriting) ?? false
        epubLanguageOverride = try c.decodeIfPresent(String.self, forKey: .epubLanguageOverride) ?? ""
        epubExcludedChapterLines = try c.decodeIfPresent([Int].self, forKey: .epubExcludedChapterLines) ?? []
        epubExcludedChapterLinesByPath = try c.decodeIfPresent([String: [Int]].self, forKey: .epubExcludedChapterLinesByPath) ?? [:]
        outputDirectory = try c.decodeIfPresent(String.self, forKey: .outputDirectory) ?? ""
        parseFramework = try c.decodeIfPresent(DocumentParseFramework.self, forKey: .parseFramework) ?? .auto
        skipHeadersFooters = try c.decodeIfPresent(Bool.self, forKey: .skipHeadersFooters) ?? true
        pdfEmbedFullPagePhotoPlates = try c.decodeIfPresent(Bool.self, forKey: .pdfEmbedFullPagePhotoPlates) ?? false
        pdfSaveRepairedSearchablePDF = try c.decodeIfPresent(Bool.self, forKey: .pdfSaveRepairedSearchablePDF) ?? false
        aiPolishLayout = try c.decodeIfPresent(Bool.self, forKey: .aiPolishLayout) ?? false
        translateMode = try c.decodeIfPresent(DocumentTranslateMode.self, forKey: .translateMode) ?? .off
        useCustomTargetLanguage = try c.decodeIfPresent(Bool.self, forKey: .useCustomTargetLanguage) ?? false
        targetLanguage = try c.decodeIfPresent(TranslationLanguage.self, forKey: .targetLanguage) ?? .zhHans
    }
}

@MainActor
public struct DocumentConversionRuntimeContext {
    public let settings: AppSettings
    public let isLite: Bool
    public let mlxManager: MLXServerManager?
    public let lexiconStore: LexiconStore?
    public let translationService: TranslationService

    public init(
        settings: AppSettings,
        isLite: Bool,
        mlxManager: MLXServerManager? = nil,
        lexiconStore: LexiconStore? = nil,
        translationService: TranslationService = TranslationService()
    ) {
        self.settings = settings
        self.isLite = isLite
        self.mlxManager = mlxManager
        self.lexiconStore = lexiconStore
        self.translationService = translationService
    }
}

public struct DocumentConversionPreset: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let nameZh: String
    public let nameEn: String
    public let icon: String
    public let isBuiltIn: Bool
    public let options: DocumentConversionOptions

    public func localizedName(_ lang: AppLanguage) -> String {
        L10n.t(nameZh, nameEn, lang)
    }

    public static let builtIn: [DocumentConversionPreset] = {
        func make(
            _ id: String,
            zh: String,
            en: String,
            _ icon: String,
            configure: (inout DocumentConversionOptions) -> Void
        ) -> DocumentConversionPreset {
            var opt = DocumentConversionOptions()
            configure(&opt)
            return DocumentConversionPreset(id: id, nameZh: zh, nameEn: en, icon: icon, isBuiltIn: true, options: opt)
        }
        return [
            make("to-pdf-print", zh: "印刷排版 PDF", en: "Print PDF", "doc.richtext") {
                $0.outputFormat = .pdf
                $0.pdfEngine = .nativeWebKit
                $0.stylePreset = .print
                $0.paperSize = .a4
                $0.includeTOC = false
            },
            make("to-pdf-academic", zh: "学术排版 PDF", en: "Academic PDF", "book.closed") {
                $0.outputFormat = .pdf
                $0.pdfEngine = .nativeWebKit
                $0.stylePreset = .academic
                $0.paperSize = .a4
                $0.includeTOC = true
            },
            make("md-to-docx", zh: "转为 Word", en: "To Word (.docx)", "doc.text") {
                $0.outputFormat = .docx
            },
            make("doc-to-md", zh: "干净 Markdown", en: "Clean Markdown", "chevron.left.forwardslash.chevron.right") {
                $0.outputFormat = .md
                $0.useGFM = true
                $0.extractMedia = true
            },
            make("to-epub", zh: "EPUB 电子书", en: "EPUB eBook", "books.vertical") {
                $0.outputFormat = .epub
                $0.includeTOC = true
                $0.stylePreset = .print
            },
            make("to-html", zh: "独立网页", en: "Standalone HTML", "globe") {
                $0.outputFormat = .html
                $0.stylePreset = .print
            },
            make("pdf-to-md", zh: "PDF 转 Markdown", en: "PDF to Markdown", "doc.viewfinder") {
                $0.outputFormat = .md
                $0.parseFramework = .auto
                $0.skipHeadersFooters = true
                $0.useGFM = true
            },
            make("to-bilingual-epub", zh: "双语对照 EPUB", en: "Bilingual EPUB", "character.book.closed") {
                $0.outputFormat = .epub
                $0.translateMode = .bilingual
                $0.includeTOC = true
                $0.stylePreset = .print
            },
        ]
    }()
}

// MARK: - Routing, Probe & Errors

public enum DocumentRouteKind: String, Equatable, Sendable {
    case pandoc
    case textutil
    case textutilThenPandoc
    case nativeMarkdown
    case nativeMarkdownThenTextutil
    case webKitPDF
    case typstPDF
    case pdfKitText
    case picktypeVLM
    case markitdown
    case docling
    case aiPipeline

    public func badgeLabel(_ lang: AppLanguage) -> String {
        switch self {
        case .pandoc: "Pandoc"
        case .textutil: "textutil"
        case .textutilThenPandoc: "textutil → Pandoc"
        case .nativeMarkdown: L10n.t("内置解析", "Built-in", lang)
        case .nativeMarkdownThenTextutil: L10n.t("内置 → textutil", "Built-in → textutil", lang)
        case .webKitPDF: "WebKit PDF"
        case .typstPDF: "Typst PDF"
        case .pdfKitText: "PDFKit"
        case .picktypeVLM: L10n.t("视觉版面", "Vision Layout", lang)
        case .markitdown: "MarkItDown"
        case .docling: "Docling"
        case .aiPipeline: L10n.t("AI 转换管线", "AI Pipeline", lang)
        }
    }
}

public struct DocumentConversionPlan: Equatable, Sendable {
    public let route: DocumentRouteKind
    public let requiresPandoc: Bool
    public let requiresTypst: Bool

    public init(route: DocumentRouteKind, requiresPandoc: Bool, requiresTypst: Bool) {
        self.route = route
        self.requiresPandoc = requiresPandoc
        self.requiresTypst = requiresTypst
    }
}

public enum DocumentConverterError: LocalizedError, Equatable, Sendable {
    case pandocRequired(sourceExt: String, targetFormat: DocumentOutputFormat)
    case unsupportedInput(String)
    case toolMissing(String)
    case processFailed(tool: String, code: Int32, detail: String)
    case pdfRenderFailed(String)
    case aiStepFailed(String)
    case fileWriteFailed(String)
    case cancelled

    public var errorDescription: String? {
        localizedMessage(.zhHans)
    }

    public func localizedMessage(_ lang: AppLanguage) -> String {
        switch self {
        case .pandocRequired(let ext, let target):
            return L10n.t(
                "将 .\(ext) 转为 .\(target.fileExtension) 需要安装 Pandoc（运行 brew install pandoc）",
                "Converting .\(ext) to .\(target.fileExtension) requires Pandoc (run brew install pandoc)",
                lang
            )
        case .unsupportedInput(let ext):
            return L10n.t("不支持的文档格式：.\(ext)", "Unsupported document format: .\(ext)", lang)
        case .toolMissing(let tool):
            return L10n.t("未找到工具：\(tool)", "Tool not found: \(tool)", lang)
        case .processFailed(let tool, let code, let detail):
            let short = detail.trimmingCharacters(in: .whitespacesAndNewlines)
            if short.isEmpty {
                return L10n.t("\(tool) 执行失败（退出码 \(code)）", "\(tool) failed (exit \(code))", lang)
            }
            return L10n.t("\(tool) 失败（\(code)）：\(short)", "\(tool) failed (\(code)): \(short)", lang)
        case .pdfRenderFailed(let reason):
            return L10n.t("PDF 排版渲染失败：\(reason)", "PDF rendering failed: \(reason)", lang)
        case .aiStepFailed(let reason):
            return L10n.t("AI 处理失败：\(reason)", "AI processing failed: \(reason)", lang)
        case .fileWriteFailed(let reason):
            return L10n.t("写入文件失败：\(reason)", "Failed to write file: \(reason)", lang)
        case .cancelled:
            return L10n.t("已取消", "Cancelled", lang)
        }
    }
}

public struct DocumentProbeInfo: Equatable, Sendable {
    public var fileSizeBytes: Int64
    public var sourceExtension: String
    public var estimatedWordCount: Int?
    public var isPackageBundle: Bool
    public var cjkCharCount: Int = 0
    public var latinWordCount: Int = 0
    public var detectedEncoding: String? = nil
    public var estimatedChapterCount: Int? = nil

    public init(
        fileSizeBytes: Int64,
        sourceExtension: String,
        estimatedWordCount: Int? = nil,
        isPackageBundle: Bool = false,
        cjkCharCount: Int = 0,
        latinWordCount: Int = 0,
        detectedEncoding: String? = nil,
        estimatedChapterCount: Int? = nil
    ) {
        self.fileSizeBytes = fileSizeBytes
        self.sourceExtension = sourceExtension
        self.estimatedWordCount = estimatedWordCount
        self.isPackageBundle = isPackageBundle
        self.cjkCharCount = cjkCharCount
        self.latinWordCount = latinWordCount
        self.detectedEncoding = detectedEncoding
        self.estimatedChapterCount = estimatedChapterCount
    }

    public var formattedSize: String {
        if fileSizeBytes > 0 && fileSizeBytes < 1024 {
            return "\(fileSizeBytes) B"
        }
        return MediaProbeInfo.formatBytes(fileSizeBytes)
    }

    public var formattedSummary: String {
        localizedSummary(.zhHans)
    }

    public func localizedSummary(_ lang: AppLanguage) -> String {
        var parts: [String] = [sourceExtension.uppercased(), formattedSize]
        if cjkCharCount > latinWordCount * 2 && cjkCharCount > 0 {
            if cjkCharCount >= 10_000 {
                parts.append(L10n.t(
                    String(format: "%.1f 万字", Double(cjkCharCount) / 10_000.0),
                    String(format: "%.1fk chars", Double(cjkCharCount) / 1_000.0),
                    lang
                ))
            } else {
                parts.append(L10n.t("\(cjkCharCount) 字", "\(cjkCharCount) chars", lang))
            }
        } else if let wc = estimatedWordCount, wc > 0 {
            if wc >= 1000 {
                parts.append(L10n.t(
                    String(format: "%.1fk 词", Double(wc) / 1_000.0),
                    String(format: "%.1fk words", Double(wc) / 1_000.0),
                    lang
                ))
            } else {
                parts.append("~\(wc)w")
            }
        }
        if let ch = estimatedChapterCount, ch > 0 {
            parts.append(L10n.t("~\(ch) 章", "~\(ch) ch", lang))
        }
        return parts.joined(separator: " · ")
    }
}

public enum DocumentConversionItemStatus: Equatable, Sendable {
    case queued
    case converting(stage: String)
    case completed(outputURL: URL, outputSizeBytes: Int64, elapsedMs: Int, route: DocumentRouteKind)
    case failed(String)
    case cancelled

    public var isBusy: Bool {
        if case .converting = self { return true }
        return false
    }

    public var isCompleted: Bool {
        if case .completed = self { return true }
        return false
    }
}

public struct DocumentConversionQualityReport: Equatable, Sendable {
    public var detectedEncoding: String?
    public var headersRemoved: Int
    public var ocrWordsRepaired: Int
    public var blankLinesCollapsed: Int
    public var imagesExtracted: Int
    public var captionsBound: Int
    public var photoPlatesEmbedded: Int
    public var remoteImagesLocalized: Int
    public var obsidianImagesResolved: Int
    public var chaptersDetected: Int
    public var reOCRdPagesCount: Int
    public var l2PolishedBlocks: Int
    public var l2SkippedCleanBlocks: Int
    public var coremlReflowMergedBreaks: Int
    public var coremlReflowHyphens: Int
    public var coremlBoundariesEvaluated: Int
    public var usedCoreMLReflow: Bool
    public var repairedSearchablePDFPath: String?
    public var warnings: [String]

    public init(
        detectedEncoding: String? = nil,
        headersRemoved: Int = 0,
        ocrWordsRepaired: Int = 0,
        blankLinesCollapsed: Int = 0,
        imagesExtracted: Int = 0,
        captionsBound: Int = 0,
        photoPlatesEmbedded: Int = 0,
        remoteImagesLocalized: Int = 0,
        obsidianImagesResolved: Int = 0,
        chaptersDetected: Int = 0,
        reOCRdPagesCount: Int = 0,
        l2PolishedBlocks: Int = 0,
        l2SkippedCleanBlocks: Int = 0,
        coremlReflowMergedBreaks: Int = 0,
        coremlReflowHyphens: Int = 0,
        coremlBoundariesEvaluated: Int = 0,
        usedCoreMLReflow: Bool = false,
        repairedSearchablePDFPath: String? = nil,
        warnings: [String] = []
    ) {
        self.detectedEncoding = detectedEncoding
        self.headersRemoved = headersRemoved
        self.ocrWordsRepaired = ocrWordsRepaired
        self.blankLinesCollapsed = blankLinesCollapsed
        self.imagesExtracted = imagesExtracted
        self.captionsBound = captionsBound
        self.photoPlatesEmbedded = photoPlatesEmbedded
        self.remoteImagesLocalized = remoteImagesLocalized
        self.obsidianImagesResolved = obsidianImagesResolved
        self.chaptersDetected = chaptersDetected
        self.reOCRdPagesCount = reOCRdPagesCount
        self.l2PolishedBlocks = l2PolishedBlocks
        self.l2SkippedCleanBlocks = l2SkippedCleanBlocks
        self.coremlReflowMergedBreaks = coremlReflowMergedBreaks
        self.coremlReflowHyphens = coremlReflowHyphens
        self.coremlBoundariesEvaluated = coremlBoundariesEvaluated
        self.usedCoreMLReflow = usedCoreMLReflow
        self.repairedSearchablePDFPath = repairedSearchablePDFPath
        self.warnings = warnings
    }

    public var hasNotableDetails: Bool {
        if detectedEncoding != nil { return true }
        if repairedSearchablePDFPath != nil { return true }
        if !warnings.isEmpty { return true }
        return headersRemoved > 0
            || ocrWordsRepaired > 0
            || blankLinesCollapsed > 0
            || imagesExtracted > 0
            || captionsBound > 0
            || photoPlatesEmbedded > 0
            || remoteImagesLocalized > 0
            || obsidianImagesResolved > 0
            || chaptersDetected > 0
            || reOCRdPagesCount > 0
            || l2PolishedBlocks > 0
            || l2SkippedCleanBlocks > 0
            || usedCoreMLReflow
            || coremlReflowMergedBreaks > 0
            || coremlReflowHyphens > 0
    }

    public func compactBadgeText(_ lang: AppLanguage) -> String {
        var highlights: [String] = []
        if chaptersDetected > 0 {
            highlights.append(L10n.t("\(chaptersDetected) 章", "\(chaptersDetected) ch", lang))
        }
        let totalImgs = imagesExtracted + remoteImagesLocalized + obsidianImagesResolved + photoPlatesEmbedded
        if totalImgs > 0 {
            highlights.append(L10n.t("\(totalImgs) 图", "\(totalImgs) img", lang))
        }
        if coremlReflowMergedBreaks > 0 {
            highlights.append(L10n.t("合段 \(coremlReflowMergedBreaks)", "Reflow \(coremlReflowMergedBreaks)", lang))
        }
        if ocrWordsRepaired > 0 {
            highlights.append(L10n.t("修词 \(ocrWordsRepaired)", "Fix \(ocrWordsRepaired)", lang))
        }
        if headersRemoved > 0 {
            highlights.append(L10n.t("去页眉 \(headersRemoved)", "Hdr \(headersRemoved)", lang))
        }
        if reOCRdPagesCount > 0 {
            highlights.append(L10n.t("补识 \(reOCRdPagesCount) 页", "OCR \(reOCRdPagesCount)p", lang))
        }
        if l2PolishedBlocks > 0 {
            highlights.append(L10n.t("精修 \(l2PolishedBlocks) 段", "Pol \(l2PolishedBlocks)", lang))
        }
        if highlights.isEmpty {
            return L10n.t("质检", "Report", lang)
        }
        let joined = highlights.prefix(2).joined(separator: " · ")
        if joined.count > 24 {
            return String(joined.prefix(23)) + "…"
        }
        return joined
    }
}

public struct DocumentConversionItem: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let inputURL: URL
    public var probe: DocumentProbeInfo?
    public var status: DocumentConversionItemStatus
    public var outputURL: URL?
    public var pdfInspection: PDFInspectionReport?
    public var pdfActionChoice: PDFInspectionActionChoice?
    public var qualityReport: DocumentConversionQualityReport?

    public init(
        id: UUID = UUID(),
        inputURL: URL,
        probe: DocumentProbeInfo? = nil,
        status: DocumentConversionItemStatus = .queued,
        outputURL: URL? = nil,
        pdfInspection: PDFInspectionReport? = nil,
        pdfActionChoice: PDFInspectionActionChoice? = nil,
        qualityReport: DocumentConversionQualityReport? = nil
    ) {
        self.id = id
        self.inputURL = inputURL
        self.probe = probe
        self.status = status
        self.outputURL = outputURL
        self.pdfInspection = pdfInspection
        self.pdfActionChoice = pdfActionChoice
        self.qualityReport = qualityReport
    }
}

// MARK: - Native WebKit PDF Renderer

@MainActor
final class WebKitPDFRenderer: NSObject, WKNavigationDelegate {
    private var webView: WKWebView?
    private var loadContinuation: CheckedContinuation<Void, Error>?
    private var timeoutTask: Task<Void, Never>?

    func renderFileURL(
        _ htmlFileURL: URL,
        readAccessURL: URL,
        outputURL: URL,
        options: DocumentConversionOptions,
        documentTitle: String = ""
    ) async throws {
        // Ensure AppKit is initialized (safe no-op in GUI app, required for headless swift test).
        _ = NSApplication.shared

        let paper = options.paperSize.sizeInPoints
        let marginPt = CGFloat(max(8, min(36, options.marginMillimeters))) * 72.0 / 25.4
        let printableWidth = max(240, paper.width - marginPt * 2)
        let printableHeight = max(320, paper.height - marginPt * 2)

        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let wv = WKWebView(frame: NSRect(x: 0, y: 0, width: printableWidth, height: printableHeight), configuration: config)
        wv.navigationDelegate = self
        self.webView = wv

        defer {
            timeoutTask?.cancel()
            timeoutTask = nil
            loadContinuation = nil
            wv.navigationDelegate = nil
            wv.stopLoading()
            self.webView = nil
        }

        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            self.loadContinuation = cont
            self.timeoutTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(25))
                guard let self, let pending = self.loadContinuation else { return }
                self.loadContinuation = nil
                pending.resume(throwing: DocumentConverterError.pdfRenderFailed("HTML load timed out"))
            }
            wv.loadFileURL(htmlFileURL, allowingReadAccessTo: readAccessURL)
        }

        // Wait briefly for webfonts and local images to settle.
        try? await Task.sleep(for: .milliseconds(80))

        // Measure total document height, block boundaries, and headings for smart page breaks & bookmarks.
        let metrics = await Self.measureLayout(in: wv, fallbackHeight: printableHeight)
        let totalHeight = max(printableHeight, metrics.totalHeight)
        let slices = DocumentConverterService.computePageSlices(
            totalHeight: totalHeight,
            pageHeight: printableHeight,
            blockBounds: metrics.blocks,
            headingTops: metrics.headings.map(\.top)
        )

        // Render full-length vector PDF once via WKWebView.createPDF (zero NSPrintOperation deadlock risk).
        let pdfConfig = WKPDFConfiguration()
        pdfConfig.rect = CGRect(x: 0, y: 0, width: printableWidth, height: totalHeight)
        let sourceData = try await Self.createPDFData(from: wv, config: pdfConfig, timeoutSeconds: 30)
        guard sourceData.count > 100, Self.hasPDFHeader(sourceData) else {
            throw DocumentConverterError.pdfRenderFailed("WebKit returned empty or invalid PDF data")
        }

        // Slice the vector page into exact multi-page PDF sheets with margins, optional header/footer & bookmarks.
        try Self.paginateVectorPDF(
            sourceData: sourceData,
            slices: slices,
            headings: metrics.headings,
            paperSize: paper,
            marginPt: marginPt,
            outputURL: outputURL,
            documentTitle: documentTitle,
            options: options
        )

        guard Self.isValidPDFFile(at: outputURL) else {
            throw DocumentConverterError.pdfRenderFailed("Output file is missing or not a valid PDF")
        }
    }

    private struct MeasuredHeading {
        let level: Int
        let text: String
        let top: CGFloat
    }

    private struct MeasuredLayout {
        let totalHeight: CGFloat
        let blocks: [(top: CGFloat, bottom: CGFloat)]
        let headings: [MeasuredHeading]
    }

    private static func measureLayout(in webView: WKWebView, fallbackHeight: CGFloat) async -> MeasuredLayout {
        let script = """
        (function() {
          const docH = Math.max(
            document.documentElement ? document.documentElement.scrollHeight : 0,
            document.body ? document.body.scrollHeight : 0,
            document.body ? document.body.getBoundingClientRect().height : 0
          );
          const selectors = 'h1,h2,h3,h4,p,pre,blockquote,table,li,figure,img,hr';
          const nodes = Array.from(document.querySelectorAll(selectors));
          const blocks = [];
          const headings = [];
          for (const el of nodes) {
            const r = el.getBoundingClientRect();
            const top = r.top + window.scrollY;
            const bottom = r.bottom + window.scrollY;
            if (bottom > top + 1 && bottom <= docH + 4) {
              blocks.push([top, bottom]);
            }
            const tag = el.tagName ? el.tagName.toLowerCase() : '';
            if (tag === 'h1' || tag === 'h2' || tag === 'h3') {
              const text = (el.innerText || el.textContent || '').trim();
              if (text.length > 0) {
                headings.push({ level: parseInt(tag.charAt(1), 10), text: text.slice(0, 120), top: top });
              }
            }
          }
          return { totalHeight: docH, blocks: blocks, headings: headings };
        })();
        """
        return await withCheckedContinuation { cont in
            webView.evaluateJavaScript(script) { value, _ in
                guard let dict = value as? [String: Any] else {
                    cont.resume(returning: MeasuredLayout(totalHeight: fallbackHeight, blocks: [], headings: []))
                    return
                }
                let rawH = (dict["totalHeight"] as? NSNumber)?.doubleValue ?? Double(fallbackHeight)
                var parsedBlocks: [(top: CGFloat, bottom: CGFloat)] = []
                if let rawBlocks = dict["blocks"] as? [[NSNumber]] {
                    parsedBlocks.reserveCapacity(rawBlocks.count)
                    for pair in rawBlocks where pair.count >= 2 {
                        parsedBlocks.append((top: CGFloat(pair[0].doubleValue), bottom: CGFloat(pair[1].doubleValue)))
                    }
                }
                var parsedHeadings: [MeasuredHeading] = []
                if let rawHeadings = dict["headings"] as? [[String: Any]] {
                    for h in rawHeadings {
                        let lvl = (h["level"] as? NSNumber)?.intValue ?? 1
                        let text = (h["text"] as? String) ?? ""
                        let top = CGFloat((h["top"] as? NSNumber)?.doubleValue ?? 0)
                        if !text.isEmpty {
                            parsedHeadings.append(MeasuredHeading(level: max(1, min(3, lvl)), text: text, top: top))
                        }
                    }
                }
                cont.resume(returning: MeasuredLayout(
                    totalHeight: CGFloat(max(Double(fallbackHeight), rawH)),
                    blocks: parsedBlocks,
                    headings: parsedHeadings
                ))
            }
        }
    }

    private static func createPDFData(
        from webView: WKWebView,
        config: WKPDFConfiguration,
        timeoutSeconds: Double
    ) async throws -> Data {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Data, Error>) in
            var resumed = false
            let timer = Task { @MainActor in
                try? await Task.sleep(for: .seconds(timeoutSeconds))
                guard !resumed else { return }
                resumed = true
                cont.resume(throwing: DocumentConverterError.pdfRenderFailed("WebKit createPDF timed out"))
            }
            webView.createPDF(configuration: config) { result in
                timer.cancel()
                guard !resumed else { return }
                resumed = true
                cont.resume(with: result)
            }
        }
    }

    private static func paginateVectorPDF(
        sourceData: Data,
        slices: [(top: CGFloat, height: CGFloat)],
        headings: [MeasuredHeading],
        paperSize: CGSize,
        marginPt: CGFloat,
        outputURL: URL,
        documentTitle: String,
        options: DocumentConversionOptions
    ) throws {
        guard let provider = CGDataProvider(data: sourceData as CFData),
              let srcDoc = CGPDFDocument(provider),
              let srcPage = srcDoc.page(at: 1) else {
            throw DocumentConverterError.pdfRenderFailed("Unable to read generated vector PDF")
        }

        let sourceRect = srcPage.getBoxRect(.mediaBox)
        let printableWidth = max(1, paperSize.width - marginPt * 2)
        let printableHeight = max(1, paperSize.height - marginPt * 2)
        let scale = min(1.0, printableWidth / max(1, sourceRect.width))

        var mediaBox = CGRect(origin: .zero, size: paperSize)
        guard let ctx = CGContext(outputURL as CFURL, mediaBox: &mediaBox, nil) else {
            throw DocumentConverterError.pdfRenderFailed("Unable to create destination PDF context")
        }

        let effectiveSlices: [(top: CGFloat, height: CGFloat)] = slices.isEmpty
            ? [(top: 0, height: min(printableHeight / max(0.01, scale), max(1, sourceRect.height)))]
            : slices
        let totalPages = effectiveSlices.count
        let trimmedTitle = documentTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let headerTitle = trimmedTitle.count > 48 ? String(trimmedTitle.prefix(48)) + "…" : trimmedTitle
        let metaColor = NSColor(calibratedRed: 0.431, green: 0.431, blue: 0.451, alpha: 1.0)
        let metaFont = NSFont.systemFont(ofSize: 8.5, weight: .regular)

        for (pageIndex, slice) in effectiveSlices.enumerated() {
            let maxSourceH = max(1, sourceRect.height - slice.top)
            let clampedSliceH = max(1, min(slice.height, maxSourceH, printableHeight / max(0.01, scale)))
            let scaledSliceH = clampedSliceH * scale

            ctx.beginPDFPage(nil)
            ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            ctx.fill(mediaBox)

            let clipRect = CGRect(
                x: marginPt,
                y: paperSize.height - marginPt - scaledSliceH,
                width: printableWidth,
                height: scaledSliceH
            )
            ctx.saveGState()
            ctx.clip(to: clipRect)
            ctx.translateBy(
                x: marginPt - sourceRect.origin.x * scale,
                y: (paperSize.height - marginPt) - (sourceRect.height - slice.top) * scale - sourceRect.origin.y * scale
            )
            if scale != 1.0 {
                ctx.scaleBy(x: scale, y: scale)
            }
            ctx.drawPDFPage(srcPage)
            ctx.restoreGState()

            if options.pdfIncludeHeaderFooter {
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: metaFont,
                    .foregroundColor: metaColor,
                ]
                // Footer page number centered
                let footerStr = "\(pageIndex + 1) / \(totalPages)"
                let footerLine = CTLineCreateWithAttributedString(NSAttributedString(string: footerStr, attributes: attrs))
                let footerWidth = CTLineGetTypographicBounds(footerLine, nil, nil, nil)
                let footerX = max(marginPt, (paperSize.width - CGFloat(footerWidth)) / 2.0)
                let footerY = max(10.0, marginPt * 0.42)
                ctx.saveGState()
                ctx.textMatrix = .identity
                ctx.textPosition = CGPoint(x: footerX, y: footerY)
                CTLineDraw(footerLine, ctx)
                ctx.restoreGState()

                // Header title on pages 2+
                if pageIndex >= 1 && !headerTitle.isEmpty {
                    let headerY = paperSize.height - max(14.0, marginPt * 0.55)
                    let headerLine = CTLineCreateWithAttributedString(NSAttributedString(string: headerTitle, attributes: attrs))
                    ctx.saveGState()
                    ctx.textMatrix = .identity
                    ctx.textPosition = CGPoint(x: marginPt, y: headerY)
                    CTLineDraw(headerLine, ctx)
                    ctx.setStrokeColor(CGColor(red: 0.82, green: 0.82, blue: 0.84, alpha: 1.0))
                    ctx.setLineWidth(0.4)
                    ctx.move(to: CGPoint(x: marginPt, y: headerY - 4.0))
                    ctx.addLine(to: CGPoint(x: paperSize.width - marginPt, y: headerY - 4.0))
                    ctx.strokePath()
                    ctx.restoreGState()
                }
            }

            ctx.endPDFPage()
        }

        if options.pdfGenerateBookmarks && !headings.isEmpty {
            if let outlineDict = buildCGOutlineDictionary(
                headings: headings,
                slices: effectiveSlices,
                pageCount: totalPages,
                paperSize: paperSize,
                marginPt: marginPt,
                scale: scale
            ) {
                CGPDFContextSetOutline(ctx, outlineDict as CFDictionary)
            }
        }

        ctx.closePDF()
    }

    private static func buildCGOutlineDictionary(
        headings: [MeasuredHeading],
        slices: [(top: CGFloat, height: CGFloat)],
        pageCount: Int,
        paperSize: CGSize,
        marginPt: CGFloat,
        scale: CGFloat
    ) -> [CFString: Any]? {
        final class OutlineNode {
            let level: Int
            let title: String
            let pageNumber: Int
            let rect: CGRect
            var children: [OutlineNode] = []
            init(level: Int, title: String, pageNumber: Int, rect: CGRect) {
                self.level = level
                self.title = title
                self.pageNumber = pageNumber
                self.rect = rect
            }
            func toDict() -> [CFString: Any] {
                var d: [CFString: Any] = [
                    kCGPDFOutlineTitle: title,
                    kCGPDFOutlineDestination: pageNumber,
                    kCGPDFOutlineDestinationRect: rect.dictionaryRepresentation,
                ]
                if !children.isEmpty {
                    d[kCGPDFOutlineChildren] = children.map { $0.toDict() }
                }
                return d
            }
        }

        let root = OutlineNode(level: 0, title: "", pageNumber: 1, rect: .zero)
        var stack: [OutlineNode] = [root]

        for h in headings {
            let sliceIndex: Int = {
                if let exact = slices.firstIndex(where: { h.top >= $0.top - 2 && h.top < $0.top + $0.height }) {
                    return exact
                }
                if let after = slices.lastIndex(where: { $0.top <= h.top }) {
                    return after
                }
                return 0
            }()
            let safePageIdx = max(0, min(pageCount - 1, sliceIndex))
            let sliceTop = slices.indices.contains(safePageIdx) ? slices[safePageIdx].top : 0
            let destY = max(marginPt, min(paperSize.height - marginPt, paperSize.height - marginPt - (h.top - sliceTop) * scale))
            let destRect = CGRect(x: marginPt, y: max(0, destY - 20), width: max(1, paperSize.width - marginPt * 2), height: 24)
            let node = OutlineNode(level: h.level, title: h.text, pageNumber: safePageIdx + 1, rect: destRect)

            while stack.count > 1 && stack.last!.level >= h.level {
                stack.removeLast()
            }
            stack.last!.children.append(node)
            stack.append(node)
        }

        guard !root.children.isEmpty else { return nil }
        return [kCGPDFOutlineChildren: root.children.map { $0.toDict() }]
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        timeoutTask?.cancel()
        timeoutTask = nil
        if let pending = loadContinuation {
            loadContinuation = nil
            pending.resume()
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        timeoutTask?.cancel()
        timeoutTask = nil
        if let pending = loadContinuation {
            loadContinuation = nil
            pending.resume(throwing: DocumentConverterError.pdfRenderFailed(error.localizedDescription))
        }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        timeoutTask?.cancel()
        timeoutTask = nil
        if let pending = loadContinuation {
            loadContinuation = nil
            pending.resume(throwing: DocumentConverterError.pdfRenderFailed(error.localizedDescription))
        }
    }

    private static func hasPDFHeader(_ data: Data) -> Bool {
        data.starts(with: Data("%PDF".utf8))
    }

    private static func isValidPDFFile(at url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        let header = (try? handle.read(upToCount: 5)) ?? Data()
        return hasPDFHeader(header)
    }
}

// MARK: - DocumentConverterService

@MainActor
@Observable
public final class DocumentConverterService {
    public nonisolated static let supportedInputExtensions: Set<String> = [
        "md", "markdown", "txt", "docx", "doc", "rtf", "rtfd", "html", "htm", "epub", "tex",
        "pdf", "pptx", "xlsx"
    ]

    public nonisolated static let globalAutoRouteExtensions: Set<String> =
        supportedInputExtensions.subtracting(["pdf"])

    public nonisolated static let textutilSupportedInputExtensions: Set<String> = [
        "txt", "rtf", "rtfd", "html", "htm", "doc", "docx"
    ]

    public nonisolated static let textutilSupportedOutputFormats: Set<DocumentOutputFormat> = [
        .txt, .rtf, .html, .docx
    ]

    public nonisolated static let textutilExecutablePath = "/usr/bin/textutil"
    private static let customPresetsDefaultsKey = "localocr.documentCustomPresets"

    public private(set) var items: [DocumentConversionItem] = []
    public private(set) var isRunning = false
    public private(set) var pandocPath: String?
    public private(set) var typstPath: String?
    public private(set) var textutilPath: String?
    public private(set) var isPythonVenvAvailable = false
    public private(set) var isMarkItDownAvailable = false
    public private(set) var isDoclingAvailable = false
    public private(set) var isPyMuPDFAvailable = false
    public private(set) var installingFramework: DocumentParseFramework? = nil
    public private(set) var frameworkInstallMessage: String? = nil
    public private(set) var customPresets: [DocumentConversionPreset] = []
    public var telemetry: PipelineTelemetryStore?
    private var lastOCRBasePath: String? = nil

    private var runTask: Task<Void, Never>?
    private var activeProcess: Process?
    private var cancelledItemIDs: Set<UUID> = []
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.customPresets = loadCustomPresets()
        refreshToolAvailability()
    }

    public var isPandocAvailable: Bool { pandocPath != nil }
    public var isTypstAvailable: Bool { typstPath != nil }
    public var isTextutilAvailable: Bool { textutilPath != nil }

    public func refreshToolAvailability(ocrBasePath: String? = nil) {
        pandocPath = LocalModelScanner.findExecutable("pandoc")
        typstPath = LocalModelScanner.findExecutable("typst")
        textutilPath = FileManager.default.isExecutableFile(atPath: Self.textutilExecutablePath)
            ? Self.textutilExecutablePath
            : nil

        guard let ocrBasePath, !ocrBasePath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return
        }
        lastOCRBasePath = ocrBasePath
        let expanded = (ocrBasePath as NSString).expandingTildeInPath
        let pyURL = URL(fileURLWithPath: expanded, isDirectory: true).appendingPathComponent(".venv/bin/python")
        let scriptURL = URL(fileURLWithPath: expanded, isDirectory: true).appendingPathComponent("doc_parser.py")
        guard FileManager.default.isExecutableFile(atPath: pyURL.path),
              FileManager.default.fileExists(atPath: scriptURL.path) else {
            isPythonVenvAvailable = false
            isMarkItDownAvailable = false
            isDoclingAvailable = false
            isPyMuPDFAvailable = false
            return
        }
        isPythonVenvAvailable = true

        Task.detached(priority: .utility) {
            let flags = Self.probePythonFrameworks(pythonPath: pyURL.path, scriptPath: scriptURL.path)
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.isMarkItDownAvailable = flags.markitdown
                self.isDoclingAvailable = flags.docling
                self.isPyMuPDFAvailable = flags.pymupdf
            }
        }
    }

    public func installOptionalFramework(
        _ framework: DocumentParseFramework,
        ocrBasePath: String,
        useChinaMirror: Bool,
        lang: AppLanguage
    ) {
        guard framework == .markitdown || framework == .docling else { return }
        guard installingFramework == nil else { return }

        let expanded = (ocrBasePath as NSString).expandingTildeInPath
        let pipURL = URL(fileURLWithPath: expanded, isDirectory: true).appendingPathComponent(".venv/bin/pip")
        guard FileManager.default.isExecutableFile(atPath: pipURL.path) else {
            frameworkInstallMessage = L10n.t("未找到运行环境 pip，请先完成基础环境配置", "Python pip not found; run environment setup first", lang)
            return
        }

        let packageName = framework == .markitdown ? "markitdown[all]" : framework.rawValue
        installingFramework = framework
        frameworkInstallMessage = L10n.t("正在安装 \(framework.localizedLabel(lang))…", "Installing \(framework.localizedLabel(lang))…", lang)

        var args = ["install", "--upgrade", packageName]
        if useChinaMirror {
            args.append(contentsOf: ["-i", "https://pypi.tuna.tsinghua.edu.cn/simple"])
        }
        let pipArgs = args

        Task { @MainActor [weak self] in
            guard let self else { return }
            let result = await Task.detached(priority: .userInitiated) { () -> (Int32, String) in
                Self.runPipSync(pipURL: pipURL, arguments: pipArgs)
            }.value

            self.installingFramework = nil
            if result.0 == 0 {
                self.frameworkInstallMessage = L10n.t("\(framework.localizedLabel(lang)) 已安装", "\(framework.localizedLabel(lang)) installed", lang)
                self.refreshToolAvailability(ocrBasePath: ocrBasePath)
                DiagnosticSessionStore.shared.record(
                    level: .info,
                    domain: .uiUpdatesAndLAN,
                    source: "DocumentConverterService",
                    message: "Installed optional document parser package: \(packageName)"
                )
            } else {
                let shortErr = String(result.1.trimmingCharacters(in: .whitespacesAndNewlines).prefix(180))
                self.frameworkInstallMessage = L10n.t("安装失败：\(shortErr)", "Install failed: \(shortErr)", lang)
                DiagnosticSessionStore.shared.record(
                    level: .error,
                    domain: .uiUpdatesAndLAN,
                    source: "DocumentConverterService",
                    message: "Failed to install \(packageName) (exit \(result.0)): \(shortErr)"
                )
            }
        }
    }

    private nonisolated static func runPipSync(pipURL: URL, arguments: [String]) -> (Int32, String) {
        let proc = Process()
        proc.executableURL = pipURL
        proc.arguments = arguments
        let errPipe = Pipe()
        let outPipe = Pipe()
        proc.standardError = errPipe
        proc.standardOutput = outPipe
        do {
            try proc.run()
            let outGroup = DispatchGroup()
            outGroup.enter()
            DispatchQueue.global(qos: .utility).async {
                _ = outPipe.fileHandleForReading.readDataToEndOfFile()
                outGroup.leave()
            }
            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            outGroup.wait()
            proc.waitUntilExit()
            return (proc.terminationStatus, String(data: errData, encoding: .utf8) ?? "")
        } catch {
            return (-1, error.localizedDescription)
        }
    }

    private nonisolated static func probePythonFrameworks(
        pythonPath: String,
        scriptPath: String
    ) -> (markitdown: Bool, docling: Bool, pymupdf: Bool) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: pythonPath)
        proc.arguments = [scriptPath, "--probe"]
        let outPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            let data = outPipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            guard proc.terminationStatus == 0 else { return (false, false, false) }
            guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return (false, false, false)
            }
            return (
                markitdown: (obj["markitdown"] as? Bool) ?? false,
                docling: (obj["docling"] as? Bool) ?? false,
                pymupdf: (obj["pymupdf"] as? Bool) ?? false
            )
        } catch {
            return (false, false, false)
        }
    }

    private func pdfConverterPaths(overrideBasePath: String? = nil) -> (pythonPath: String, scriptPath: String)? {
        guard let base = overrideBasePath ?? lastOCRBasePath,
              !base.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        let expanded = (base as NSString).expandingTildeInPath
        let py = URL(fileURLWithPath: expanded, isDirectory: true).appendingPathComponent(".venv/bin/python").path
        let sc = URL(fileURLWithPath: expanded, isDirectory: true).appendingPathComponent("pdf_converter.py").path
        guard FileManager.default.isExecutableFile(atPath: py),
              FileManager.default.fileExists(atPath: sc) else {
            return nil
        }
        return (py, sc)
    }

    public func setPDFActionChoice(for itemID: UUID, choice: PDFInspectionActionChoice) {
        guard let idx = items.firstIndex(where: { $0.id == itemID }) else { return }
        items[idx].pdfActionChoice = choice
    }

    // MARK: - Pure / Unit-Testable Helpers

    public nonisolated static func collectSupportedInputs(from urls: [URL], includePDF: Bool = true) -> [URL] {
        let fm = FileManager.default
        var found: [URL] = []
        var seen: Set<String> = []
        let allowed = includePDF ? supportedInputExtensions : globalAutoRouteExtensions

        func appendIfValid(_ fileURL: URL) {
            let ext = fileURL.pathExtension.lowercased()
            guard allowed.contains(ext) else { return }
            let std = fileURL.standardizedFileURL.path
            guard !seen.contains(std) else { return }
            seen.insert(std)
            found.append(fileURL)
        }

        for url in urls {
            let ext = url.pathExtension.lowercased()
            // Treat .rtfd bundles as atomic document inputs rather than traversing inside.
            if ext == "rtfd" {
                appendIfValid(url)
                continue
            }
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }
            if !isDir.boolValue {
                appendIfValid(url)
                continue
            }
            guard let enumerator = fm.enumerator(
                at: url,
                includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey],
                options: [.skipsHiddenFiles]
            ) else { continue }
            for case let child as URL in enumerator {
                let childExt = child.pathExtension.lowercased()
                if childExt == "rtfd" {
                    appendIfValid(child)
                    enumerator.skipDescendants()
                    continue
                }
                if let vals = try? child.resourceValues(forKeys: [.isRegularFileKey]),
                   vals.isRegularFile == true {
                    appendIfValid(child)
                }
            }
        }
        return found
    }

    public nonisolated static func resolveOutputURL(
        for inputURL: URL,
        options: DocumentConversionOptions,
        resolvedTargetLanguage: TranslationLanguage? = nil,
        suffixOverride: String? = nil
    ) -> URL {
        let fm = FileManager.default
        let targetDir: URL
        let customDir = options.outputDirectory.trimmingCharacters(in: .whitespacesAndNewlines)
        if !customDir.isEmpty {
            targetDir = URL(fileURLWithPath: (customDir as NSString).expandingTildeInPath, isDirectory: true)
        } else {
            targetDir = inputURL.deletingLastPathComponent()
        }
        let stem = inputURL.deletingPathExtension().lastPathComponent
        let ext = options.outputFormat.fileExtension
        let tag = suffixOverride ?? {
            switch options.translateMode {
            case .off: return ""
            case .translatedOnly: return "_\((resolvedTargetLanguage ?? options.targetLanguage).rawValue)"
            case .bilingual: return "_bilingual"
            }
        }()
        let baseStem = "\(stem)\(tag)"
        var candidate = targetDir.appendingPathComponent("\(baseStem).\(ext)")
        var suffix = 1
        while candidate.standardizedFileURL.path == inputURL.standardizedFileURL.path
            || fm.fileExists(atPath: candidate.path) {
            candidate = targetDir.appendingPathComponent("\(baseStem)_\(suffix).\(ext)")
            suffix += 1
        }
        return candidate
    }

    public nonisolated static func resolvePlan(
        inputExtension rawExt: String,
        options: DocumentConversionOptions,
        hasPandoc: Bool,
        hasTypst: Bool,
        isLite: Bool = false,
        hasMarkItDown: Bool = false,
        hasDocling: Bool = false
    ) -> Result<DocumentConversionPlan, DocumentConverterError> {
        let ext = rawExt.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        guard supportedInputExtensions.contains(ext) else {
            return .failure(.unsupportedInput(ext))
        }

        // Fail fast when targeting EPUB without Pandoc (never run slow OCR/translation only to fail at Stage 4).
        if options.outputFormat == .epub && !hasPandoc {
            return .failure(.pandocRequired(sourceExt: ext, targetFormat: .epub))
        }

        // Presentation & spreadsheet inputs require optional Layer 3 frameworks (Full only).
        if ext == "pptx" || ext == "xlsx" {
            guard !isLite else {
                return .failure(.unsupportedInput(ext))
            }
            if options.parseFramework == .docling && hasDocling {
                return .success(DocumentConversionPlan(route: .docling, requiresPandoc: false, requiresTypst: false))
            }
            if options.parseFramework == .markitdown && hasMarkItDown {
                return .success(DocumentConversionPlan(route: .markitdown, requiresPandoc: false, requiresTypst: false))
            }
            if hasMarkItDown {
                return .success(DocumentConversionPlan(route: .markitdown, requiresPandoc: false, requiresTypst: false))
            }
            if hasDocling {
                return .success(DocumentConversionPlan(route: .docling, requiresPandoc: false, requiresTypst: false))
            }
            return .failure(.toolMissing("MarkItDown / Docling"))
        }

        // Explicit optional framework selection on Full.
        if !isLite && options.parseFramework == .markitdown {
            guard hasMarkItDown else { return .failure(.toolMissing("MarkItDown")) }
            return .success(DocumentConversionPlan(route: .markitdown, requiresPandoc: false, requiresTypst: false))
        }
        if !isLite && options.parseFramework == .docling {
            guard hasDocling else { return .failure(.toolMissing("Docling")) }
            return .success(DocumentConversionPlan(route: .docling, requiresPandoc: false, requiresTypst: false))
        }

        // PDF inputs always flow through the staged Markdown pipeline.
        if ext == "pdf" {
            if !isLite && options.parseFramework == .picktypeVLM {
                return .success(DocumentConversionPlan(route: .picktypeVLM, requiresPandoc: false, requiresTypst: false))
            }
            return .success(DocumentConversionPlan(route: .pdfKitText, requiresPandoc: false, requiresTypst: false))
        }

        // AI layout polish or translate-while-converting uses the staged Markdown pipeline.
        if options.aiPolishLayout || options.translateMode != .off {
            return .success(DocumentConversionPlan(route: .aiPipeline, requiresPandoc: false, requiresTypst: false))
        }

        let target = options.outputFormat
        let isLegacyMac = (ext == "doc" || ext == "rtfd")
        let isMarkdown = (ext == "md" || ext == "markdown")
        let isPandocOnlyInput = (ext == "epub" || ext == "tex")

        if target == .pdf {
            if options.pdfEngine == .typst && hasPandoc && hasTypst {
                return .success(DocumentConversionPlan(
                    route: isLegacyMac ? .textutilThenPandoc : .typstPDF,
                    requiresPandoc: true,
                    requiresTypst: true
                ))
            }
            if isPandocOnlyInput && !hasPandoc {
                return .failure(.pandocRequired(sourceExt: ext, targetFormat: .pdf))
            }
            return .success(DocumentConversionPlan(
                route: .webKitPDF,
                requiresPandoc: isPandocOnlyInput,
                requiresTypst: false
            ))
        }

        if isLegacyMac {
            if textutilSupportedOutputFormats.contains(target)
                && !(target == .html && options.includeTOC && hasPandoc) {
                return .success(DocumentConversionPlan(route: .textutil, requiresPandoc: false, requiresTypst: false))
            }
            if hasPandoc {
                return .success(DocumentConversionPlan(route: .textutilThenPandoc, requiresPandoc: true, requiresTypst: false))
            }
            return .failure(.pandocRequired(sourceExt: ext, targetFormat: target))
        }

        if hasPandoc {
            return .success(DocumentConversionPlan(route: .pandoc, requiresPandoc: true, requiresTypst: false))
        }

        // Zero-dependency fallbacks when Pandoc is not installed.
        if isMarkdown {
            switch target {
            case .md, .html, .txt:
                return .success(DocumentConversionPlan(route: .nativeMarkdown, requiresPandoc: false, requiresTypst: false))
            case .docx, .rtf:
                return .success(DocumentConversionPlan(route: .nativeMarkdownThenTextutil, requiresPandoc: false, requiresTypst: false))
            case .epub:
                return .failure(.pandocRequired(sourceExt: ext, targetFormat: target))
            case .pdf:
                return .success(DocumentConversionPlan(route: .webKitPDF, requiresPandoc: false, requiresTypst: false))
            }
        }

        if textutilSupportedInputExtensions.contains(ext) && textutilSupportedOutputFormats.contains(target) {
            return .success(DocumentConversionPlan(route: .textutil, requiresPandoc: false, requiresTypst: false))
        }

        return .failure(.pandocRequired(sourceExt: ext, targetFormat: target))
    }

    public nonisolated static func buildPandocArguments(
        inputURL: URL,
        outputURL: URL,
        inputFormatOverride: String? = nil,
        options: DocumentConversionOptions,
        cssURL: URL? = nil,
        mediaExtractDir: URL? = nil,
        typstPath: String? = nil,
        displayTitleOverride: String? = nil,
        authorOverride: String? = nil,
        languageCode: String? = nil,
        epubSplitLevel: Int? = nil,
        coverImageOverride: URL? = nil,
        referenceDocURL: URL? = nil,
        resourceSearchPaths: [URL] = []
    ) -> [String] {
        var args: [String] = [inputURL.path, "-o", outputURL.path]

        if let inputFormatOverride, !inputFormatOverride.isEmpty {
            args.append(contentsOf: ["-f", inputFormatOverride])
        }

        let uniquePaths = resourceSearchPaths
            .map(\.path)
            .filter { !$0.isEmpty }
        if !uniquePaths.isEmpty {
            var seen = Set<String>()
            let deduped = uniquePaths.filter { seen.insert($0).inserted }
            args.append(contentsOf: ["--resource-path", deduped.joined(separator: ":")])
        }

        switch options.outputFormat {
        case .md:
            args.append(contentsOf: ["-t", options.useGFM ? "gfm" : "markdown", "--wrap=none"])
            if options.extractMedia, let mediaExtractDir {
                args.append(contentsOf: ["--extract-media", mediaExtractDir.path])
            }
        case .html:
            args.append(contentsOf: ["--standalone", "--embed-resources"])
            if let cssURL {
                args.append(contentsOf: ["--css", cssURL.path])
            }
            if options.extractMedia, let mediaExtractDir {
                args.append(contentsOf: ["--extract-media", mediaExtractDir.path])
            }
        case .epub:
            args.append(contentsOf: ["-t", "epub3", "--standalone"])
            let titleOpt = options.epubTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            let overrideTitle = (displayTitleOverride ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedTitle = !titleOpt.isEmpty
                ? titleOpt
                : (!overrideTitle.isEmpty
                    ? overrideTitle
                    : PlainTextBookStructurer.extractFilenameMetadata(from: inputURL).title)
            args.append(contentsOf: ["--metadata", "title=\(resolvedTitle)"])

            let authorOpt = options.epubAuthor.trimmingCharacters(in: .whitespacesAndNewlines)
            let overrideAuthor = (authorOverride ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedAuthor = !authorOpt.isEmpty ? authorOpt : overrideAuthor
            if !resolvedAuthor.isEmpty {
                args.append(contentsOf: ["--metadata", "author=\(resolvedAuthor)"])
            }

            let langOpt = options.epubLanguageOverride.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedLang = !langOpt.isEmpty ? langOpt : (languageCode ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !resolvedLang.isEmpty {
                args.append(contentsOf: ["--metadata", "lang=\(resolvedLang)"])
            }

            if let epubSplitLevel, epubSplitLevel >= 1 {
                args.append(contentsOf: ["--split-level=\(min(3, epubSplitLevel))"])
            }

            if let coverImageOverride, FileManager.default.fileExists(atPath: coverImageOverride.path) {
                args.append(contentsOf: ["--epub-cover-image", coverImageOverride.path])
            } else {
                let cover = options.epubCoverPath.trimmingCharacters(in: .whitespacesAndNewlines)
                if !cover.isEmpty && FileManager.default.fileExists(atPath: (cover as NSString).expandingTildeInPath) {
                    args.append(contentsOf: ["--epub-cover-image", (cover as NSString).expandingTildeInPath])
                }
            }
            if let cssURL {
                args.append(contentsOf: ["--css", cssURL.path])
            }
            if options.epubVerticalWriting {
                args.append(contentsOf: ["--metadata", "page-progression-direction=rtl"])
            }
        case .docx, .rtf:
            args.append("--standalone")
            if options.outputFormat == .docx,
               let referenceDocURL,
               FileManager.default.fileExists(atPath: referenceDocURL.path) {
                args.append(contentsOf: ["--reference-doc", referenceDocURL.path])
            }
        case .txt:
            args.append(contentsOf: ["-t", "plain", "--wrap=none"])
        case .pdf:
            if let typstPath, !typstPath.isEmpty {
                let typstFont: String = switch options.stylePreset {
                case .print, .academic: "Songti SC"
                case .notes: "PingFang SC"
                }
                args.append(contentsOf: [
                    "--pdf-engine", typstPath,
                    "-V", "papersize=\(options.paperSize.typstPaperName)",
                    "-V", "margin-x=\(max(8, min(36, options.marginMillimeters)))mm",
                    "-V", "margin-y=\(max(8, min(36, options.marginMillimeters)))mm",
                    "-V", "fontsize=\(max(9, min(16, options.fontSizePt)))pt",
                    "-V", "mainfont=\(typstFont)"
                ])
            }
        }

        if options.includeTOC && options.outputFormat.supportsTOC {
            let depth = max(1, min(4, options.tocDepth))
            args.append(contentsOf: ["--toc", "--toc-depth=\(depth)"])
        }

        return args
    }

    /// Theme-respecting EPUB 3 stylesheet: never hardcodes page size, background, text color, or fixed pt font size.
    public nonisolated static func buildEPUBCSS(options: DocumentConversionOptions, language: String) -> String {
        let isCJK = language.lowercased().hasPrefix("zh") || language.lowercased().hasPrefix("ja")
        let indentCSS = (options.epubFirstLineIndent && isCJK)
            ? "p { text-indent: 2em; margin: 0.38em 0; text-align: justify; }"
            : "p { text-indent: 0; margin: 0.65em 0; }"
        let verticalCSS = options.epubVerticalWriting
            ? """
              html {
                  writing-mode: vertical-rl;
                  -webkit-writing-mode: vertical-rl;
                  -epub-writing-mode: vertical-rl;
              }
              """
            : ""
        let headingAlign = options.stylePreset == .academic ? "center" : "left"

        return """
        \(verticalCSS)
        body {
            line-height: 1.75;
            margin: 0 0.6em;
            word-wrap: break-word;
            overflow-wrap: break-word;
        }
        h1, h2, h3, h4 {
            text-align: \(headingAlign);
            text-indent: 0;
            line-height: 1.35;
            break-after: avoid;
            page-break-after: avoid;
        }
        h1 { font-size: 1.45em; margin: 1.2em 0 0.8em; }
        h2 { font-size: 1.22em; margin: 1.1em 0 0.6em; }
        h3 { font-size: 1.08em; margin: 0.9em 0 0.4em; }
        \(indentCSS)
        blockquote, li, td, th, figure, figcaption, .titlepage p, h1 + p.subtitle {
            text-indent: 0;
        }
        section.titlepage {
            text-align: center;
            margin-top: 25%;
        }
        section.titlepage p { text-indent: 0; text-align: center; }
        blockquote {
            margin: 0.8em 1em;
            padding-left: 0.9em;
            border-left: 3px solid rgba(127, 127, 127, 0.4);
            opacity: 0.9;
        }
        img {
            max-width: 100%;
            height: auto;
            display: block;
            margin: 0.8em auto;
        }
        figure {
            margin: 1.1em auto;
            text-align: center;
            break-inside: avoid;
            page-break-inside: avoid;
        }
        figure img {
            max-width: 100%;
            height: auto;
            border-radius: 4px;
            margin: 0 auto;
        }
        figcaption {
            font-size: 0.88em;
            opacity: 0.78;
            margin-top: 0.45em;
            line-height: 1.45;
            text-align: center;
            text-indent: 0;
        }
        pre {
            border: 1px solid rgba(127, 127, 127, 0.35);
            background: rgba(127, 127, 127, 0.12);
            border-radius: 6px;
            padding: 0.7em 0.9em;
            overflow-x: auto;
            white-space: pre-wrap;
            word-break: break-word;
        }
        code {
            font-family: "SF Mono", Menlo, Monaco, monospace;
            font-size: 0.9em;
            background: rgba(127, 127, 127, 0.12);
            padding: 0.08em 0.3em;
            border-radius: 4px;
        }
        pre code { background: transparent; padding: 0; }
        table {
            border-collapse: collapse;
            width: 100%;
            margin: 1em 0;
            font-size: 0.94em;
        }
        th, td {
            border: 1px solid rgba(127, 127, 127, 0.35);
            padding: 0.4em 0.6em;
            text-align: left;
            vertical-align: top;
        }
        th { background: rgba(127, 127, 127, 0.14); font-weight: 600; }
        hr { border: none; border-top: 1px solid rgba(127, 127, 127, 0.35); margin: 1.4em 0; }
        """
    }

    public nonisolated static func buildCSS(options: DocumentConversionOptions) -> String {
        let fontSize = max(9, min(16, options.fontSizePt))
        let margin = max(8, min(36, options.marginMillimeters))
        let pageSize = options.paperSize.cssPageSize

        let baseCommon = """
        @page {
            size: \(pageSize);
            margin: \(margin)mm;
        }
        * { box-sizing: border-box; }
        body {
            font-size: \(fontSize)pt;
            color: #1c1c1e;
            background: #ffffff;
            margin: 0;
            padding: 0;
            word-wrap: break-word;
            overflow-wrap: break-word;
        }
        img {
            max-width: 100%;
            height: auto;
            display: block;
            margin: 0.9em auto;
        }
        h1, h2, h3, h4 {
            break-after: avoid;
            page-break-after: avoid;
            line-height: 1.3;
        }
        pre, blockquote, table, figure {
            break-inside: avoid;
            page-break-inside: avoid;
        }
        code {
            font-family: "SF Mono", Menlo, Monaco, monospace;
            font-size: 0.9em;
            background: #f3f4f6;
            padding: 0.1em 0.35em;
            border-radius: 4px;
        }
        pre {
            background: #f5f5f7;
            border: 1px solid #e5e5ea;
            border-radius: 6px;
            padding: 0.8em 1em;
            overflow-x: auto;
            white-space: pre-wrap;
            word-break: break-word;
        }
        pre code {
            background: transparent;
            padding: 0;
        }
        table {
            border-collapse: collapse;
            width: 100%;
            margin: 1em 0;
            font-size: 0.94em;
        }
        th, td {
            border: 1px solid #d1d1d6;
            padding: 0.45em 0.65em;
            text-align: left;
            vertical-align: top;
        }
        th {
            background: #f2f2f7;
            font-weight: 600;
        }
        a { color: #0055cc; text-decoration: none; }
        hr { border: none; border-top: 1px solid #d1d1d6; margin: 1.5em 0; }
        #TOC, nav#TOC {
            border: 1px solid #e5e5ea;
            background: #fafafa;
            padding: 0.8em 1.2em;
            border-radius: 6px;
            margin-bottom: 1.5em;
        }
        """

        let lineHeight = options.pdfLineSpacing.cssValue
        switch options.stylePreset {
        case .print:
            return baseCommon + """
            body {
                font-family: "Songti SC", "STSong", Georgia, "Noto Serif CJK SC", serif;
                line-height: \(lineHeight);
                text-align: justify;
                orphans: 2;
                widows: 2;
                font-kerning: normal;
            }
            h1 { font-size: 1.85em; border-bottom: 1px solid #d1d1d6; padding-bottom: 0.3em; margin: 0.8em 0 0.6em; }
            h2 { font-size: 1.4em; margin: 1.2em 0 0.5em; }
            h3 { font-size: 1.15em; margin: 1em 0 0.4em; }
            p { margin: 0.65em 0; }
            blockquote {
                border-left: 3px solid #8e8e93;
                margin: 0.9em 0;
                padding: 0.25em 0 0.25em 1em;
                color: #48484a;
            }
            """
        case .academic:
            return baseCommon + """
            body {
                font-family: "Times New Roman", "Songti SC", "STSong", serif;
                line-height: \(lineHeight);
                text-align: justify;
                orphans: 2;
                widows: 2;
                font-kerning: normal;
            }
            h1 { font-size: 1.6em; text-align: center; margin: 0.6em 0 0.7em; }
            h2 { font-size: 1.25em; margin: 1.1em 0 0.4em; }
            h3 { font-size: 1.08em; margin: 0.9em 0 0.3em; font-weight: 600; }
            p { margin: 0.5em 0; }
            th, td { border-left: none; border-right: none; border-top: 1px solid #3a3a3c; border-bottom: 1px solid #c7c7cc; }
            blockquote {
                border-left: 2px solid #3a3a3c;
                margin: 0.8em 1em;
                padding: 0.2em 0.9em;
                color: #3a3a3c;
                font-style: italic;
            }
            """
        case .notes:
            return baseCommon + """
            body {
                font-family: -apple-system, "PingFang SC", "SF Pro Text", "Helvetica Neue", sans-serif;
                line-height: \(lineHeight);
                orphans: 2;
                widows: 2;
                font-kerning: normal;
            }
            h1 { font-size: 1.75em; font-weight: 700; margin: 0.6em 0 0.5em; }
            h2 { font-size: 1.32em; font-weight: 600; margin: 1.1em 0 0.4em; color: #1d1d1f; }
            h3 { font-size: 1.1em; font-weight: 600; margin: 0.9em 0 0.3em; color: #3a3a3c; }
            p { margin: 0.55em 0; }
            blockquote {
                border-left: 4px solid #e0a800;
                background: #fffbeb;
                margin: 0.85em 0;
                padding: 0.55em 0.9em;
                border-radius: 0 6px 6px 0;
                color: #3a3a3c;
            }
            """
        }
    }

    public nonisolated static func escapeHTML(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    public nonisolated static func wrapHTMLDocument(bodyHTML: String, title: String, css: String) -> String {
        let escapedTitle = escapeHTML(title)
        return """
        <!DOCTYPE html>
        <html lang="zh-Hans">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title>\(escapedTitle)</title>
        <style>
        \(css)
        </style>
        </head>
        <body>
        \(bodyHTML)
        </body>
        </html>
        """
    }

    /// Lightweight pure-Swift Markdown → HTML fragment converter used when Pandoc is unavailable.
    public nonisolated static func fallbackMarkdownToHTML(_ markdown: String, title: String) -> String {
        let lines = markdown.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var htmlLines: [String] = []
        var inCodeBlock = false
        var codeBuffer: [String] = []
        var inUL = false
        var inOL = false

        func closeLists() {
            if inUL { htmlLines.append("</ul>"); inUL = false }
            if inOL { htmlLines.append("</ol>"); inOL = false }
        }

        func formatInline(_ raw: String) -> String {
            var s = escapeHTML(raw)
            // Inline code first using simple split/replace
            s = replaceRegex(s, pattern: "`([^`]+)`", template: "<code>$1</code>")
            // Images ![alt](url) must run BEFORE links [label](url)
            s = replaceRegex(s, pattern: "!\\[([^\\]]*)\\]\\(([^)\\s]+)\\)", template: "<img src=\"$2\" alt=\"$1\">")
            // Links [label](url)
            s = replaceRegex(s, pattern: "\\[([^\\]]+)\\]\\(([^)\\s]+)\\)", template: "<a href=\"$2\">$1</a>")
            // Bold **text**
            s = replaceRegex(s, pattern: "\\*\\*([^*]+)\\*\\*", template: "<strong>$1</strong>")
            // Italic *text*
            s = replaceRegex(s, pattern: "(?<!\\*)\\*([^*]+)\\*(?!\\*)", template: "<em>$1</em>")
            return s
        }

        for line in lines {
            if line.hasPrefix("```") {
                if inCodeBlock {
                    htmlLines.append("<pre><code>\(escapeHTML(codeBuffer.joined(separator: "\n")))</code></pre>")
                    codeBuffer.removeAll()
                    inCodeBlock = false
                } else {
                    closeLists()
                    inCodeBlock = true
                }
                continue
            }
            if inCodeBlock {
                codeBuffer.append(line)
                continue
            }

            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                closeLists()
                continue
            }
            if trimmed == "---" || trimmed == "***" || trimmed == "___" {
                closeLists()
                htmlLines.append("<hr>")
                continue
            }
            if let match = trimmed.range(of: #"^(#{1,6})\s+(.+)$"#, options: .regularExpression) {
                closeLists()
                let content = String(trimmed[match])
                let level = content.prefix(while: { $0 == "#" }).count
                let headingText = content.dropFirst(level).trimmingCharacters(in: .whitespaces)
                htmlLines.append("<h\(level)>\(formatInline(headingText))</h\(level)>")
                continue
            }
            if trimmed.hasPrefix("> ") || trimmed == ">" {
                closeLists()
                let quoteText = trimmed.hasPrefix("> ") ? String(trimmed.dropFirst(2)) : ""
                htmlLines.append("<blockquote><p>\(formatInline(quoteText))</p></blockquote>")
                continue
            }
            if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
                if inOL { htmlLines.append("</ol>"); inOL = false }
                if !inUL { htmlLines.append("<ul>"); inUL = true }
                htmlLines.append("<li>\(formatInline(String(trimmed.dropFirst(2))))</li>")
                continue
            }
            if let olRange = trimmed.range(of: #"^\d+\.\s+"#, options: .regularExpression) {
                if inUL { htmlLines.append("</ul>"); inUL = false }
                if !inOL { htmlLines.append("<ol>"); inOL = true }
                htmlLines.append("<li>\(formatInline(String(trimmed[olRange.upperBound...])))</li>")
                continue
            }
            closeLists()
            htmlLines.append("<p>\(formatInline(trimmed))</p>")
        }

        if inCodeBlock && !codeBuffer.isEmpty {
            htmlLines.append("<pre><code>\(escapeHTML(codeBuffer.joined(separator: "\n")))</code></pre>")
        }
        closeLists()

        if htmlLines.isEmpty {
            return "<p>\(escapeHTML(title))</p>"
        }
        return htmlLines.joined(separator: "\n")
    }

    private nonisolated static func replaceRegex(_ input: String, pattern: String, template: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return input }
        let range = NSRange(input.startIndex..<input.endIndex, in: input)
        return regex.stringByReplacingMatches(in: input, range: range, withTemplate: template)
    }

    /// Computes smart vertical page slices snapping breaks before blocks or orphan headings that would otherwise straddle a boundary.
    public nonisolated static func computePageSlices(
        totalHeight: CGFloat,
        pageHeight: CGFloat,
        blockBounds: [(top: CGFloat, bottom: CGFloat)],
        headingTops: [CGFloat] = []
    ) -> [(top: CGFloat, height: CGFloat)] {
        let safeTotal = max(1, totalHeight)
        let safePage = max(1, pageHeight)
        guard safeTotal > safePage + 1 else {
            return [(top: 0, height: safeTotal)]
        }

        let sortedBlocks = blockBounds
            .filter { $0.bottom > $0.top + 1 && $0.top >= 0 && $0.top < safeTotal }
            .sorted { $0.top == $1.top ? $0.bottom < $1.bottom : $0.top < $1.top }
        let sortedHeadings = headingTops.sorted()

        var slices: [(top: CGFloat, height: CGFloat)] = []
        var cursor: CGFloat = 0

        while cursor < safeTotal - 0.5 {
            let maxEnd = min(safeTotal, cursor + safePage)
            if maxEnd >= safeTotal - 0.5 {
                slices.append((top: cursor, height: safeTotal - cursor))
                break
            }

            var breakY = maxEnd
            let minAcceptableBreak = cursor + safePage * 0.45

            // Find the earliest straddling block whose height fits within one page and starts after minAcceptableBreak.
            var bestCandidate: CGFloat? = nil
            for block in sortedBlocks {
                if block.top < maxEnd && block.bottom > maxEnd {
                    let blockHeight = block.bottom - block.top
                    if blockHeight <= safePage * 0.95 && block.top >= minAcceptableBreak {
                        if bestCandidate == nil || block.top < bestCandidate! {
                            bestCandidate = block.top
                        }
                    }
                }
            }
            if let candidate = bestCandidate {
                breakY = candidate
            }

            // Avoid leaving an orphan heading in the bottom 12% of a page with little room for its first paragraph.
            let orphanZoneStart = max(minAcceptableBreak, maxEnd - safePage * 0.12)
            if let orphanHeading = sortedHeadings.last(where: { $0 >= orphanZoneStart && $0 < breakY }) {
                breakY = orphanHeading
            }

            let height = max(1, breakY - cursor)
            slices.append((top: cursor, height: height))
            cursor = breakY
        }

        return slices
    }

    /// Standalone entry point used by both service execution and smoke tests.
    public static func renderHTMLFileToPDF(
        htmlFileURL: URL,
        readAccessURL: URL,
        outputURL: URL,
        options: DocumentConversionOptions,
        documentTitle: String = ""
    ) async throws {
        let renderer = WebKitPDFRenderer()
        try await renderer.renderFileURL(
            htmlFileURL,
            readAccessURL: readAccessURL,
            outputURL: outputURL,
            options: options,
            documentTitle: documentTitle
        )
    }

    // MARK: - Queue Management

    public func addInputs(_ urls: [URL]) {
        let collected = Self.collectSupportedInputs(from: urls)
        appendCollectedInputs(collected)
    }

    public func addInputsAsync(_ urls: [URL], onComplete: (@MainActor () -> Void)? = nil) {
        guard !urls.isEmpty else {
            onComplete?()
            return
        }
        let hasDirectoryOrBundle = urls.contains { url in
            if url.pathExtension.lowercased() == "rtfd" { return true }
            return (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        }
        if !hasDirectoryOrBundle {
            addInputs(urls)
            onComplete?()
            return
        }
        Task.detached(priority: .userInitiated) {
            let collected = Self.collectSupportedInputs(from: urls)
            let probed = collected.map { url in (url, Self.probeFile(at: url)) }
            await MainActor.run { [weak self] in
                self?.appendCollectedInputs(probed)
                onComplete?()
            }
        }
    }

    private func appendCollectedInputs(_ collected: [URL]) {
        guard !collected.isEmpty else { return }
        let existingPaths = Set(items.map { $0.inputURL.standardizedFileURL.path })
        var addedIDs: [(UUID, URL)] = []
        for url in collected {
            let std = url.standardizedFileURL.path
            guard !existingPaths.contains(std) else { continue }
            let item = DocumentConversionItem(inputURL: url)
            items.append(item)
            addedIDs.append((item.id, url))
        }
        let pyPaths = pdfConverterPaths()
        for (id, url) in addedIDs {
            let isPDF = url.pathExtension.lowercased() == "pdf"
            Task.detached(priority: .utility) {
                let info = Self.probeFile(at: url)
                let pdfReport: PDFInspectionReport? = isPDF
                    ? PDFDocumentInspector.inspectPDF(at: url, pythonPath: pyPaths?.pythonPath, scriptPath: pyPaths?.scriptPath)
                    : nil
                await MainActor.run { [weak self] in
                    guard let self, let idx = self.items.firstIndex(where: { $0.id == id }) else { return }
                    self.items[idx].probe = info
                    if let pdfReport {
                        self.items[idx].pdfInspection = pdfReport
                    }
                }
            }
        }
    }

    private func appendCollectedInputs(_ probed: [(URL, DocumentProbeInfo?)]) {
        guard !probed.isEmpty else { return }
        let existingPaths = Set(items.map { $0.inputURL.standardizedFileURL.path })
        let pyPaths = pdfConverterPaths()
        for (url, info) in probed {
            let std = url.standardizedFileURL.path
            guard !existingPaths.contains(std) else { continue }
            var item = DocumentConversionItem(inputURL: url)
            item.probe = info
            let itemID = item.id
            items.append(item)
            if url.pathExtension.lowercased() == "pdf" {
                Task.detached(priority: .utility) {
                    let report = PDFDocumentInspector.inspectPDF(at: url, pythonPath: pyPaths?.pythonPath, scriptPath: pyPaths?.scriptPath)
                    await MainActor.run { [weak self] in
                        guard let self, let idx = self.items.firstIndex(where: { $0.id == itemID }) else { return }
                        self.items[idx].pdfInspection = report
                    }
                }
            }
        }
    }

    public func removeItem(id: UUID) {
        if isRunning, let idx = items.firstIndex(where: { $0.id == id }), items[idx].status.isBusy {
            cancelItem(id: id)
        }
        items.removeAll { $0.id == id }
    }

    public func clearCompleted() {
        items.removeAll { $0.status.isCompleted }
    }

    public func clearAll() {
        cancelAll()
        items.removeAll()
    }

    public func cancelItem(id: UUID) {
        cancelledItemIDs.insert(id)
        if let idx = items.firstIndex(where: { $0.id == id }) {
            if items[idx].status.isBusy {
                activeProcess?.terminate()
            }
            if !items[idx].status.isCompleted {
                items[idx].status = .cancelled
            }
        }
    }

    public func cancelAll() {
        for item in items where !item.status.isCompleted {
            cancelledItemIDs.insert(item.id)
        }
        activeProcess?.terminate()
        runTask?.cancel()
        for idx in items.indices where !items[idx].status.isCompleted {
            items[idx].status = .cancelled
        }
        isRunning = false
    }

    public func shutdownSynchronously() {
        activeProcess?.terminate()
        runTask?.cancel()
        activeProcess = nil
        isRunning = false
    }

    // MARK: - Presets

    public func saveCustomPreset(name: String, options: DocumentConversionOptions) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let preset = DocumentConversionPreset(
            id: "custom-\(UUID().uuidString.prefix(8))",
            nameZh: trimmed,
            nameEn: trimmed,
            icon: "bookmark.fill",
            isBuiltIn: false,
            options: options
        )
        customPresets.append(preset)
        persistCustomPresets()
    }

    public func deleteCustomPreset(id: String) {
        customPresets.removeAll { $0.id == id }
        persistCustomPresets()
    }

    private func loadCustomPresets() -> [DocumentConversionPreset] {
        guard let data = defaults.data(forKey: Self.customPresetsDefaultsKey),
              let decoded = try? JSONDecoder().decode([DocumentConversionPreset].self, from: data) else {
            return []
        }
        return decoded
    }

    private func persistCustomPresets() {
        if let data = try? JSONEncoder().encode(customPresets) {
            defaults.set(data, forKey: Self.customPresetsDefaultsKey)
        }
    }

    // MARK: - Batch Conversion Execution

    public func startConversion(
        options: DocumentConversionOptions,
        context: DocumentConversionRuntimeContext? = nil,
        lang: AppLanguage = .zhHans,
        playSound: Bool = true
    ) {
        guard !isRunning else { return }
        let isLite = context?.isLite ?? false
        let ocrBasePath = isLite ? nil : context?.settings.ocrBasePath
        refreshToolAvailability(ocrBasePath: ocrBasePath)

        let pendingIDs = items.compactMap { item -> UUID? in
            switch item.status {
            case .queued, .failed, .cancelled: item.id
            default: nil
            }
        }
        guard !pendingIDs.isEmpty else { return }

        cancelledItemIDs.removeAll()
        isRunning = true
        let optsSnapshot = options
        let pandocBin = pandocPath
        let typstBin = typstPath
        let textutilBin = textutilPath
        let hasMarkItDown = isMarkItDownAvailable
        let hasDocling = isDoclingAvailable
        let blueprint = PipelineBlueprintFactory.documentConvert(
            settings: context?.settings ?? AppSettings(),
            options: optsSnapshot,
            isLite: isLite,
            pandocReady: pandocBin != nil,
            typstReady: typstBin != nil,
            lang: lang
        )
        telemetry?.beginRun(.documentConvert, blueprint: blueprint, inputCount: pendingIDs.count)

        runTask = Task { @MainActor [weak self] in
            guard let self else { return }
            var successCount = 0
            var lastErrorMsg: String?
            for id in pendingIDs {
                if Task.isCancelled || self.cancelledItemIDs.contains(id) {
                    self.markItemStatus(id, .cancelled)
                    continue
                }
                guard let idx = self.items.firstIndex(where: { $0.id == id }) else { continue }
                let inputURL = self.items[idx].inputURL
                let resolvedTargetLang = optsSnapshot.useCustomTargetLanguage ? optsSnapshot.targetLanguage : context?.settings.translationTargetLang
                let outputURL = Self.resolveOutputURL(for: inputURL, options: optsSnapshot, resolvedTargetLanguage: resolvedTargetLang)
                let start = Date()

                do {
                    let planResult = Self.resolvePlan(
                        inputExtension: inputURL.pathExtension,
                        options: optsSnapshot,
                        hasPandoc: pandocBin != nil,
                        hasTypst: typstBin != nil,
                        isLite: isLite,
                        hasMarkItDown: hasMarkItDown,
                        hasDocling: hasDocling
                    )
                    let plan = try planResult.get()
                    let itemSourceKind = DocumentSourceKind.infer(fromExtension: inputURL.pathExtension)
                    let itemBP = PipelineBlueprintFactory.documentConvert(
                        settings: context?.settings ?? AppSettings(),
                        options: optsSnapshot,
                        isLite: isLite,
                        pandocReady: pandocBin != nil,
                        typstReady: typstBin != nil,
                        sourceKind: itemSourceKind,
                        lang: lang
                    )
                    let initialStage: PipelineStageID = itemSourceKind == .pdf ? .docInspect : .docParse
                    self.markItemStatus(id, .converting(stage: plan.route.badgeLabel(lang)))
                    self.telemetry?.beginRun(.documentConvert, blueprint: itemBP, inputCount: pendingIDs.count)
                    self.telemetry?.enterStage(.documentConvert, stage: initialStage, blueprint: itemBP, progress: 0.15, detail: inputURL.lastPathComponent)

                    let (effectiveRoute, report) = try await self.executePlan(
                        itemID: id,
                        plan: plan,
                        sourceKind: itemSourceKind,
                        blueprint: itemBP,
                        inputURL: inputURL,
                        outputURL: outputURL,
                        options: optsSnapshot,
                        context: context,
                        lang: lang,
                        pandocPath: pandocBin,
                        typstPath: typstBin,
                        textutilPath: textutilBin
                    )

                    let elapsedMs = max(1, Int(Date().timeIntervalSince(start) * 1000))
                    let size = Self.fileSize(at: outputURL)
                    self.markItemCompleted(
                        id,
                        outputURL: outputURL,
                        outputSizeBytes: size,
                        elapsedMs: elapsedMs,
                        route: effectiveRoute,
                        qualityReport: report
                    )
                    successCount += 1
                    DiagnosticSessionStore.shared.record(
                        level: .info,
                        domain: .uiUpdatesAndLAN,
                        source: "DocumentConverterService",
                        message: "Converted \(inputURL.lastPathComponent) -> \(outputURL.lastPathComponent) via \(effectiveRoute.rawValue) (\(elapsedMs) ms, \(size) B)"
                    )
                } catch is CancellationError {
                    self.markItemStatus(id, .cancelled)
                } catch let err as DocumentConverterError {
                    if case .cancelled = err {
                        self.markItemStatus(id, .cancelled)
                    } else {
                        lastErrorMsg = err.localizedMessage(lang)
                        self.markItemStatus(id, .failed(err.localizedMessage(lang)))
                        DiagnosticSessionStore.shared.record(
                            level: .error,
                            domain: .uiUpdatesAndLAN,
                            source: "DocumentConverterService",
                            message: "Failed \(inputURL.lastPathComponent): \(err.localizedMessage(.en))"
                        )
                    }
                } catch {
                    lastErrorMsg = error.localizedDescription
                    self.markItemStatus(id, .failed(error.localizedDescription))
                    DiagnosticSessionStore.shared.record(
                        level: .error,
                        domain: .uiUpdatesAndLAN,
                        source: "DocumentConverterService",
                        message: "Failed \(inputURL.lastPathComponent): \(error.localizedDescription)"
                    )
                }
            }

            self.activeProcess = nil
            self.isRunning = false
            self.runTask = nil
            if successCount > 0 {
                self.telemetry?.finishRun(.documentConvert, blueprint: blueprint, outputCount: successCount)
                if playSound {
                    SoundFeedbackService.shared.play(.ocrComplete, enabled: true)
                }
            } else if let lastErrorMsg {
                self.telemetry?.failStage(.documentConvert, stage: .docExport, message: lastErrorMsg)
            } else {
                self.telemetry?.reset(.documentConvert)
            }
        }
    }

    private func executePlan(
        itemID: UUID,
        plan: DocumentConversionPlan,
        sourceKind: DocumentSourceKind,
        blueprint: PipelineBlueprint,
        inputURL: URL,
        outputURL: URL,
        options: DocumentConversionOptions,
        context: DocumentConversionRuntimeContext?,
        lang: AppLanguage,
        pandocPath: String?,
        typstPath: String?,
        textutilPath: String?
    ) async throws -> (DocumentRouteKind, DocumentConversionQualityReport) {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("picktype_doc_\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        try fm.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)

        switch plan.route {
        case .pdfKitText, .picktypeVLM, .markitdown, .docling, .aiPipeline:
            return try await executeStagedLayer3Pipeline(
                itemID: itemID,
                initialRoute: plan.route,
                sourceKind: sourceKind,
                blueprint: blueprint,
                inputURL: inputURL,
                outputURL: outputURL,
                options: options,
                context: context,
                lang: lang,
                tempDir: tempDir,
                pandocPath: pandocPath,
                typstPath: typstPath,
                textutilPath: textutilPath
            )
        default:
            var report = DocumentConversionQualityReport()
            if sourceKind == .plainText {
                telemetry?.enterStage(.documentConvert, stage: .docClean, blueprint: blueprint, progress: 0.40, detail: inputURL.lastPathComponent)
            }
            try await executeDirectLayer12(
                route: plan.route,
                inputURL: inputURL,
                originalInputURL: inputURL,
                outputURL: outputURL,
                options: options,
                tempDir: tempDir,
                pandocPath: pandocPath,
                typstPath: typstPath,
                textutilPath: textutilPath,
                lang: lang,
                qualityReport: &report
            )
            telemetry?.enterStage(.documentConvert, stage: .docExport, blueprint: blueprint, progress: 0.90, detail: options.outputFormat.shortBadge)
            return (plan.route, report)
        }
    }

    private func executeStagedLayer3Pipeline(
        itemID: UUID,
        initialRoute: DocumentRouteKind,
        sourceKind: DocumentSourceKind,
        blueprint: PipelineBlueprint,
        inputURL: URL,
        outputURL: URL,
        options: DocumentConversionOptions,
        context: DocumentConversionRuntimeContext?,
        lang: AppLanguage,
        tempDir: URL,
        pandocPath: String?,
        typstPath: String?,
        textutilPath: String?
    ) async throws -> (DocumentRouteKind, DocumentConversionQualityReport) {
        let ext = inputURL.pathExtension.lowercased()
        let isLite = context?.isLite ?? true
        var effectiveRoute = initialRoute
        var report = DocumentConversionQualityReport()
        let fileMeta = PlainTextBookStructurer.extractFilenameMetadata(from: inputURL)
        var detectedTitle: String? = fileMeta.title
        var detectedAuthor: String? = fileMeta.author
        var detectedLanguage: String? = nil
        var detectedSplitLevel: Int? = nil
        var resolvedCoverOverride: URL? = nil

        // Stage 1: Extract Markdown (+ staged media directory shared across VLM / PyMuPDF / Swift / Pandoc)
        let stagedMediaDir = tempDir.appendingPathComponent("media", isDirectory: true)
        var markdown = ""
        switch initialRoute {
        case .markitdown, .docling:
            guard let ocrBasePath = context?.settings.ocrBasePath, !isLite else {
                throw DocumentConverterError.toolMissing(initialRoute.rawValue)
            }
            let expanded = (ocrBasePath as NSString).expandingTildeInPath
            let pyPath = URL(fileURLWithPath: expanded, isDirectory: true).appendingPathComponent(".venv/bin/python").path
            let scriptPath = URL(fileURLWithPath: expanded, isDirectory: true).appendingPathComponent("doc_parser.py").path
            let outMD = tempDir.appendingPathComponent("extracted.md")
            telemetry?.enterStage(.documentConvert, stage: sourceKind == .pdf ? .docExtract : .docParse, blueprint: blueprint, progress: 0.25, detail: initialRoute.badgeLabel(lang))
            markItemStatus(itemID, .converting(stage: L10n.t("解析文档 (\(initialRoute.badgeLabel(lang)))…", "Parsing (\(initialRoute.badgeLabel(lang)))…", lang)))
            try await runProcess(
                executable: pyPath,
                arguments: [scriptPath, "--framework", initialRoute.rawValue, "--file", inputURL.path, "--out", outMD.path],
                toolName: initialRoute.rawValue
            )
            markdown = (try? TextEncodingDetector.readTextFile(at: outMD).text) ?? ""

        case .picktypeVLM:
            telemetry?.enterStage(.documentConvert, stage: sourceKind == .pdf ? .docExtract : .docParse, blueprint: blueprint, progress: 0.25, detail: L10n.t("视觉版面", "Vision Layout", lang))
            markdown = try await extractWithPicktypeVLM(
                itemID: itemID,
                inputURL: inputURL,
                options: options,
                context: context,
                mediaDir: options.extractMedia ? stagedMediaDir : nil,
                lang: lang
            )
            if options.extractMedia,
               let files = try? FileManager.default.contentsOfDirectory(atPath: stagedMediaDir.path) {
                report.imagesExtracted += files.filter { !$0.hasPrefix(".") }.count
            }

        case .pdfKitText:
            let itemSnapshot = items.first(where: { $0.id == itemID })
            let pyPaths = isLite ? nil : pdfConverterPaths(overrideBasePath: context?.settings.ocrBasePath)
            let inspection: PDFInspectionReport = {
                if let existing = itemSnapshot?.pdfInspection {
                    return existing
                }
                return PDFDocumentInspector.inspectPDF(at: inputURL, pythonPath: pyPaths?.pythonPath, scriptPath: pyPaths?.scriptPath)
            }()
            if let idx = items.firstIndex(where: { $0.id == itemID }), items[idx].pdfInspection == nil {
                items[idx].pdfInspection = inspection
            }

            let actionChoice = itemSnapshot?.pdfActionChoice
            let autoOCREnabled = context?.settings.docConvertAutoOCRMissingPages ?? false
            var pageOverrides: [Int: String] = [:]

            // Targeted OCR re-run on abnormal or missing pages
            let pagesToOCR: [Int] = {
                if actionChoice == .reOCRAbnormalPages {
                    return inspection.abnormalPages
                }
                if actionChoice == nil && autoOCREnabled && !inspection.emptyPages.isEmpty {
                    return inspection.emptyPages
                }
                return []
            }()

            if !pagesToOCR.isEmpty {
                let cpuOnly = context?.settings.computeDeviceMode == .cpuOnly
                markItemStatus(itemID, .converting(stage: L10n.t("补跑异常页 OCR (0/\(pagesToOCR.count))…", "Re-OCR abnormal pages (0/\(pagesToOCR.count))…", lang)))
                let detailedOverrides = await PDFDocumentInspector.ocrAbnormalPagesDetailed(
                    at: inputURL,
                    pages: pagesToOCR,
                    cpuOnly: cpuOnly
                ) { [weak self] done, total in
                    Task { @MainActor [weak self] in
                        self?.markItemStatus(itemID, .converting(stage: L10n.t("补跑异常页 OCR (\(done)/\(total))…", "Re-OCR abnormal pages (\(done)/\(total))…", lang)))
                    }
                }
                pageOverrides = detailedOverrides.mapValues(\.text)
                report.reOCRdPagesCount = pageOverrides.count

                // Optional side-save lossless repaired dual-layer PDF (Full only; never overwrites source)
                if !isLite && options.pdfSaveRepairedSearchablePDF && !detailedOverrides.isEmpty,
                   let pyPaths {
                    let builderPath = URL(fileURLWithPath: pyPaths.scriptPath)
                        .deletingLastPathComponent()
                        .appendingPathComponent("searchable_pdf_builder.py").path
                    if FileManager.default.fileExists(atPath: builderPath) {
                        let outDir = outputURL.deletingLastPathComponent()
                        let stem = inputURL.deletingPathExtension().lastPathComponent
                        var repairedURL = outDir.appendingPathComponent("\(stem)_ocr.pdf")
                        if repairedURL.standardizedFileURL == inputURL.standardizedFileURL {
                            repairedURL = outDir.appendingPathComponent("\(stem)_repaired_ocr.pdf")
                        }
                        let jsonURL = tempDir.appendingPathComponent("repaired_ocr.json")
                        let pagesArray: [[String: Any]] = detailedOverrides.values
                            .sorted { $0.page < $1.page }
                            .map { pg in
                                let lineItems: [[String: Any]] = pg.lines.map { ln in
                                    [
                                        "text": ln.text,
                                        "bbox": [ln.minY * 1000.0, ln.minX * 1000.0, ln.maxY * 1000.0, ln.maxX * 1000.0],
                                    ]
                                }
                                return [
                                    "page": pg.page,
                                    "width": pg.width,
                                    "height": pg.height,
                                    "lines": lineItems,
                                ]
                            }
                        if let jsonData = try? JSONSerialization.data(withJSONObject: ["pages": pagesArray]) {
                            try? jsonData.write(to: jsonURL)
                            let csvPages = detailedOverrides.keys.sorted().map(String.init).joined(separator: ",")
                            do {
                                _ = try await runProcessCapturingStdout(
                                    executable: pyPaths.pythonPath,
                                    arguments: [builderPath, "--source", inputURL.path, "--json", jsonURL.path, "--out", repairedURL.path, "--pages", csvPages],
                                    toolName: "searchable_pdf_builder"
                                )
                                report.repairedSearchablePDFPath = repairedURL.lastPathComponent
                            } catch {
                                report.warnings.append(L10n.t(
                                    "修复版双层 PDF 保存失败：\(error.localizedDescription)",
                                    "Could not save repaired searchable PDF: \(error.localizedDescription)",
                                    lang
                                ))
                            }
                        }
                    }
                }
            }

            if Task.isCancelled || cancelledItemIDs.contains(itemID) {
                throw DocumentConverterError.cancelled
            }

            telemetry?.completeStage(
                .documentConvert,
                stage: .docInspect,
                summary: L10n.t("健康度 \(inspection.healthScore) · \(inspection.pageCount) 页", "Health \(inspection.healthScore) · \(inspection.pageCount)p", lang)
            )
            telemetry?.enterStage(.documentConvert, stage: .docExtract, blueprint: blueprint, progress: 0.30, detail: inputURL.lastPathComponent)
            var usedExtractEngineLabel = isLite ? "PDFKit" : "PyMuPDF"

            if pagesToOCR.isEmpty,
               actionChoice != .deepCleanTextLayer,
               options.parseFramework == .auto,
               inspection.verdict == .scannedUnOCRd,
               !isLite,
               context?.mlxManager != nil {
                effectiveRoute = .picktypeVLM
                usedExtractEngineLabel = L10n.t("视觉版面 VLM", "Vision Layout VLM", lang)
                markdown = try await extractWithPicktypeVLM(
                    itemID: itemID,
                    inputURL: inputURL,
                    options: options,
                    context: context,
                    mediaDir: options.extractMedia ? stagedMediaDir : nil,
                    lang: lang
                )
                if options.extractMedia,
                   let files = try? FileManager.default.contentsOfDirectory(atPath: stagedMediaDir.path) {
                    report.imagesExtracted += files.filter { !$0.hasPrefix(".") }.count
                }
            } else if !isLite, let pyPaths, isPyMuPDFAvailable || FileManager.default.fileExists(atPath: pyPaths.scriptPath) {
                markItemStatus(itemID, .converting(stage: L10n.t("坐标级解析 PDF…", "Extracting PDF with coordinates…", lang)))
                let extractedMDURL = tempDir.appendingPathComponent("pdf_extracted.md")
                var pyArgs = [pyPaths.scriptPath, "--extract", inputURL.path, "--out", extractedMDURL.path, "--mark-ambiguous-breaks"]
                if options.skipHeadersFooters {
                    pyArgs.append("--skip-headers-footers")
                }
                if options.extractMedia {
                    pyArgs.append(contentsOf: ["--media-dir", stagedMediaDir.path])
                }
                if options.pdfEmbedFullPagePhotoPlates {
                    pyArgs.append("--embed-photo-plates")
                }
                if !pageOverrides.isEmpty {
                    let overrideURL = tempDir.appendingPathComponent("ocr_overrides.json")
                    let dict = Dictionary(uniqueKeysWithValues: pageOverrides.map { (String($0.key), $0.value) })
                    if let data = try? JSONSerialization.data(withJSONObject: dict) {
                        try? data.write(to: overrideURL)
                        pyArgs.append(contentsOf: ["--ocr-override-json", overrideURL.path])
                    }
                }
                do {
                    let stdoutText = try await runProcessCapturingStdout(executable: pyPaths.pythonPath, arguments: pyArgs, toolName: "pdf_converter")
                    markdown = (try? TextEncodingDetector.readTextFile(at: extractedMDURL).text) ?? ""
                    if let data = stdoutText.data(using: .utf8),
                       let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                        report.headersRemoved += (obj["headers_removed"] as? Int) ?? 0
                        report.imagesExtracted += (obj["images_extracted"] as? Int) ?? 0
                        report.captionsBound += (obj["captions_bound"] as? Int) ?? 0
                        report.photoPlatesEmbedded += (obj["photo_plates_embedded"] as? Int) ?? 0
                        let skippedPlates = (obj["skipped_photo_plates"] as? Int) ?? 0
                        if skippedPlates > 0 && !options.pdfEmbedFullPagePhotoPlates {
                            report.warnings.append(L10n.t(
                                "已跳过 \(skippedPlates) 页整页照片图版（可在解析设置开启整页嵌入）",
                                "Skipped \(skippedPlates) full-page photo plate(s); enable plate embedding in Parse settings.",
                                lang
                            ))
                        }
                    }
                } catch {
                    usedExtractEngineLabel = "PDFKit"
                    let fallback = PDFDocumentInspector.extractPDFWithCoordinatesSwift(
                        at: inputURL,
                        skipHeadersFooters: options.skipHeadersFooters,
                        pageOverrides: pageOverrides,
                        mediaDir: options.extractMedia ? stagedMediaDir : nil,
                        embedPhotoPlates: options.pdfEmbedFullPagePhotoPlates,
                        photoPlatePages: Set(inspection.photoPlatePages)
                    )
                    markdown = fallback.markdown
                    report.headersRemoved += fallback.headersRemoved
                    if options.extractMedia,
                       let files = try? FileManager.default.contentsOfDirectory(atPath: stagedMediaDir.path) {
                        report.imagesExtracted += files.filter { !$0.hasPrefix(".") }.count
                    }
                }
            } else {
                usedExtractEngineLabel = "PDFKit"
                markItemStatus(itemID, .converting(stage: L10n.t("提取 PDF 文本…", "Extracting PDF text…", lang)))
                let extracted = PDFDocumentInspector.extractPDFWithCoordinatesSwift(
                    at: inputURL,
                    skipHeadersFooters: options.skipHeadersFooters,
                    pageOverrides: pageOverrides,
                    mediaDir: options.extractMedia ? stagedMediaDir : nil,
                    embedPhotoPlates: options.pdfEmbedFullPagePhotoPlates,
                    photoPlatePages: Set(inspection.photoPlatePages)
                )
                markdown = extracted.markdown
                report.headersRemoved += extracted.headersRemoved
                if options.extractMedia,
                   let files = try? FileManager.default.contentsOfDirectory(atPath: stagedMediaDir.path) {
                    report.imagesExtracted += files.filter { !$0.hasPrefix(".") }.count
                }
            }

            telemetry?.completeStage(
                .documentConvert,
                stage: .docExtract,
                summary: report.imagesExtracted > 0
                    ? L10n.t("\(usedExtractEngineLabel) · 插图 \(report.imagesExtracted)", "\(usedExtractEngineLabel) · \(report.imagesExtracted) img", lang)
                    : usedExtractEngineLabel
            )

            if options.cleanConvertedMarkdown && !markdown.isEmpty {
                telemetry?.enterStage(.documentConvert, stage: .docClean, blueprint: blueprint, progress: 0.42, detail: L10n.t("CoreML 断行重组", "CoreML reflow", lang))
                let reflow = ClipboardPDFReflowService.reflowDocumentMarkdown(markdown, classifier: .shared)
                markdown = reflow.markdown
                report.coremlReflowMergedBreaks += reflow.mergedBreaks
                report.coremlReflowHyphens += reflow.rejoinedHyphens
                report.coremlBoundariesEvaluated += reflow.coremlBoundariesEvaluated
                report.usedCoreMLReflow = report.usedCoreMLReflow || reflow.usedCoreML

                let repaired = OCRTextRepairService.repairOCRTextSync(markdown, repairBrokenWords: true)
                markdown = repaired.text
                report.ocrWordsRepaired += repaired.stats.deSplitCount + repaired.stats.digitFixCount + repaired.stats.hyphenFixCount
                report.blankLinesCollapsed += repaired.stats.blankLinesCollapsed
                report.headersRemoved += repaired.stats.headersRemoved

                let cleanSummary: String = {
                    if reflow.usedCoreML && (reflow.coremlBoundariesEvaluated > 0 || reflow.mergedBreaks > 0) {
                        return L10n.t(
                            "CoreML 判边界 \(reflow.coremlBoundariesEvaluated) · 合段 \(reflow.mergedBreaks)",
                            "CoreML \(reflow.coremlBoundariesEvaluated) checks · \(reflow.mergedBreaks) merged",
                            lang
                        )
                    }
                    if LineBreakCoreMLClassifier.shared.isLoaded {
                        return L10n.t("CoreML 已就绪 · 无需合段", "CoreML ready · Clean", lang)
                    }
                    return L10n.t("修词 \(report.ocrWordsRepaired)", "Fixed \(report.ocrWordsRepaired)", lang)
                }()
                telemetry?.completeStage(.documentConvert, stage: .docClean, summary: cleanSummary)
            }

        default:
            telemetry?.enterStage(.documentConvert, stage: .docParse, blueprint: blueprint, progress: 0.25, detail: inputURL.lastPathComponent)
            markdown = try await extractToMarkdownForPipeline(
                inputURL: inputURL,
                ext: ext,
                tempDir: tempDir,
                pandocPath: pandocPath,
                textutilPath: textutilPath,
                options: options,
                lang: lang,
                qualityReport: &report
            )
        }

        if Task.isCancelled || cancelledItemIDs.contains(itemID) {
            throw DocumentConverterError.cancelled
        }

        guard !markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw DocumentConverterError.pdfRenderFailed(L10n.t(
                "未提取到可用文本，完整版可切换为「内置视觉版面」识别扫描件",
                "No selectable text found. Switch to Built-in Layout Vision for scanned PDFs.",
                lang
            ))
        }

        // Parse YAML frontmatter & Obsidian wiki images for Markdown sources across ALL target formats.
        if ext == "md" || ext == "markdown" {
            let fm = PlainTextBookStructurer.parseYAMLFrontmatterFull(markdown)
            if let t = fm.title { detectedTitle = t }
            if let a = fm.author { detectedAuthor = a }
            if let l = fm.lang { detectedLanguage = l }
            if let cover = fm.cover, options.epubCoverPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let candidate = cover.hasPrefix("/")
                    ? URL(fileURLWithPath: cover)
                    : inputURL.deletingLastPathComponent().appendingPathComponent(cover)
                if FileManager.default.fileExists(atPath: candidate.path) {
                    resolvedCoverOverride = candidate
                }
            }
            markdown = fm.body
            let wiki = DocumentMarkdownCleanup.resolveObsidianWikiImages(markdown, sourceDir: inputURL.deletingLastPathComponent())
            markdown = wiki.markdown
            report.obsidianImagesResolved += wiki.resolvedCount
        }

        // Structure plain text & Markdown/DOCX/HTML/PDF headings for EPUB export.
        if sourceKind == .pdf || sourceKind == .plainText {
            telemetry?.enterStage(.documentConvert, stage: .docStructure, blueprint: blueprint, progress: 0.50, detail: options.outputFormat.shortBadge)
        }
        if options.outputFormat == .epub && options.epubAutoDetectChapters {
            let excluded = options.excludedChapterLines(for: inputURL)
            if ext == "txt" {
                var txtWork = markdown
                if sourceKind == .plainText && options.cleanConvertedMarkdown {
                    let reflow = ClipboardPDFReflowService.reflowDocumentMarkdown(txtWork, classifier: .shared)
                    txtWork = reflow.markdown
                    report.coremlReflowMergedBreaks += reflow.mergedBreaks
                    report.coremlReflowHyphens += reflow.rejoinedHyphens
                    report.coremlBoundariesEvaluated += reflow.coremlBoundariesEvaluated
                    report.usedCoreMLReflow = report.usedCoreMLReflow || reflow.usedCoreML
                    let cleanedTXT = OCRTextRepairService.cleanDoubleSpacedPlainText(txtWork)
                    report.blankLinesCollapsed += cleanedTXT.blankLinesCollapsed
                    report.headersRemoved += cleanedTXT.headersRemoved
                    let cleanSummary = reflow.usedCoreML
                        ? L10n.t("CoreML 判边界 \(reflow.coremlBoundariesEvaluated) · 合段 \(reflow.mergedBreaks)", "CoreML \(reflow.coremlBoundariesEvaluated) · \(reflow.mergedBreaks) merged", lang)
                        : L10n.t("压空行 \(report.blankLinesCollapsed)", "Collapsed \(report.blankLinesCollapsed)", lang)
                    telemetry?.completeStage(.documentConvert, stage: .docClean, summary: cleanSummary)
                }
                let structured = PlainTextBookStructurer.structureToMarkdown(
                    rawText: txtWork,
                    rulePreset: options.epubChapterRule,
                    customRegex: options.epubCustomChapterRegex,
                    paragraphMode: options.epubParagraphMode,
                    excludedLineIndices: excluded
                )
                markdown = structured.markdown
                detectedLanguage = structured.analysis.detectedLanguage
                report.chaptersDetected = structured.analysis.chapters.count
                if !structured.analysis.chapters.isEmpty {
                    detectedSplitLevel = structured.analysis.hasVolumes ? 2 : 1
                }
            } else {
                let promoted = PlainTextBookStructurer.promoteMarkdownHeadingsIfNeeded(
                    markdown,
                    rulePreset: options.epubChapterRule,
                    customRegex: options.epubCustomChapterRegex,
                    excludedLineIndices: excluded
                )
                markdown = promoted.markdown
                if let lvl = promoted.splitLevel { detectedSplitLevel = lvl }
                if detectedLanguage == nil { detectedLanguage = promoted.detectedLanguage }
                let chAnalysis = PlainTextBookStructurer.analyzeMarkdownChapters(
                    markdown,
                    rulePreset: options.epubChapterRule,
                    customRegex: options.epubCustomChapterRegex
                )
                report.chaptersDetected = chAnalysis.analysis.chapters.count
            }
        } else if ext == "txt" {
            let structured = PlainTextBookStructurer.structureToMarkdown(
                rawText: markdown,
                rulePreset: options.epubChapterRule,
                customRegex: options.epubCustomChapterRegex,
                paragraphMode: options.epubParagraphMode,
                excludedLineIndices: []
            )
            markdown = structured.markdown
            report.chaptersDetected = structured.analysis.chapters.count
            if detectedLanguage == nil { detectedLanguage = structured.analysis.detectedLanguage }
        } else if detectedLanguage == nil {
            detectedLanguage = PlainTextBookStructurer.detectDocumentLanguage(markdown)
        }
        if sourceKind == .pdf || sourceKind == .plainText {
            let structSummary = report.chaptersDetected > 0
                ? L10n.t("\(report.chaptersDetected) 章", "\(report.chaptersDetected) ch", lang)
                : L10n.t("已完成", "Done", lang)
            telemetry?.completeStage(.documentConvert, stage: .docStructure, summary: structSummary)
        }

        // Stage 2: Optional 1-pass TOC review (EPUB) + Targeted L2 AI Layout Polishing
        if options.aiPolishLayout, let context {
            if options.outputFormat == .epub {
                let headings = DocumentMarkdownPipeline.extractMarkdownHeadings(markdown)
                if headings.count >= 3 {
                    let apiKey = (KeychainStore.loadAPIKey() ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    let backend = DocumentMarkdownPipeline.resolvePolishBackend(
                        settings: context.settings,
                        isLite: context.isLite,
                        hasAPIKey: !apiKey.isEmpty
                    )
                    do {
                        let decisions: [DocumentMarkdownPipeline.TOCDecision]
                        switch backend {
                        case .byokAPI(let model):
                            decisions = try await DocumentMarkdownPipeline.callBYOKReviewTOC(
                                baseURL: context.settings.customAPIBaseURL,
                                model: model,
                                apiKey: apiKey,
                                headings: headings
                            )
                        case .localGeneralLLM(let modelID):
                            if let mlxManager = context.mlxManager {
                                let baseURL = try await mlxManager.ensureRunning()
                                decisions = try await DocumentMarkdownPipeline.callLocalMLXReviewTOC(
                                    baseURL: baseURL,
                                    modelID: modelID,
                                    headings: headings
                                )
                            } else {
                                decisions = []
                            }
                        case .unavailableSpecialistOnly, .unavailableNoAPIKey:
                            decisions = []
                        }
                        if !decisions.isEmpty {
                            markdown = DocumentMarkdownPipeline.applyReviewedTOC(
                                to: markdown,
                                headings: headings,
                                decisions: decisions
                            )
                        }
                    } catch {
                        // TOC review is strictly fail-open so conversion never breaks.
                    }
                }
            }
            telemetry?.enterStage(.documentConvert, stage: .docPolish, blueprint: blueprint, progress: 0.58, detail: L10n.t("排版精修中", "Polishing", lang))
            let polishedResult = try await polishMarkdownWithAI(
                itemID: itemID,
                markdown: markdown,
                context: context,
                lang: lang
            )
            markdown = polishedResult.markdown
            report.l2PolishedBlocks = polishedResult.polishedBlocks
            report.l2SkippedCleanBlocks = polishedResult.skippedCleanBlocks
            if polishedResult.rejectedChunks > 0 {
                report.warnings.append(L10n.t(
                    "\(polishedResult.rejectedChunks) 段精修结果未通过保真校验，已保留原文",
                    "\(polishedResult.rejectedChunks) polish chunk(s) failed fidelity check; kept original.",
                    lang
                ))
            }
        }

        if Task.isCancelled || cancelledItemIDs.contains(itemID) {
            throw DocumentConverterError.cancelled
        }

        // Stage 3: Optional Convert + Translate (single / bilingual, including figure captions)
        if options.translateMode != .off, let context {
            telemetry?.enterStage(.documentConvert, stage: .docTranslate, blueprint: blueprint, progress: 0.74, detail: L10n.t("翻译文档中", "Translating", lang))
            markdown = try await translateMarkdownBlocks(
                itemID: itemID,
                markdown: markdown,
                options: options,
                context: context,
                lang: lang
            )
            let targetLang = options.useCustomTargetLanguage ? options.targetLanguage : context.settings.translationTargetLang
            detectedLanguage = Self.epubLanguageTag(for: targetLang)
        }

        if Task.isCancelled || cancelledItemIDs.contains(itemID) {
            throw DocumentConverterError.cancelled
        }

        // Stage 4: Export processed Markdown to target Layer 1/2 format
        telemetry?.enterStage(.documentConvert, stage: .docExport, blueprint: blueprint, progress: 0.90, detail: options.outputFormat.shortBadge)

        let fm = FileManager.default
        let hasStagedMedia: Bool = {
            guard fm.fileExists(atPath: stagedMediaDir.path),
                  let children = try? fm.contentsOfDirectory(atPath: stagedMediaDir.path) else {
                return false
            }
            return !children.isEmpty
        }()

        // Optimize staged images so EPUB bundles remain compact
        if hasStagedMedia && options.outputFormat == .epub {
            PDFMediaExtractor.optimizeMediaDirectory(at: stagedMediaDir, maxEdge: 1600)
        }

        // Convert embedded image Markdown links to readable placeholders for plain-text output
        if options.outputFormat == .txt {
            markdown = PDFMediaExtractor.convertMarkdownImagesToPlainTextPlaceholders(markdown, lang: lang)
        }

        // Externalize extracted media beside the output .md file and rewrite links cleanly
        if options.outputFormat == .md && hasStagedMedia {
            let stem = outputURL.deletingPathExtension().lastPathComponent
            let destMediaName = "\(stem)_media"
            let destMediaDir = outputURL.deletingLastPathComponent().appendingPathComponent(destMediaName, isDirectory: true)
            try? fm.removeItem(at: destMediaDir)
            if (try? fm.copyItem(at: stagedMediaDir, to: destMediaDir)) != nil {
                markdown = markdown.replacingOccurrences(of: "](media/", with: "](\(destMediaName)/")
            }
        }

        let processedMD = tempDir.appendingPathComponent("processed.md")
        try markdown.write(to: processedMD, atomically: true, encoding: .utf8)

        if options.outputFormat == .md {
            try fm.copyItem(at: processedMD, to: outputURL)
            telemetry?.completeStage(.documentConvert, stage: .docExport, summary: "Markdown")
            return (effectiveRoute, report)
        }

        let exportPlan = try Self.resolvePlan(
            inputExtension: "md",
            options: {
                var exportOpts = options
                exportOpts.aiPolishLayout = false
                exportOpts.translateMode = .off
                exportOpts.parseFramework = .nativeFast
                return exportOpts
            }(),
            hasPandoc: pandocPath != nil,
            hasTypst: typstPath != nil,
            isLite: isLite
        ).get()

        try await executeDirectLayer12(
            route: exportPlan.route,
            inputURL: processedMD,
            originalInputURL: inputURL,
            outputURL: outputURL,
            options: options,
            tempDir: tempDir,
            pandocPath: pandocPath,
            typstPath: typstPath,
            textutilPath: textutilPath,
            displayTitleOverride: detectedTitle,
            authorOverride: detectedAuthor,
            languageOverride: detectedLanguage,
            epubSplitLevelOverride: detectedSplitLevel,
            coverOverrideURL: resolvedCoverOverride,
            lang: lang,
            qualityReport: &report
        )
        telemetry?.completeStage(.documentConvert, stage: .docExport, summary: options.outputFormat.shortBadge)
        return (effectiveRoute, report)
    }

    private func extractWithPicktypeVLM(
        itemID: UUID,
        inputURL: URL,
        options: DocumentConversionOptions,
        context: DocumentConversionRuntimeContext?,
        mediaDir: URL? = nil,
        lang: AppLanguage
    ) async throws -> String {
        guard let context, let mlxManager = context.mlxManager, !context.isLite else {
            throw DocumentConverterError.toolMissing("Picktype Layout Vision")
        }
        markItemStatus(itemID, .converting(stage: L10n.t("视觉版面解析中…", "Layout vision parsing…", lang)))
        let baseURL = try await mlxManager.ensureRunning()
        let vlmModel = context.settings.selectedVLMModel
        let layoutModel = context.settings.selectedLayoutModel
        let hints = context.lexiconStore?.vlmPromptHints(modelID: vlmModel) ?? []
        let result = try await MLXOCRClient().recognize(
            fileURL: inputURL,
            serverBaseURL: baseURL,
            vlmModel: vlmModel,
            layoutModel: layoutModel,
            termHints: hints,
            skipHeadersFooters: options.skipHeadersFooters,
            mediaDir: mediaDir
        )
        return result.markdown
    }

    private func extractToMarkdownForPipeline(
        inputURL: URL,
        ext: String,
        tempDir: URL,
        pandocPath: String?,
        textutilPath: String?,
        options: DocumentConversionOptions,
        lang: AppLanguage,
        qualityReport: inout DocumentConversionQualityReport
    ) async throws -> String {
        if ext == "md" || ext == "markdown" || ext == "txt" {
            let decoded = try TextEncodingDetector.readTextFile(at: inputURL)
            qualityReport.detectedEncoding = decoded.encodingName
            return decoded.text
        }
        var effectiveInput = inputURL
        let mediaDir = tempDir.appendingPathComponent("media", isDirectory: true)
        if ext == "html" || ext == "htm" {
            let decodedHTML = try TextEncodingDetector.readTextFile(at: inputURL)
            qualityReport.detectedEncoding = decodedHTML.encodingName
            var htmlWork = options.htmlExtractArticle
                ? DocumentMarkdownCleanup.extractMainArticleHTML(decodedHTML.text)
                : decodedHTML.text
            if options.extractMedia {
                let localized = await DocumentMarkdownCleanup.localizeRemoteHTMLImages(htmlWork, into: mediaDir)
                htmlWork = localized.html
                qualityReport.remoteImagesLocalized += localized.downloadedCount
                if localized.failedCount > 0 {
                    qualityReport.warnings.append(L10n.t(
                        "\(localized.failedCount) 张网页图片无法下载，已保留原链接",
                        "\(localized.failedCount) remote image(s) failed to download; kept original URLs.",
                        lang
                    ))
                }
                if localized.downloadedCount > 0 && options.outputFormat == .epub {
                    PDFMediaExtractor.optimizeMediaDirectory(at: mediaDir, maxEdge: 1600)
                }
            }
            let articleURL = tempDir.appendingPathComponent("article.html")
            try htmlWork.write(to: articleURL, atomically: true, encoding: .utf8)
            effectiveInput = articleURL
        }
        let interimMD = tempDir.appendingPathComponent("interim.md")
        var mdOpts = DocumentConversionOptions()
        mdOpts.outputFormat = .md
        mdOpts.useGFM = true
        mdOpts.extractMedia = ["docx", "epub", "html", "htm", "doc", "rtfd"].contains(ext)
        let resourcePaths = [inputURL.deletingLastPathComponent(), tempDir]

        let rawMarkdown: String
        if (ext == "doc" || ext == "rtfd"), let textutilPath, let pandocPath {
            let interimHTML = tempDir.appendingPathComponent("interim.html")
            try await runProcess(
                executable: textutilPath,
                arguments: ["-convert", "html", "-output", interimHTML.path, effectiveInput.path],
                toolName: "textutil"
            )
            let args = Self.buildPandocArguments(
                inputURL: interimHTML,
                outputURL: interimMD,
                inputFormatOverride: "html",
                options: mdOpts,
                mediaExtractDir: mdOpts.extractMedia ? mediaDir : nil,
                resourceSearchPaths: resourcePaths
            )
            try await runProcess(executable: pandocPath, arguments: args, toolName: "pandoc")
            rawMarkdown = try TextEncodingDetector.readTextFile(at: interimMD).text
        } else if let pandocPath {
            let args = Self.buildPandocArguments(
                inputURL: effectiveInput,
                outputURL: interimMD,
                options: mdOpts,
                mediaExtractDir: mdOpts.extractMedia ? mediaDir : nil,
                resourceSearchPaths: resourcePaths
            )
            try await runProcess(executable: pandocPath, arguments: args, toolName: "pandoc")
            rawMarkdown = try TextEncodingDetector.readTextFile(at: interimMD).text
        } else if Self.textutilSupportedInputExtensions.contains(ext), let textutilPath {
            let interimTXT = tempDir.appendingPathComponent("interim.txt")
            try await runProcess(
                executable: textutilPath,
                arguments: ["-convert", "txt", "-output", interimTXT.path, effectiveInput.path],
                toolName: "textutil"
            )
            rawMarkdown = try TextEncodingDetector.readTextFile(at: interimTXT).text
        } else {
            throw DocumentConverterError.pandocRequired(sourceExt: ext, targetFormat: .md)
        }
        var result = rawMarkdown
        if options.cleanConvertedMarkdown && ["epub", "html", "htm", "docx", "doc", "rtfd"].contains(ext) {
            result = DocumentMarkdownCleanup.cleanPandocMarkdown(result)
            if ["docx", "doc", "rtf", "rtfd"].contains(ext) {
                let normalized = DocumentMarkdownCleanup.normalizeDocxBoldHeadings(result)
                result = normalized.markdown
            }
        }
        return result
    }

    private func polishMarkdownWithAI(
        itemID: UUID,
        markdown: String,
        context: DocumentConversionRuntimeContext,
        lang: AppLanguage
    ) async throws -> (markdown: String, polishedBlocks: Int, skippedCleanBlocks: Int, rejectedChunks: Int) {
        let sysPrompt = DocumentMarkdownPipeline.polishSystemPrompt(lang)
        let apiKey = (KeychainStore.loadAPIKey() ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let backend = DocumentMarkdownPipeline.resolvePolishBackend(
            settings: context.settings,
            isLite: context.isLite,
            hasAPIKey: !apiKey.isEmpty
        )

        switch backend {
        case .unavailableSpecialistOnly(let model):
            throw DocumentConverterError.aiStepFailed(L10n.t(
                "当前仅选用了专用翻译模型（\(model)），排版精修需要通用语言模型（如 Qwen3）或云端接口。",
                "Only a dedicated translation model (\(model)) is selected. Layout polish requires a general LLM (e.g. Qwen3) or cloud API.",
                lang
            ))
        case .unavailableNoAPIKey:
            throw DocumentConverterError.aiStepFailed(L10n.t(
                "请先在翻译设置中填写自定义接口密钥以启用排版精修。",
                "Configure a cloud API key in Translation Settings to enable AI layout polish.",
                lang
            ))
        case .localGeneralLLM, .byokAPI:
            break
        }

        func invokeBackend(_ payload: String) async throws -> String {
            switch backend {
            case .byokAPI:
                return try await DocumentMarkdownPipeline.callBYOKChatCompletion(
                    baseURL: context.settings.customAPIBaseURL,
                    model: context.settings.customAPIModel,
                    apiKey: apiKey,
                    systemPrompt: sysPrompt,
                    userContent: payload
                )
            case .localGeneralLLM(let modelID):
                guard let mlxManager = context.mlxManager else { return payload }
                let baseURL = try await mlxManager.ensureRunning()
                return try await DocumentMarkdownPipeline.callLocalMLXPolish(
                    baseURL: baseURL,
                    modelID: modelID,
                    systemPrompt: sysPrompt,
                    chunk: payload
                )
            case .unavailableSpecialistOnly, .unavailableNoAPIKey:
                return payload
            }
        }

        let blocks = DocumentMarkdownPipeline.splitTranslatableBlocks(markdown)
        let translatableCount = blocks.filter { $0.kind == .prose || $0.kind == .heading }.count
        let dirtyIndices = OCRTextRepairService.selectDirtyBlockIndices(in: blocks)

        // When no dirty blocks remain: skip expensive LLM calls on large docs; run 1-chunk polish on small docs.
        if dirtyIndices.isEmpty {
            if markdown.count > 3400 {
                return (markdown, 0, translatableCount, 0)
            }
            let chunks = DocumentMarkdownPipeline.chunkMarkdownForPolish(markdown, maxChars: 3400)
            guard let single = chunks.first else { return (markdown, 0, 0, 0) }
            if Task.isCancelled || cancelledItemIDs.contains(itemID) { throw DocumentConverterError.cancelled }
            markItemStatus(itemID, .converting(stage: L10n.t("排版精修 1/1…", "Polishing 1/1…", lang)))
            let cleaned = try await invokeBackend(single).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty else { return (markdown, 0, translatableCount, 0) }
            let fidelity = PlainTextBookStructurer.evaluatePolishFidelity(original: single, polished: cleaned)
            if fidelity.accepted {
                return (cleaned, translatableCount, 0, 0)
            }
            return (markdown, 0, translatableCount, 1)
        }

        // Targeted L2 polish: send ONLY flagged dirty paragraphs in batches, leaving clean prose 100% verbatim.
        var batches: [[Int]] = []
        var cur: [Int] = []
        var curLen = 0
        for idx in dirtyIndices {
            let len = blocks[idx].renderedOriginal.count
            if !cur.isEmpty && curLen + len + 24 > 2800 {
                batches.append(cur)
                cur = []
                curLen = 0
            }
            cur.append(idx)
            curLen += len + 24
        }
        if !cur.isEmpty { batches.append(cur) }

        var replacements: [Int: String] = [:]
        var rejected = 0
        let sentinelPrefix = "<<<PT_POLISH_"
        let sentinelSuffix = ">>>"

        for (bPos, batch) in batches.enumerated() {
            if Task.isCancelled || cancelledItemIDs.contains(itemID) {
                throw DocumentConverterError.cancelled
            }
            markItemStatus(itemID, .converting(stage: L10n.t("脏段精修 \(bPos + 1)/\(batches.count)…", "Polishing dirty \(bPos + 1)/\(batches.count)…", lang)))

            if batch.count == 1 {
                let idx = batch[0]
                let orig = blocks[idx].renderedOriginal
                let cleaned = try await invokeBackend(orig).trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleaned.isEmpty {
                    let fidelity = PlainTextBookStructurer.evaluatePolishFidelity(original: orig, polished: cleaned)
                    if fidelity.accepted {
                        replacements[idx] = cleaned
                    } else {
                        rejected += 1
                    }
                }
                continue
            }

            var joined = ""
            for (pos, idx) in batch.enumerated() {
                if pos > 0 { joined += "\n\(sentinelPrefix)\(pos)\(sentinelSuffix)\n" }
                joined += blocks[idx].renderedOriginal
            }
            let rawReply = try await invokeBackend(joined)
            var parsed: [String] = []
            var rem = rawReply
            var aligned = true
            for pos in 1..<batch.count {
                let tok = "\(sentinelPrefix)\(pos)\(sentinelSuffix)"
                if let r = rem.range(of: tok) {
                    parsed.append(String(rem[..<r.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines))
                    rem = String(rem[r.upperBound...])
                } else {
                    aligned = false
                    break
                }
            }
            if aligned {
                parsed.append(rem.trimmingCharacters(in: .whitespacesAndNewlines))
                if parsed.count == batch.count {
                    for (pos, idx) in batch.enumerated() {
                        let orig = blocks[idx].renderedOriginal
                        let cand = parsed[pos]
                        guard !cand.isEmpty else { continue }
                        let fidelity = PlainTextBookStructurer.evaluatePolishFidelity(original: orig, polished: cand)
                        if fidelity.accepted {
                            replacements[idx] = cand
                        } else {
                            rejected += 1
                        }
                    }
                    continue
                }
            }

            // Per-block fallback if sentinel alignment drifted.
            for idx in batch {
                if Task.isCancelled || cancelledItemIDs.contains(itemID) { throw DocumentConverterError.cancelled }
                let orig = blocks[idx].renderedOriginal
                let cleaned = try await invokeBackend(orig).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !cleaned.isEmpty else { continue }
                let fidelity = PlainTextBookStructurer.evaluatePolishFidelity(original: orig, polished: cleaned)
                if fidelity.accepted {
                    replacements[idx] = cleaned
                } else {
                    rejected += 1
                }
            }
        }

        let rebuilt = blocks.enumerated().map { idx, block in
            replacements[idx] ?? block.renderedOriginal
        }.joined(separator: "\n")
        let skippedClean = max(0, translatableCount - dirtyIndices.count)
        return (rebuilt, replacements.count, skippedClean, rejected)
    }

    private func translateMarkdownBlocks(
        itemID: UUID,
        markdown: String,
        options: DocumentConversionOptions,
        context: DocumentConversionRuntimeContext,
        lang: AppLanguage
    ) async throws -> String {
        let blocks = DocumentMarkdownPipeline.splitTranslatableBlocks(markdown, translateFigureCaptions: true)
        let targetIndices = blocks.enumerated().compactMap { $0.element.isTranslatable ? $0.offset : nil }
        guard !targetIndices.isEmpty else { return markdown }

        let targetLang = options.useCustomTargetLanguage ? options.targetLanguage : context.settings.translationTargetLang
        let engine: TranslationEngine = context.isLite && context.settings.translationEngine == .localMLX
            ? .google
            : context.settings.translationEngine
        let apiKey = (KeychainStore.loadAPIKey() ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let glossaryPayload = context.isLite ? nil : context.lexiconStore?.translationGlossaryPayload()

        let reqOptions = TranslationRequestOptions(
            persona: context.settings.translationPersona,
            customPersonaPrompt: context.settings.customPersonaPrompt,
            glossary: (glossaryPayload?.isEmpty == false) ? glossaryPayload : nil,
            mlxModel: context.isLite ? nil : ModelResolver.modelArgument(.translateLocal, settings: context.settings),
            apiBaseURL: context.settings.customAPIBaseURL,
            apiKey: apiKey,
            apiModel: context.settings.customAPIModel,
            usePersistentCache: context.settings.translationMemoryEnabled
        )

        var translations: [Int: String] = [:]

        // Split oversized single blocks (> 2200 chars) on sentence/newline boundaries before translating.
        func splitOversized(_ text: String, maxChars: Int = 2200) -> [String] {
            guard text.count > maxChars else { return [text] }
            var parts: [String] = []
            var buffer = ""
            let paragraphs = text.components(separatedBy: "\n")
            for para in paragraphs {
                if para.count > maxChars {
                    if !buffer.isEmpty { parts.append(buffer); buffer = "" }
                    var chunk = ""
                    for ch in para {
                        chunk.append(ch)
                        if chunk.count >= maxChars - 120 && "。！？.!?；;".contains(ch) {
                            parts.append(chunk)
                            chunk = ""
                        } else if chunk.count >= maxChars {
                            parts.append(chunk)
                            chunk = ""
                        }
                    }
                    if !chunk.isEmpty { parts.append(chunk) }
                } else if buffer.isEmpty {
                    buffer = para
                } else if buffer.count + 1 + para.count <= maxChars {
                    buffer += "\n" + para
                } else {
                    parts.append(buffer)
                    buffer = para
                }
            }
            if !buffer.isEmpty { parts.append(buffer) }
            return parts
        }

        func translateWithRetry(_ text: String) async throws -> String {
            do {
                return try await context.translationService.translate(
                    text: text,
                    targetLang: targetLang,
                    engine: engine,
                    mlxManager: context.isLite ? nil : context.mlxManager,
                    options: reqOptions
                ).translatedText
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                try? await Task.sleep(for: .milliseconds(500))
                if Task.isCancelled || cancelledItemIDs.contains(itemID) {
                    throw DocumentConverterError.cancelled
                }
                return try await context.translationService.translate(
                    text: text,
                    targetLang: targetLang,
                    engine: engine,
                    mlxManager: context.isLite ? nil : context.mlxManager,
                    options: reqOptions
                ).translatedText
            }
        }

        // Batch adjacent short translatable blocks up to ~1,200 chars using sentinel delimiters.
        var batches: [[Int]] = []
        var curBatch: [Int] = []
        var curLen = 0
        for idx in targetIndices {
            let len = blocks[idx].text.count
            if len > 1000 {
                if !curBatch.isEmpty { batches.append(curBatch); curBatch = []; curLen = 0 }
                batches.append([idx])
            } else if !curBatch.isEmpty && curLen + len + 20 > 1200 {
                batches.append(curBatch)
                curBatch = [idx]
                curLen = len
            } else {
                curBatch.append(idx)
                curLen += len + 20
            }
        }
        if !curBatch.isEmpty { batches.append(curBatch) }

        var doneBlocks = 0
        for batch in batches {
            if Task.isCancelled || cancelledItemIDs.contains(itemID) {
                throw DocumentConverterError.cancelled
            }
            markItemStatus(
                itemID,
                .converting(stage: L10n.t("正在翻译 \(doneBlocks + 1)/\(targetIndices.count)…", "Translating \(doneBlocks + 1)/\(targetIndices.count)…", lang))
            )

            if batch.count == 1 {
                let bIdx = batch[0]
                let pieces = splitOversized(blocks[bIdx].text)
                var translatedPieces: [String] = []
                for p in pieces {
                    translatedPieces.append(try await translateWithRetry(p))
                }
                translations[bIdx] = translatedPieces.joined(separator: "\n")
                doneBlocks += 1
                continue
            }

            let sentinelPrefix = "<<<PT_SEP_"
            let sentinelSuffix = ">>>"
            var joined = ""
            for (pos, bIdx) in batch.enumerated() {
                if pos > 0 { joined += "\n\(sentinelPrefix)\(pos)\(sentinelSuffix)\n" }
                joined += blocks[bIdx].text
            }
            let rawBatch = try await translateWithRetry(joined)

            // Split cleanly on exact sentinels; fall back to individual requests if any sentinel was dropped.
            var parsed: [String] = []
            var remainder = rawBatch
            var aligned = true
            for pos in 1..<batch.count {
                let token = "\(sentinelPrefix)\(pos)\(sentinelSuffix)"
                if let range = remainder.range(of: token) {
                    parsed.append(String(remainder[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines))
                    remainder = String(remainder[range.upperBound...])
                } else {
                    aligned = false
                    break
                }
            }
            if aligned {
                parsed.append(remainder.trimmingCharacters(in: .whitespacesAndNewlines))
                if parsed.count == batch.count {
                    for (pos, bIdx) in batch.enumerated() {
                        translations[bIdx] = parsed[pos]
                    }
                    doneBlocks += batch.count
                    continue
                }
            }

            // Fallback: translate each block in this batch individually.
            for bIdx in batch {
                if Task.isCancelled || cancelledItemIDs.contains(itemID) {
                    throw DocumentConverterError.cancelled
                }
                translations[bIdx] = try await translateWithRetry(blocks[bIdx].text)
                doneBlocks += 1
            }
        }

        return DocumentMarkdownPipeline.assembleTranslated(
            blocks: blocks,
            translations: translations,
            mode: options.translateMode
        )
    }

    private nonisolated static func epubLanguageTag(for lang: TranslationLanguage) -> String {
        switch lang {
        case .zhHans: return "zh-CN"
        case .zhHant: return "zh-TW"
        case .en: return "en-US"
        case .ja: return "ja"
        case .ko: return "ko"
        default: return lang.rawValue
        }
    }

    private func executeDirectLayer12(
        route: DocumentRouteKind,
        inputURL: URL,
        originalInputURL: URL,
        outputURL: URL,
        options: DocumentConversionOptions,
        tempDir: URL,
        pandocPath: String?,
        typstPath: String?,
        textutilPath: String?,
        displayTitleOverride: String? = nil,
        authorOverride: String? = nil,
        languageOverride: String? = nil,
        epubSplitLevelOverride: Int? = nil,
        coverOverrideURL: URL? = nil,
        lang: AppLanguage = .zhHans,
        qualityReport: inout DocumentConversionQualityReport
    ) async throws {
        let ext = inputURL.pathExtension.lowercased()
        let fileMeta = PlainTextBookStructurer.extractFilenameMetadata(from: originalInputURL)
        let stem = originalInputURL.deletingPathExtension().lastPathComponent
        var effectiveInputURL = inputURL
        var inputFormatOverride: String? = nil
        var resolvedTitle = displayTitleOverride ?? fileMeta.title
        var resolvedAuthor = authorOverride ?? fileMeta.author
        var resolvedLang = (languageOverride ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var resolvedSplitLevel = epubSplitLevelOverride
        var effectiveCoverOverride = coverOverrideURL

        let excluded = options.excludedChapterLines(for: originalInputURL)
        let resourcePaths = [originalInputURL.deletingLastPathComponent(), tempDir]

        // Preprocess plain text, encoding normalization, and full-format EPUB chapter detection.
        if ext == "txt" {
            let decoded = try TextEncodingDetector.readTextFile(at: inputURL)
            qualityReport.detectedEncoding = qualityReport.detectedEncoding ?? decoded.encodingName
            var txtWork = decoded.text
            if options.cleanConvertedMarkdown {
                let reflow = ClipboardPDFReflowService.reflowDocumentMarkdown(txtWork, classifier: .shared)
                txtWork = reflow.markdown
                qualityReport.coremlReflowMergedBreaks += reflow.mergedBreaks
                qualityReport.coremlReflowHyphens += reflow.rejoinedHyphens
                qualityReport.coremlBoundariesEvaluated += reflow.coremlBoundariesEvaluated
                qualityReport.usedCoreMLReflow = qualityReport.usedCoreMLReflow || reflow.usedCoreML
                let cleaned = OCRTextRepairService.cleanDoubleSpacedPlainText(txtWork)
                qualityReport.blankLinesCollapsed += cleaned.blankLinesCollapsed
                qualityReport.headersRemoved += cleaned.headersRemoved
            }
            if options.outputFormat == .epub && options.epubAutoDetectChapters {
                let structured = PlainTextBookStructurer.structureToMarkdown(
                    rawText: txtWork,
                    rulePreset: options.epubChapterRule,
                    customRegex: options.epubCustomChapterRegex,
                    paragraphMode: options.epubParagraphMode,
                    excludedLineIndices: excluded
                )
                qualityReport.chaptersDetected = max(qualityReport.chaptersDetected, structured.analysis.chapters.count)
                let structuredURL = tempDir.appendingPathComponent("structured.md")
                try structured.markdown.write(to: structuredURL, atomically: true, encoding: .utf8)
                effectiveInputURL = structuredURL
                inputFormatOverride = "markdown"
                if resolvedLang.isEmpty { resolvedLang = structured.analysis.detectedLanguage }
                if resolvedSplitLevel == nil && !structured.analysis.chapters.isEmpty {
                    resolvedSplitLevel = structured.analysis.hasVolumes ? 2 : 1
                }
            } else if options.outputFormat == .txt {
                let utf8URL = tempDir.appendingPathComponent("decoded.txt")
                try txtWork.write(to: utf8URL, atomically: true, encoding: .utf8)
                effectiveInputURL = utf8URL
                if resolvedLang.isEmpty {
                    resolvedLang = PlainTextBookStructurer.detectDocumentLanguage(txtWork)
                }
            } else {
                // Structure prose paragraphs and escape Markdown triggers so TXT -> PDF/DOCX/HTML/MD is cleanly typeset.
                let structured = PlainTextBookStructurer.structureToMarkdown(
                    rawText: txtWork,
                    rulePreset: options.epubChapterRule,
                    customRegex: options.epubCustomChapterRegex,
                    paragraphMode: options.epubParagraphMode,
                    excludedLineIndices: []
                )
                qualityReport.chaptersDetected = max(qualityReport.chaptersDetected, structured.analysis.chapters.count)
                let structuredURL = tempDir.appendingPathComponent("structured.md")
                try structured.markdown.write(to: structuredURL, atomically: true, encoding: .utf8)
                effectiveInputURL = structuredURL
                inputFormatOverride = "markdown"
                if resolvedLang.isEmpty { resolvedLang = structured.analysis.detectedLanguage }
            }
        } else if ext == "md" || ext == "markdown" {
            if let decoded = try? TextEncodingDetector.readTextFile(at: inputURL) {
                qualityReport.detectedEncoding = qualityReport.detectedEncoding ?? decoded.encodingName
                let fm = PlainTextBookStructurer.parseYAMLFrontmatterFull(decoded.text)
                if let t = fm.title, (displayTitleOverride ?? "").isEmpty { resolvedTitle = t }
                if let a = fm.author, (authorOverride ?? "").isEmpty { resolvedAuthor = a }
                if resolvedLang.isEmpty, let l = fm.lang { resolvedLang = l }
                if let cover = fm.cover,
                   effectiveCoverOverride == nil,
                   options.epubCoverPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    let candidate = cover.hasPrefix("/")
                        ? URL(fileURLWithPath: cover)
                        : originalInputURL.deletingLastPathComponent().appendingPathComponent(cover)
                    if FileManager.default.fileExists(atPath: candidate.path) {
                        effectiveCoverOverride = candidate
                    }
                }
                var bodyText = fm.body
                let wiki = DocumentMarkdownCleanup.resolveObsidianWikiImages(bodyText, sourceDir: originalInputURL.deletingLastPathComponent())
                bodyText = wiki.markdown
                qualityReport.obsidianImagesResolved += wiki.resolvedCount

                if options.outputFormat == .epub {
                    if resolvedLang.isEmpty {
                        resolvedLang = PlainTextBookStructurer.detectDocumentLanguage(bodyText)
                    }
                    if options.epubAutoDetectChapters {
                        let promoted = PlainTextBookStructurer.promoteMarkdownHeadingsIfNeeded(
                            bodyText,
                            rulePreset: options.epubChapterRule,
                            customRegex: options.epubCustomChapterRegex,
                            excludedLineIndices: excluded
                        )
                        bodyText = promoted.markdown
                        if resolvedSplitLevel == nil { resolvedSplitLevel = promoted.splitLevel }
                        let chRes = PlainTextBookStructurer.analyzeMarkdownChapters(
                            bodyText,
                            rulePreset: options.epubChapterRule,
                            customRegex: options.epubCustomChapterRegex
                        )
                        qualityReport.chaptersDetected = max(qualityReport.chaptersDetected, chRes.analysis.chapters.count)
                    }
                }
                if decoded.encodingName != "UTF-8" || wiki.resolvedCount > 0 || (options.outputFormat == .epub && options.epubAutoDetectChapters) {
                    let utf8MD = tempDir.appendingPathComponent("normalized.md")
                    try bodyText.write(to: utf8MD, atomically: true, encoding: .utf8)
                    effectiveInputURL = utf8MD
                    inputFormatOverride = "markdown"
                }
            }
        } else if (ext == "docx" || ext == "doc" || ext == "rtf" || ext == "rtfd" || ext == "html" || ext == "htm"),
                  options.outputFormat == .epub,
                  options.epubAutoDetectChapters,
                  pandocPath != nil {
            let extractedMD = try await extractToMarkdownForPipeline(
                inputURL: inputURL,
                ext: ext,
                tempDir: tempDir,
                pandocPath: pandocPath,
                textutilPath: textutilPath,
                options: options,
                lang: lang,
                qualityReport: &qualityReport
            )
            let promoted = PlainTextBookStructurer.promoteMarkdownHeadingsIfNeeded(
                extractedMD,
                rulePreset: options.epubChapterRule,
                customRegex: options.epubCustomChapterRegex,
                excludedLineIndices: excluded
            )
            let chRes = PlainTextBookStructurer.analyzeMarkdownChapters(
                promoted.markdown,
                rulePreset: options.epubChapterRule,
                customRegex: options.epubCustomChapterRegex
            )
            qualityReport.chaptersDetected = max(qualityReport.chaptersDetected, chRes.analysis.chapters.count)
            let structuredURL = tempDir.appendingPathComponent("structured_epub.md")
            try promoted.markdown.write(to: structuredURL, atomically: true, encoding: .utf8)
            effectiveInputURL = structuredURL
            inputFormatOverride = "markdown"
            if resolvedLang.isEmpty { resolvedLang = promoted.detectedLanguage }
            if resolvedSplitLevel == nil { resolvedSplitLevel = promoted.splitLevel }
        } else if ext == "html" || ext == "htm" {
            if let decoded = try? TextEncodingDetector.readTextFile(at: inputURL) {
                qualityReport.detectedEncoding = qualityReport.detectedEncoding ?? decoded.encodingName
                var htmlText = options.htmlExtractArticle ? DocumentMarkdownCleanup.extractMainArticleHTML(decoded.text) : decoded.text
                var localizedAny = false
                if options.extractMedia {
                    let mediaDir = tempDir.appendingPathComponent("media", isDirectory: true)
                    let localized = await DocumentMarkdownCleanup.localizeRemoteHTMLImages(htmlText, into: mediaDir)
                    htmlText = localized.html
                    qualityReport.remoteImagesLocalized += localized.downloadedCount
                    localizedAny = localized.downloadedCount > 0
                    if localized.failedCount > 0 {
                        qualityReport.warnings.append(L10n.t(
                            "\(localized.failedCount) 张网页图片无法下载，已保留原链接",
                            "\(localized.failedCount) remote image(s) failed to download; kept original URLs.",
                            lang
                        ))
                    }
                    if localizedAny && options.outputFormat == .epub {
                        PDFMediaExtractor.optimizeMediaDirectory(at: mediaDir, maxEdge: 1600)
                    }
                }
                if options.htmlExtractArticle || decoded.encodingName != "UTF-8" || localizedAny {
                    let articleURL = tempDir.appendingPathComponent("article.html")
                    try htmlText.write(to: articleURL, atomically: true, encoding: .utf8)
                    effectiveInputURL = articleURL
                }
            }
        } else if ext == "tex" {
            if let decoded = try? TextEncodingDetector.readTextFile(at: inputURL), decoded.encodingName != "UTF-8" {
                qualityReport.detectedEncoding = qualityReport.detectedEncoding ?? decoded.encodingName
                let utf8Tex = tempDir.appendingPathComponent("normalized.tex")
                try decoded.text.write(to: utf8Tex, atomically: true, encoding: .utf8)
                effectiveInputURL = utf8Tex
            }
        }
        if options.outputFormat == .epub && resolvedLang.isEmpty {
            resolvedLang = "zh-CN"
        }

        let cssURL = tempDir.appendingPathComponent("style.css")
        let css = options.outputFormat == .epub
            ? Self.buildEPUBCSS(options: options, language: resolvedLang)
            : Self.buildCSS(options: options)
        try css.write(to: cssURL, atomically: true, encoding: .utf8)

        let optimizedCoverURL: URL? = {
            guard options.outputFormat == .epub, options.epubOptimizeCover else { return effectiveCoverOverride }
            let coverSrc: URL
            if let override = effectiveCoverOverride {
                coverSrc = override
            } else {
                let rawCover = options.epubCoverPath.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !rawCover.isEmpty else { return nil }
                coverSrc = URL(fileURLWithPath: (rawCover as NSString).expandingTildeInPath)
            }
            guard FileManager.default.fileExists(atPath: coverSrc.path) else { return nil }
            let dest = tempDir.appendingPathComponent("cover_opt.jpg")
            return PlainTextBookStructurer.optimizeCoverImage(at: coverSrc, into: dest)
        }()

        let referenceDocURL: URL?
        if options.outputFormat == .docx, let pandocPath {
            referenceDocURL = await DocumentDocxTemplateBuilder.prepareReferenceDocxAsync(
                pandocPath: pandocPath,
                preset: options.stylePreset,
                fontSizePt: options.fontSizePt
            )
        } else {
            referenceDocURL = nil
        }

        let mediaExtractDir: URL? = {
            guard options.extractMedia, (options.outputFormat == .md || options.outputFormat == .html) else {
                return nil
            }
            return outputURL.deletingLastPathComponent().appendingPathComponent("\(stem)_media", isDirectory: true)
        }()

        switch route {
        case .pandoc:
            guard let pandocPath else { throw DocumentConverterError.toolMissing("pandoc") }
            let effectiveFormat = inputFormatOverride
            let args = Self.buildPandocArguments(
                inputURL: effectiveInputURL,
                outputURL: outputURL,
                inputFormatOverride: effectiveFormat,
                options: options,
                cssURL: (options.outputFormat == .html || options.outputFormat == .epub) ? cssURL : nil,
                mediaExtractDir: mediaExtractDir,
                displayTitleOverride: resolvedTitle,
                authorOverride: resolvedAuthor,
                languageCode: resolvedLang.isEmpty ? nil : resolvedLang,
                epubSplitLevel: resolvedSplitLevel,
                coverImageOverride: optimizedCoverURL,
                referenceDocURL: referenceDocURL,
                resourceSearchPaths: resourcePaths
            )
            try await runProcess(executable: pandocPath, arguments: args, toolName: "pandoc")
            if options.outputFormat == .md
                && options.cleanConvertedMarkdown
                && ["epub", "html", "htm", "docx"].contains(ext),
               let outMD = try? TextEncodingDetector.readTextFile(at: outputURL).text {
                let cleaned = DocumentMarkdownCleanup.cleanPandocMarkdown(outMD)
                try cleaned.write(to: outputURL, atomically: true, encoding: .utf8)
            }

        case .textutil:
            guard let textutilPath else { throw DocumentConverterError.toolMissing("textutil") }
            let args = ["-convert", options.outputFormat.fileExtension, "-output", outputURL.path, effectiveInputURL.path]
            try await runProcess(executable: textutilPath, arguments: args, toolName: "textutil")

        case .textutilThenPandoc:
            guard let textutilPath else { throw DocumentConverterError.toolMissing("textutil") }
            guard let pandocPath else { throw DocumentConverterError.toolMissing("pandoc") }
            let usePreStructured = (inputFormatOverride == "markdown" && effectiveInputURL != inputURL)
            let pandocInput: URL
            let pandocFormat: String
            if usePreStructured {
                pandocInput = effectiveInputURL
                pandocFormat = "markdown"
            } else {
                let interimHTML = tempDir.appendingPathComponent("interim.html")
                try await runProcess(
                    executable: textutilPath,
                    arguments: ["-convert", "html", "-output", interimHTML.path, effectiveInputURL.path],
                    toolName: "textutil"
                )
                pandocInput = interimHTML
                pandocFormat = "html"
            }
            let args = Self.buildPandocArguments(
                inputURL: pandocInput,
                outputURL: outputURL,
                inputFormatOverride: pandocFormat,
                options: options,
                cssURL: (options.outputFormat == .html || options.outputFormat == .epub) ? cssURL : nil,
                mediaExtractDir: mediaExtractDir,
                typstPath: options.outputFormat == .pdf ? typstPath : nil,
                displayTitleOverride: resolvedTitle,
                authorOverride: resolvedAuthor,
                languageCode: resolvedLang.isEmpty ? nil : resolvedLang,
                epubSplitLevel: resolvedSplitLevel,
                coverImageOverride: optimizedCoverURL,
                referenceDocURL: referenceDocURL,
                resourceSearchPaths: resourcePaths
            )
            try await runProcess(executable: pandocPath, arguments: args, toolName: "pandoc")
            if options.outputFormat == .md
                && options.cleanConvertedMarkdown,
               let outMD = try? TextEncodingDetector.readTextFile(at: outputURL).text {
                let cleaned = DocumentMarkdownCleanup.cleanPandocMarkdown(outMD)
                try cleaned.write(to: outputURL, atomically: true, encoding: .utf8)
            }

        case .nativeMarkdown:
            let mdText = try TextEncodingDetector.readTextFile(at: effectiveInputURL).text
            if options.outputFormat == .txt || options.outputFormat == .md {
                try mdText.write(to: outputURL, atomically: true, encoding: .utf8)
            } else {
                let fragment = Self.fallbackMarkdownToHTML(mdText, title: resolvedTitle)
                let htmlDoc = Self.wrapHTMLDocument(bodyHTML: fragment, title: resolvedTitle, css: css)
                try htmlDoc.write(to: outputURL, atomically: true, encoding: .utf8)
            }

        case .nativeMarkdownThenTextutil:
            guard let textutilPath else { throw DocumentConverterError.toolMissing("textutil") }
            let mdText = try TextEncodingDetector.readTextFile(at: effectiveInputURL).text
            let fragment = Self.fallbackMarkdownToHTML(mdText, title: resolvedTitle)
            let htmlDoc = Self.wrapHTMLDocument(bodyHTML: fragment, title: resolvedTitle, css: css)
            let tempHTML = tempDir.appendingPathComponent("rendered.html")
            try htmlDoc.write(to: tempHTML, atomically: true, encoding: .utf8)
            let args = ["-convert", options.outputFormat.fileExtension, "-output", outputURL.path, tempHTML.path]
            try await runProcess(executable: textutilPath, arguments: args, toolName: "textutil")

        case .typstPDF:
            guard let pandocPath else { throw DocumentConverterError.toolMissing("pandoc") }
            guard let typstPath else { throw DocumentConverterError.toolMissing("typst") }
            let tempTypstMedia = tempDir.appendingPathComponent("typst_media", isDirectory: true)
            let args = Self.buildPandocArguments(
                inputURL: effectiveInputURL,
                outputURL: outputURL,
                inputFormatOverride: inputFormatOverride,
                options: options,
                mediaExtractDir: tempTypstMedia,
                typstPath: typstPath,
                resourceSearchPaths: resourcePaths
            )
            try await runProcess(executable: pandocPath, arguments: args, toolName: "pandoc")

        case .webKitPDF:
            let tempHTML = tempDir.appendingPathComponent("print.html")
            let tempMediaDir = tempDir.appendingPathComponent("media", isDirectory: true)
            let baseDir = originalInputURL.deletingLastPathComponent()
            let baseTag = "<base href=\"\(Self.escapeHTML(baseDir.absoluteString))\">"
            if ext == "html" || ext == "htm" {
                let rawHTML = try TextEncodingDetector.readTextFile(at: effectiveInputURL).text
                let styled: String
                if rawHTML.lowercased().contains("<html") {
                    styled = rawHTML.replacingOccurrences(
                        of: "</head>",
                        with: "\(baseTag)\n<style>\n\(css)\n</style>\n</head>",
                        options: .caseInsensitive
                    )
                } else {
                    styled = Self.wrapHTMLDocument(bodyHTML: rawHTML, title: resolvedTitle, css: css)
                        .replacingOccurrences(of: "</head>", with: "\(baseTag)\n</head>", options: .caseInsensitive)
                }
                try styled.write(to: tempHTML, atomically: true, encoding: .utf8)
                try await Self.renderHTMLFileToPDF(
                    htmlFileURL: tempHTML,
                    readAccessURL: baseDir,
                    outputURL: outputURL,
                    options: options,
                    documentTitle: resolvedTitle
                )
            } else if let pandocPath, ext != "doc", ext != "rtfd" {
                var htmlOpts = options
                htmlOpts.outputFormat = .html
                htmlOpts.extractMedia = true
                let args = Self.buildPandocArguments(
                    inputURL: effectiveInputURL,
                    outputURL: tempHTML,
                    inputFormatOverride: inputFormatOverride,
                    options: htmlOpts,
                    cssURL: cssURL,
                    mediaExtractDir: tempMediaDir,
                    resourceSearchPaths: resourcePaths
                )
                try await runProcess(executable: pandocPath, arguments: args, toolName: "pandoc")
                try await Self.renderHTMLFileToPDF(
                    htmlFileURL: tempHTML,
                    readAccessURL: tempDir,
                    outputURL: outputURL,
                    options: options,
                    documentTitle: resolvedTitle
                )
            } else if ext == "md" || ext == "markdown" || ext == "txt" {
                let raw = try TextEncodingDetector.readTextFile(at: effectiveInputURL).text
                let fragment = Self.fallbackMarkdownToHTML(raw, title: resolvedTitle)
                let doc = Self.wrapHTMLDocument(bodyHTML: fragment, title: resolvedTitle, css: css)
                    .replacingOccurrences(of: "</head>", with: "\(baseTag)\n</head>", options: .caseInsensitive)
                try doc.write(to: tempHTML, atomically: true, encoding: .utf8)
                try await Self.renderHTMLFileToPDF(
                    htmlFileURL: tempHTML,
                    readAccessURL: baseDir,
                    outputURL: outputURL,
                    options: options,
                    documentTitle: resolvedTitle
                )
            } else if let textutilPath {
                let interimHTML = tempDir.appendingPathComponent("interim.html")
                try await runProcess(
                    executable: textutilPath,
                    arguments: ["-convert", "html", "-output", interimHTML.path, effectiveInputURL.path],
                    toolName: "textutil"
                )
                let rawHTML = (try? TextEncodingDetector.readTextFile(at: interimHTML).text) ?? ""
                let injected = rawHTML.replacingOccurrences(
                    of: "</head>",
                    with: "<style>\n\(css)\n</style>\n</head>",
                    options: .caseInsensitive
                )
                try injected.write(to: tempHTML, atomically: true, encoding: .utf8)
                try await Self.renderHTMLFileToPDF(
                    htmlFileURL: tempHTML,
                    readAccessURL: tempDir,
                    outputURL: outputURL,
                    options: options,
                    documentTitle: resolvedTitle
                )
            } else {
                throw DocumentConverterError.toolMissing("pandoc / textutil")
            }

        case .pdfKitText, .picktypeVLM, .markitdown, .docling, .aiPipeline:
            throw DocumentConverterError.unsupportedInput(ext)
        }
    }

    private func runProcess(executable: String, arguments: [String], toolName: String) async throws {
        _ = try await runProcessCapturingStdout(executable: executable, arguments: arguments, toolName: toolName)
    }

    private func runProcessCapturingStdout(executable: String, arguments: [String], toolName: String) async throws -> String {
        try Task.checkCancellation()
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = arguments
        var env = ProcessInfo.processInfo.environment
        let extraPaths = "/opt/homebrew/bin:/usr/local/bin"
        env["PATH"] = "\(extraPaths):\(env["PATH"] ?? "/usr/bin:/bin")"
        proc.environment = env

        let stderrPipe = Pipe()
        let stdoutPipe = Pipe()
        proc.standardError = stderrPipe
        proc.standardOutput = stdoutPipe
        self.activeProcess = proc

        defer {
            if self.activeProcess === proc {
                self.activeProcess = nil
            }
        }

        final class PipeAccumulator: @unchecked Sendable {
            private let lock = NSLock()
            private var data = Data()
            private let maxBytes: Int
            init(maxBytes: Int = 16_384) { self.maxBytes = maxBytes }
            func append(_ chunk: Data) {
                lock.withLock {
                    data.append(chunk)
                    if data.count > maxBytes {
                        data.removeFirst(data.count - maxBytes / 2)
                    }
                }
            }
            func string() -> String {
                lock.withLock { String(decoding: data, as: UTF8.self) }
            }
        }

        let errAcc = PipeAccumulator(maxBytes: 16_384)
        let outAcc = PipeAccumulator(maxBytes: 65_536)
        stdoutPipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if !chunk.isEmpty { outAcc.append(chunk) }
        }
        stderrPipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if !chunk.isEmpty { errAcc.append(chunk) }
        }

        let exitResult: (Int32, String, String) = try await withCheckedThrowingContinuation { cont in
            proc.terminationHandler = { finished in
                stdoutPipe.fileHandleForReading.readabilityHandler = nil
                stderrPipe.fileHandleForReading.readabilityHandler = nil
                let remainingOut = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                if !remainingOut.isEmpty { outAcc.append(remainingOut) }
                let remainingErr = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                if !remainingErr.isEmpty { errAcc.append(remainingErr) }
                cont.resume(returning: (finished.terminationStatus, outAcc.string(), errAcc.string()))
            }
            do {
                try proc.run()
            } catch {
                stdoutPipe.fileHandleForReading.readabilityHandler = nil
                stderrPipe.fileHandleForReading.readabilityHandler = nil
                cont.resume(throwing: error)
            }
        }

        if Task.isCancelled {
            throw DocumentConverterError.cancelled
        }
        if exitResult.0 != 0 {
            throw DocumentConverterError.processFailed(
                tool: toolName,
                code: exitResult.0,
                detail: String(exitResult.2.prefix(400))
            )
        }
        return exitResult.1
    }

    private func markItemStatus(_ id: UUID, _ status: DocumentConversionItemStatus) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        items[idx].status = status
    }

    private func markItemCompleted(
        _ id: UUID,
        outputURL: URL,
        outputSizeBytes: Int64,
        elapsedMs: Int,
        route: DocumentRouteKind,
        qualityReport: DocumentConversionQualityReport? = nil
    ) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        items[idx].outputURL = outputURL
        items[idx].qualityReport = qualityReport
        items[idx].status = .completed(
            outputURL: outputURL,
            outputSizeBytes: outputSizeBytes,
            elapsedMs: elapsedMs,
            route: route
        )
    }

    public nonisolated static func fileSize(at url: URL) -> Int64 {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { return 0 }
        if isDir.boolValue {
            guard let enumerator = fm.enumerator(
                at: url,
                includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
                options: [.skipsHiddenFiles]
            ) else { return 0 }
            var total: Int64 = 0
            for case let child as URL in enumerator {
                if let vals = try? child.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                   vals.isRegularFile == true,
                   let sz = vals.fileSize {
                    total += Int64(sz)
                }
            }
            return total
        }
        if let attrs = try? fm.attributesOfItem(atPath: url.path),
           let size = attrs[.size] as? Int64 {
            return size
        }
        return 0
    }

    private nonisolated static func probeFile(at url: URL) -> DocumentProbeInfo {
        let ext = url.pathExtension.lowercased()
        let isBundle = (ext == "rtfd")
        let size = fileSize(at: url)
        var wordCount: Int? = nil
        var cjkCount = 0
        var latinCount = 0
        var encodingName: String? = nil
        var chapterCount: Int? = nil
        if !isBundle && size > 0 && size < 20_000_000,
           ["md", "markdown", "txt", "html", "htm", "tex"].contains(ext),
           let decoded = try? TextEncodingDetector.readTextFile(at: url) {
            encodingName = decoded.encodingName
            let stats = PlainTextBookStructurer.analyzeTextStats(decoded.text)
            cjkCount = stats.cjkChars
            latinCount = stats.latinWords
            wordCount = max(0, stats.totalUnits)
            if ext == "txt" {
                let analysis = PlainTextBookStructurer.analyzeChapters(rawText: decoded.text)
                if !analysis.chapters.isEmpty {
                    chapterCount = analysis.chapters.count
                }
            }
        }
        return DocumentProbeInfo(
            fileSizeBytes: size,
            sourceExtension: ext,
            estimatedWordCount: wordCount,
            isPackageBundle: isBundle,
            cjkCharCount: cjkCount,
            latinWordCount: latinCount,
            detectedEncoding: encodingName,
            estimatedChapterCount: chapterCount
        )
    }
}
