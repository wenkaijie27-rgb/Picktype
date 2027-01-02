import Foundation

public enum BatchWorkbenchMode: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case documentOCR
    case comicTranslate

    public var id: String { rawValue }

    public var systemImage: String {
        switch self {
        case .documentOCR: "doc.text.viewfinder"
        case .comicTranslate: "rectangle.3.group.bubble"
        }
    }

    public func localizedTitle(_ lang: AppLanguage) -> String {
        switch self {
        case .documentOCR: L10n.t("文档 / 书籍 OCR", "Documents & Books OCR", lang)
        case .comicTranslate: L10n.t("漫画 / 图文原位翻译", "Manga & In-place Translation", lang)
        }
    }

    public func localizedSubtitle(_ lang: AppLanguage) -> String {
        switch self {
        case .documentOCR:
            L10n.t("识别 PDF、扫描书籍与图片，输出双层 PDF、Markdown 或 Word", "Recognize PDFs, scanned books and images into searchable PDF, Markdown or Word", lang)
        case .comicTranslate:
            L10n.t("识别漫画气泡与小字、擦字补画并原位回填译文（支持 .cbz）", "Detect comic bubbles, erase source lettering and typeset translations (.cbz supported)", lang)
        }
    }
}

public enum BatchEngineMode: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case auto
    case vision
    case mlx

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .auto: "自动选择（推荐）"
        case .vision: "系统识别（最快）"
        case .mlx: "全部用本机模型"
        }
    }

    public func localizedDisplayName(_ lang: AppLanguage) -> String {
        switch self {
        case .auto: L10n.t("自动选择（推荐）", "Automatic (recommended)", lang)
        case .vision: L10n.t("系统识别（最快）", "System recognition (fastest)", lang)
        case .mlx: L10n.t("全部用本机模型", "Local model for every page", lang)
        }
    }

    public var hint: String {
        switch self {
        case .auto: "普通页用系统识别，表格、公式和多栏页改用本机模型"
        case .vision: "全部用系统识别，最快"
        case .mlx: "每页都用本机模型识别版面，最慢，适合复杂扫描件"
        }
    }

    public func localizedHint(_ lang: AppLanguage) -> String {
        switch self {
        case .auto: L10n.t("普通页用系统识别，表格、公式和多栏页改用本机模型", "Plain pages use system recognition; tables, math and columns use the local model", lang)
        case .vision: L10n.t("全部用系统识别，最快", "System recognition for every page; fastest", lang)
        case .mlx: L10n.t("每页都用本机模型识别版面，最慢，适合复杂扫描件", "The local model reads the layout of every page; slowest, for complex scans", lang)
        }
    }
}

public enum BatchExportFormat: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case searchablePDF = "searchable_pdf"
    case markdown = "md"
    case translatedPDF = "translated_pdf"
    case translatedCBZ = "translated_cbz"
    case plainText = "txt"
    case docx = "docx"
    case html = "html"
    case json = "json"

    public var id: String { rawValue }

    public static let documentFormats: [BatchExportFormat] = [
        .searchablePDF,
        .markdown,
        .plainText,
        .docx,
        .html,
        .json,
    ]

    public static let comicFormats: [BatchExportFormat] = [
        .translatedPDF,
        .translatedCBZ,
    ]

    public var isComicInPlaceFormat: Bool {
        self == .translatedPDF || self == .translatedCBZ
    }

    public var displayName: String {
        switch self {
        case .searchablePDF: "原文件 OCR（双层 PDF）"
        case .markdown: "Markdown (.md)"
        case .translatedPDF: "原位翻译 PDF（漫画/排版）"
        case .translatedCBZ: "漫画翻译包 (.cbz)"
        case .plainText: "纯文本 (.txt)"
        case .docx: "Word (.docx)"
        case .html: "网页 (.html)"
        case .json: "JSON (.json)"
        }
    }

    public func localizedDisplayName(_ lang: AppLanguage) -> String {
        switch self {
        case .searchablePDF: L10n.t("原文件 OCR（双层 PDF）", "Searchable Dual-Layer PDF", lang)
        case .markdown: "Markdown (.md)"
        case .translatedPDF: L10n.t("原位翻译 PDF（漫画/排版）", "Translated PDF (Manga/Layout)", lang)
        case .translatedCBZ: L10n.t("漫画翻译包 (.cbz)", "Translated Manga (.cbz)", lang)
        case .plainText: L10n.t("纯文本 (.txt)", "Plain Text (.txt)", lang)
        case .docx: "Word (.docx)"
        case .html: L10n.t("网页 (.html)", "Web Page (.html)", lang)
        case .json: "JSON (.json)"
        }
    }

    public var shortBadge: String {
        switch self {
        case .searchablePDF: L10n.now("双层 PDF", "Dual PDF")
        case .markdown: "MD"
        case .translatedPDF: L10n.now("翻译 PDF", "Transl. PDF")
        case .translatedCBZ: L10n.now("翻译 CBZ", "Transl. CBZ")
        case .plainText: "TXT"
        case .docx: "DOCX"
        case .html: "HTML"
        case .json: "JSON"
        }
    }
}

public enum BatchFileStatus: Equatable, Sendable {
    case queued
    case running(currentPage: Int, totalPages: Int)
    case done(elapsedSec: Double, outputs: [BatchOutputFile])
    case error(String)

    public var isFinished: Bool {
        switch self {
        case .done, .error: true
        case .queued, .running: false
        }
    }
}

public struct BatchOutputFile: Equatable, Hashable, Sendable, Identifiable {
    public var id: String { path }
    public let name: String
    public let path: String

    public init(name: String, path: String) {
        self.name = name
        self.path = path
    }
}

public enum BatchPDFOCRPolicy: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case smartIncremental = "smart_incremental"
    case replaceAllOCR = "replace_all_ocr"
    case missingOnly = "missing_only"

    public var id: String { rawValue }

    public func localizedTitle(_ lang: AppLanguage) -> String {
        switch self {
        case .smartIncremental: L10n.t("增量补跑（推荐）", "Incremental (Rec.)", lang)
        case .replaceAllOCR: L10n.t("全本替换旧 OCR", "Replace All Old OCR", lang)
        case .missingOnly: L10n.t("仅补跑缺字页", "Missing Pages Only", lang)
        }
    }

    public func localizedShortTitle(_ lang: AppLanguage) -> String {
        switch self {
        case .smartIncremental: L10n.t("增量补跑", "Incremental", lang)
        case .replaceAllOCR: L10n.t("全本替换", "Replace All", lang)
        case .missingOnly: L10n.t("仅补缺页", "Missing Only", lang)
        }
    }

    public func localizedHint(_ lang: AppLanguage) -> String {
        switch self {
        case .smartIncremental:
            L10n.t("跳过原生矢量与干净页；补跑缺字页并剥离替换脏 OCR 页", "Skips native & clean pages; OCRs missing & replaces dirty OCR pages", lang)
        case .replaceAllOCR:
            L10n.t("保留原生矢量页；剥离全部旧隐形 OCR 层并无损重做", "Keeps native vector pages; strips all old OCR layers losslessly", lang)
        case .missingOnly:
            L10n.t("仅补跑空白缺字页，原样保留已有全部 OCR 文字层", "OCRs blank missing pages only; keeps all existing OCR layers", lang)
        }
    }
}

public struct BatchSearchablePDFStats: Equatable, Hashable, Codable, Sendable {
    public let sourceBytes: Int64
    public let outputBytes: Int64
    public let pagesUpdated: Int
    public let pagesStrippedOldOCR: Int
    public let pagesSkippedNative: Int
    public let pagesSkippedClean: Int
    public let policyUsed: String
    public let healthScoreBefore: Int?
    public let healthScoreAfter: Int?
    public let guardedPagesCount: Int

    public init(
        sourceBytes: Int64,
        outputBytes: Int64,
        pagesUpdated: Int,
        pagesStrippedOldOCR: Int,
        pagesSkippedNative: Int,
        pagesSkippedClean: Int = 0,
        policyUsed: String = "smart_incremental",
        healthScoreBefore: Int? = nil,
        healthScoreAfter: Int? = nil,
        guardedPagesCount: Int = 0
    ) {
        self.sourceBytes = sourceBytes
        self.outputBytes = outputBytes
        self.pagesUpdated = pagesUpdated
        self.pagesStrippedOldOCR = pagesStrippedOldOCR
        self.pagesSkippedNative = pagesSkippedNative
        self.pagesSkippedClean = pagesSkippedClean
        self.policyUsed = policyUsed
        self.healthScoreBefore = healthScoreBefore
        self.healthScoreAfter = healthScoreAfter
        self.guardedPagesCount = guardedPagesCount
    }

    public func localizedSummary(_ lang: AppLanguage) -> String {
        var parts: [String] = []
        if let before = healthScoreBefore, let after = healthScoreAfter {
            parts.append(L10n.t("健康度 \(before) → \(after)", "Health \(before) → \(after)", lang))
        } else if let after = healthScoreAfter {
            parts.append(L10n.t("健康度 \(after)/100", "Health \(after)/100", lang))
        }
        if sourceBytes > 0 && outputBytes > 0 {
            let srcStr = MediaProbeInfo.formatBytes(sourceBytes)
            let outStr = MediaProbeInfo.formatBytes(outputBytes)
            let pct = (Double(outputBytes - sourceBytes) / Double(sourceBytes)) * 100.0
            let sign = pct > 0.05 ? "+" : ""
            parts.append(String(format: "%@ → %@ (%@%.1f%%)", srcStr, outStr, sign, pct))
        }
        if pagesStrippedOldOCR > 0 {
            parts.append(L10n.t("替换旧层 \(pagesStrippedOldOCR) 页", "Replaced \(pagesStrippedOldOCR)p", lang))
        } else if pagesUpdated > 0 {
            parts.append(L10n.t("更新 \(pagesUpdated) 页", "Updated \(pagesUpdated)p", lang))
        }
        let skipped = pagesSkippedNative + pagesSkippedClean
        if skipped > 0 {
            parts.append(L10n.t("跳过 \(skipped) 页", "Skipped \(skipped)p", lang))
        }
        if guardedPagesCount > 0 {
            parts.append(L10n.t("保护旧层 \(guardedPagesCount) 页", "Guarded \(guardedPagesCount)p", lang))
        }
        return parts.joined(separator: " · ")
    }
}

public struct BatchQueueItem: Identifiable, Equatable, Sendable {
    public var id: String { sourceURL.path }
    public let sourceURL: URL
    public var status: BatchFileStatus
    public var pdfInspection: PDFInspectionReport?
    public var explicitTargetPages: [Int]?
    public var pdfStats: BatchSearchablePDFStats?

    public var fileName: String { sourceURL.lastPathComponent }
    public var isPDF: Bool { sourceURL.pathExtension.lowercased() == "pdf" }
    public var isCBZ: Bool { sourceURL.pathExtension.lowercased() == "cbz" }

    public init(
        sourceURL: URL,
        status: BatchFileStatus = .queued,
        pdfInspection: PDFInspectionReport? = nil,
        explicitTargetPages: [Int]? = nil,
        pdfStats: BatchSearchablePDFStats? = nil
    ) {
        self.sourceURL = sourceURL
        self.status = status
        self.pdfInspection = pdfInspection
        self.explicitTargetPages = explicitTargetPages
        self.pdfStats = pdfStats
    }
}

public struct BatchRunningProgress: Equatable, Sendable {
    public let completedFiles: Int
    public let totalFiles: Int
    public let currentFile: String
    public let currentPage: Int
    public let totalPages: Int
    public let overallPercent: Int
    public let currentEngine: String
    public let stage: String
    public let elapsedSec: Double
    public let etaSec: Double?

    public init(
        completedFiles: Int,
        totalFiles: Int,
        currentFile: String,
        currentPage: Int,
        totalPages: Int,
        overallPercent: Int,
        currentEngine: String,
        stage: String,
        elapsedSec: Double,
        etaSec: Double?
    ) {
        self.completedFiles = completedFiles
        self.totalFiles = totalFiles
        self.currentFile = currentFile
        self.currentPage = currentPage
        self.totalPages = totalPages
        self.overallPercent = overallPercent
        self.currentEngine = currentEngine
        self.stage = stage
        self.elapsedSec = elapsedSec
        self.etaSec = etaSec
    }
}

public enum BatchJobState: Equatable, Sendable {
    case idle
    case starting
    case running(BatchRunningProgress)
    case completed(completed: Int, total: Int, elapsedSec: Double, visionPages: Int, mlxPages: Int, outputSummary: String)
    case cancelled
    case failed(String)

    public var isRunning: Bool {
        switch self {
        case .starting, .running: true
        default: false
        }
    }
}
