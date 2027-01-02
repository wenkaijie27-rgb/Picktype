import AppKit
import Foundation
import Observation
import SwiftUI
import UniformTypeIdentifiers

@MainActor
@Observable
public final class DocumentConverterUIState {
    public var options = DocumentConversionOptions()
    public var selectedPresetID: String? = "to-pdf-print"
    public var showParseSection = false
    public var showPolishTranslateSection = false
    public var showTypographyAdvanced = false
    public var showEPUBDetails = false
    public var newPresetName = ""
    public var isDropTargeted = false
    public var statusNote: String? = nil
    public var highlightedSectionID: String? = nil
    public var scrollTargetID: String? = nil
    @ObservationIgnored private var highlightTask: Task<Void, Never>?
    // EPUB Chapter Preview state (zero @State in view)
    public var showChapterPreviewSheet = false
    public var previewChapters: [DetectedChapter] = []
    public var previewHasVolumes = false
    public var previewSourcePath = ""
    public var previewSourceFilename = ""
    public var previewDetectedEncoding = ""
    public var previewDetectedLanguage = ""
    public var previewIsLoading = false
    public var previewError: String? = nil
    public var inspectedReportItemID: UUID? = nil
    public var excludedChapterLinesByPath: [String: Set<Int>] = [:]
    public var excludedChapterLines: Set<Int> {
        get { excludedChapterLinesByPath[previewSourcePath] ?? [] }
        set { excludedChapterLinesByPath[previewSourcePath] = newValue }
    }

    public init() {}

    public func previewableItems(from service: DocumentConverterService) -> [DocumentConversionItem] {
        let supported: Set<String> = ["txt", "md", "markdown", "docx", "html", "htm"]
        return service.items.filter { supported.contains($0.inputURL.pathExtension.lowercased()) }
    }

    public func applyPreset(_ preset: DocumentConversionPreset) {
        let keepDir = options.outputDirectory
        let keepAuthor = options.epubAuthor
        options = preset.options
        options.outputDirectory = keepDir
        if options.epubAuthor.isEmpty {
            options.epubAuthor = keepAuthor
        }
        selectedPresetID = preset.id
    }

    public func focusSection(_ id: String) {
        scrollTargetID = id
        highlightedSectionID = id
        highlightTask?.cancel()
        highlightTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(1800))
            guard !Task.isCancelled, let self else { return }
            if self.highlightedSectionID == id {
                self.highlightedSectionID = nil
            }
        }
    }

    /// Snapshots current options & preset, resets to defaults, and returns a restore closure for undo.
    public func resetToDefaults() -> (previousOptions: DocumentConversionOptions, previousPresetID: String?, previousExcluded: [String: Set<Int>]) {
        let snapshot = (options, selectedPresetID, excludedChapterLinesByPath)
        options = DocumentConversionOptions()
        selectedPresetID = "to-pdf-print"
        excludedChapterLinesByPath.removeAll()
        return snapshot
    }

    public func restoreSnapshot(_ snapshot: (previousOptions: DocumentConversionOptions, previousPresetID: String?, previousExcluded: [String: Set<Int>])) {
        options = snapshot.previousOptions
        selectedPresetID = snapshot.previousPresetID
        excludedChapterLinesByPath = snapshot.previousExcluded
    }

    public func syncExcludedChaptersToOptions() {
        var map: [String: [Int]] = [:]
        for (path, lines) in excludedChapterLinesByPath where !path.isEmpty && !lines.isEmpty {
            map[path] = Array(lines).sorted()
        }
        options.epubExcludedChapterLinesByPath = map
        options.epubExcludedChapterLines = excludedChapterLinesByPath[previewSourcePath].map { Array($0).sorted() } ?? []
    }

    public func refreshChapterPreview(from service: DocumentConverterService, lang: AppLanguage, targetURL: URL? = nil) {
        let candidates = previewableItems(from: service)
        let chosen: URL? = {
            if let targetURL { return targetURL }
            if !previewSourcePath.isEmpty,
               let existing = candidates.first(where: { $0.inputURL.standardizedFileURL.path == previewSourcePath }) {
                return existing.inputURL
            }
            return candidates.first?.inputURL
        }()
        guard let fileURL = chosen else {
            previewChapters = []
            previewHasVolumes = false
            previewSourcePath = ""
            previewSourceFilename = ""
            previewDetectedEncoding = ""
            previewDetectedLanguage = ""
            previewIsLoading = false
            previewError = L10n.t("队列中没有可预览章节的文件", "No previewable document in queue", lang)
            return
        }
        let stdPath = fileURL.standardizedFileURL.path
        previewSourcePath = stdPath
        previewSourceFilename = fileURL.lastPathComponent
        previewError = nil

        let ext = fileURL.pathExtension.lowercased()
        let rule = options.epubChapterRule
        let customRegex = options.epubCustomChapterRegex
        let pandocPath = service.pandocPath

        if ext == "txt" {
            do {
                let decoded = try TextEncodingDetector.readTextFile(at: fileURL)
                previewDetectedEncoding = decoded.encodingName
                let analysis = PlainTextBookStructurer.analyzeChapters(
                    rawText: decoded.text,
                    rulePreset: rule,
                    customRegex: customRegex
                )
                previewChapters = analysis.chapters
                previewHasVolumes = analysis.hasVolumes
                previewDetectedLanguage = analysis.detectedLanguage
                previewIsLoading = false
            } catch {
                previewChapters = []
                previewHasVolumes = false
                previewIsLoading = false
                previewError = error.localizedDescription
            }
            return
        }

        if ext == "md" || ext == "markdown" {
            do {
                let decoded = try TextEncodingDetector.readTextFile(at: fileURL)
                previewDetectedEncoding = decoded.encodingName
                let fm = PlainTextBookStructurer.parseYAMLFrontmatter(decoded.text)
                let res = PlainTextBookStructurer.analyzeMarkdownChapters(
                    fm.body,
                    rulePreset: rule,
                    customRegex: customRegex
                )
                previewChapters = res.analysis.chapters
                previewHasVolumes = res.analysis.hasVolumes
                previewDetectedLanguage = fm.lang ?? res.analysis.detectedLanguage
                previewIsLoading = false
            } catch {
                previewChapters = []
                previewHasVolumes = false
                previewIsLoading = false
                previewError = error.localizedDescription
            }
            return
        }

        // DOCX / HTML preview runs extraction asynchronously off the main actor.
        previewIsLoading = true
        previewChapters = []
        previewDetectedEncoding = ext.uppercased()
        Task.detached(priority: .userInitiated) { [weak self] in
            let extracted: Result<(BookStructureAnalysis, String), Error> = Result {
                if let pandocPath {
                    let proc = Process()
                    proc.executableURL = URL(fileURLWithPath: pandocPath)
                    proc.arguments = [fileURL.path, "-t", "gfm", "--wrap=none"]
                    let out = Pipe()
                    proc.standardOutput = out
                    proc.standardError = FileHandle.nullDevice
                    try proc.run()
                    let data = out.fileHandleForReading.readDataToEndOfFile()
                    proc.waitUntilExit()
                    if proc.terminationStatus == 0 {
                        let md = String(decoding: data, as: UTF8.self)
                        let res = PlainTextBookStructurer.analyzeMarkdownChapters(md, rulePreset: rule, customRegex: customRegex)
                        return (res.analysis, "Pandoc")
                    }
                }
                if ext == "html" || ext == "htm" {
                    let decoded = try TextEncodingDetector.readTextFile(at: fileURL)
                    let stripped = decoded.text
                        .replacingOccurrences(of: #"<(?:/p|/div|/h[1-6]|br)\b[^>]*>"#, with: "\n", options: [.regularExpression, .caseInsensitive])
                        .replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
                    let analysis = PlainTextBookStructurer.analyzeChapters(rawText: stripped, rulePreset: rule, customRegex: customRegex)
                    return (analysis, decoded.encodingName)
                }
                throw DocumentConverterError.pandocRequired(sourceExt: ext, targetFormat: .epub)
            }
            await MainActor.run { [weak self] in
                guard let self, self.previewSourcePath == stdPath else { return }
                self.previewIsLoading = false
                switch extracted {
                case .success(let (analysis, enc)):
                    self.previewChapters = analysis.chapters
                    self.previewHasVolumes = analysis.hasVolumes
                    self.previewDetectedLanguage = analysis.detectedLanguage
                    self.previewDetectedEncoding = enc
                    self.previewError = nil
                case .failure(let err):
                    self.previewChapters = []
                    self.previewHasVolumes = false
                    self.previewError = err.localizedDescription
                }
            }
        }
    }
}

public struct DocumentConverterWorkbenchView: View {
    @Bindable public var service: DocumentConverterService
    @Bindable public var uiState: DocumentConverterUIState
    public let settings: AppSettings
    public let showHeader: Bool
    public let isLite: Bool
    public let mlxManager: MLXServerManager?
    public let lexiconStore: LexiconStore?
    public let undoCenter: DestructiveActionCenter?
    public let onOpenTranslationSettings: (() -> Void)?
    public let onOpenPolishSettings: (() -> Void)?
    public let onRoutedMediaURLs: (([URL]) -> Void)?
    public let onSendToBatchOCR: (([URL]) -> Void)?
    public let onSendInspectedPDFToBatchOCR: ((URL, PDFInspectionReport?) -> Void)?
    public let pipelineTelemetry: PipelineTelemetryStore?
    public let pipelineUI: PipelineStripUIState?
    private let toolInstaller = ToolBinaryInstaller.shared

    public init(
        service: DocumentConverterService,
        uiState: DocumentConverterUIState,
        settings: AppSettings,
        showHeader: Bool = true,
        isLite: Bool = false,
        mlxManager: MLXServerManager? = nil,
        lexiconStore: LexiconStore? = nil,
        undoCenter: DestructiveActionCenter? = nil,
        pipelineTelemetry: PipelineTelemetryStore? = nil,
        pipelineUI: PipelineStripUIState? = nil,
        onOpenTranslationSettings: (() -> Void)? = nil,
        onOpenPolishSettings: (() -> Void)? = nil,
        onRoutedMediaURLs: (([URL]) -> Void)? = nil,
        onSendToBatchOCR: (([URL]) -> Void)? = nil,
        onSendInspectedPDFToBatchOCR: ((URL, PDFInspectionReport?) -> Void)? = nil
    ) {
        self.service = service
        self.uiState = uiState
        self.settings = settings
        self.showHeader = showHeader
        self.isLite = isLite
        self.mlxManager = mlxManager
        self.lexiconStore = lexiconStore
        self.undoCenter = undoCenter
        self.pipelineTelemetry = pipelineTelemetry
        self.pipelineUI = pipelineUI
        self.onOpenTranslationSettings = onOpenTranslationSettings
        self.onOpenPolishSettings = onOpenPolishSettings
        self.onRoutedMediaURLs = onRoutedMediaURLs
        self.onSendToBatchOCR = onSendToBatchOCR
        self.onSendInspectedPDFToBatchOCR = onSendInspectedPDFToBatchOCR
    }

    private var lang: AppLanguage { settings.appLanguage }
    private func t(_ zh: String, _ en: String) -> String { L10n.t(zh, en, lang) }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if showHeader {
                headerBar
                    .padding(.horizontal, DS.Space.page)
                    .padding(.top, DS.Space.l)
                    .padding(.bottom, DS.Space.m)
            }

            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: DS.Space.m) {
                        if !service.isPandocAvailable {
                            missingPandocBanner
                                .id("missingPandoc")
                                .searchHighlight(uiState.highlightedSectionID == "missingPandoc")
                        }
                        if let pipelineUI {
                            documentPipelineStrip(ui: pipelineUI)
                        }
                        presetStrip
                        dropZoneCard
                        if !service.items.isEmpty {
                            queueCard
                        }
                        parseSectionCard
                            .id("docParse")
                            .searchHighlight(uiState.highlightedSectionID == "docParse")
                        polishAndTranslateCard
                            .id("docPolishTranslate")
                            .searchHighlight(uiState.highlightedSectionID == "docPolishTranslate")
                        outputFormatCard
                            .id("docExport")
                            .searchHighlight(uiState.highlightedSectionID == "docExport")
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .padding(.bottom, DS.Space.l)
                }
                .pageScrollGutter(bottom: DS.Space.l)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .onChange(of: uiState.scrollTargetID) { _, target in
                    guard let target else { return }
                    withAnimation(.easeOut(duration: 0.16)) {
                        proxy.scrollTo(target, anchor: .top)
                    }
                    uiState.scrollTargetID = nil
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            bottomActionBar
        }
        .onAppear {
            if !uiState.options.useCustomTargetLanguage {
                uiState.options.targetLanguage = settings.translationTargetLang
            }
            service.refreshToolAvailability(ocrBasePath: isLite ? nil : settings.ocrBasePath)
        }
        .sheet(isPresented: $uiState.showChapterPreviewSheet) {
            chapterPreviewSheet
        }
        .sheet(isPresented: Binding(
            get: { uiState.inspectedReportItemID != nil },
            set: { if !$0 { uiState.inspectedReportItemID = nil } }
        )) {
            if let id = uiState.inspectedReportItemID,
               let item = service.items.first(where: { $0.id == id }),
               let report = item.qualityReport {
                qualityReportSheet(item: item, report: report)
            }
        }
    }

    private var polishBackendStatus: PolishBackendResolution {
        let hasKey = !(KeychainStore.loadAPIKey() ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return DocumentMarkdownPipeline.resolvePolishBackend(
            settings: settings,
            isLite: isLite,
            hasAPIKey: hasKey
        )
    }

    private var isPolishBackendAvailable: Bool {
        switch polishBackendStatus {
        case .localGeneralLLM, .byokAPI: return true
        case .unavailableSpecialistOnly, .unavailableNoAPIKey: return false
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(alignment: .center, spacing: DS.Space.m) {
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                Text(t("文档转换", "Convert Documents"))
                    .font(.title3.weight(.bold))
                Text(t("Markdown、Word、EPUB、网页与排版 PDF 互转", "Convert Markdown, Word, EPUB, HTML & typeset PDF"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: DS.Space.s)
            TagLabel(
                service.isPandocAvailable
                    ? t("Pandoc · 原生 PDF 就绪", "Pandoc · PDF Ready")
                    : t("原生排版就绪", "Native Engine Ready"),
                color: .green
            )
        }
    }

    private var missingPandocBanner: some View {
        let installState = toolInstaller.state(for: .pandoc)
        return SettingsCard(
            t("可选安装 Pandoc 以解锁全部互转", "Optional: Install Pandoc for all formats"),
            subtitle: t("免 Homebrew 下载官方静态版（双架构）", "Downloads official static Pandoc — no Homebrew needed"),
            accessory: {
                HStack(spacing: DS.Space.xs) {
                    if installState.isBusy {
                        Button(t("取消", "Cancel")) {
                            toolInstaller.cancel(tool: .pandoc)
                        }
                        .controlSize(.small)
                    } else {
                        Button(t("下载安装 Pandoc", "Install Pandoc")) {
                            toolInstaller.install(.pandoc, lang: lang) {
                                service.refreshToolAvailability(ocrBasePath: isLite ? nil : settings.ocrBasePath)
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        Button(t("手动指定…", "Locate…")) {
                            toolInstaller.locateExistingBinary(for: .pandoc, lang: lang) {
                                service.refreshToolAvailability(ocrBasePath: isLite ? nil : settings.ocrBasePath)
                            }
                        }
                        .controlSize(.small)
                        Button(t("重新检测", "Refresh")) {
                            service.refreshToolAvailability(ocrBasePath: isLite ? nil : settings.ocrBasePath)
                        }
                        .controlSize(.small)
                    }
                }
            }
        ) {
            switch installState {
            case .downloading(let progress, let stage):
                VStack(alignment: .leading, spacing: DS.Space.xs) {
                    ProgressView(value: progress)
                        .progressViewStyle(.linear)
                    Text(stage)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            case .installing(let stage):
                HStack(spacing: DS.Space.s) {
                    ProgressView().controlSize(.small)
                    Text(stage)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            case .failed(let msg):
                StatusLine(msg, kind: .warning)
            case .installed(let ver):
                StatusLine(t("已安装：\(ver)", "Installed: \(ver)"), kind: .info)
            case .idle:
                Text(t("原生 PDF 已就绪；安装 Pandoc 解锁全部互转", "Native PDF ready; Pandoc unlocks all formats"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Presets

    private var presetStrip: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            HStack(spacing: DS.Space.s) {
                Text(t("常用预设", "Presets"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                HStack(spacing: DS.Space.xs) {
                    TextField(t("预设名称", "Preset name"), text: $uiState.newPresetName)
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.small)
                        .frame(width: 130)
                    Button(t("保存预设", "Save")) {
                        service.saveCustomPreset(name: uiState.newPresetName, options: uiState.options)
                        uiState.newPresetName = ""
                    }
                    .controlSize(.small)
                    .disabled(uiState.newPresetName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    Button(t("恢复默认", "Reset")) {
                        let snap = uiState.resetToDefaults()
                        let targetUI = uiState
                        undoCenter?.offerActionUndo(message: t("已恢复文档转换默认设置", "Reset document converter defaults")) {
                            targetUI.restoreSnapshot(snap)
                            return true
                        }
                    }
                    .controlSize(.small)
                }
            }

            ScrollView(.horizontal, showsIndicators: false) { // ui-lint: allow horizontal chip row, indicator hidden
                HStack(spacing: DS.Space.s) {
                    ForEach(DocumentConversionPreset.builtIn + service.customPresets) { preset in
                        let selected = uiState.selectedPresetID == preset.id
                        HStack(spacing: DS.Space.xs) {
                            Button {
                                uiState.applyPreset(preset)
                            } label: {
                                Label(preset.localizedName(lang), systemImage: preset.icon)
                                    .font(.caption.weight(selected ? .semibold : .medium))
                                    .foregroundStyle(selected ? .black : .primary)
                            }
                            .buttonStyle(.plain)

                            if !preset.isBuiltIn {
                                Button {
                                    service.deleteCustomPreset(id: preset.id)
                                    if uiState.selectedPresetID == preset.id {
                                        uiState.selectedPresetID = nil
                                    }
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.caption2)
                                        .foregroundStyle(selected ? .black.opacity(0.7) : .secondary)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, DS.Space.m)
                        .padding(.vertical, DS.Space.xs)
                        .background(
                            selected ? Color.accentColor : Color.primary.opacity(DS.Surface.fill),
                            in: Capsule()
                        )
                        .overlay {
                            Capsule().strokeBorder(selected ? Color.clear : Color.primary.opacity(DS.Surface.stroke), lineWidth: 1)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Drop Zone

    private var dropZoneCard: some View {
        HStack(spacing: DS.Space.m) {
            Image(systemName: "doc.badge.arrow.up.fill")
                .font(.title2)
                .foregroundStyle(uiState.isDropTargeted ? Color.accentColor : .secondary)
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                Text(t("拖入单个或多个文档、或整个文件夹", "Drop document files or a folder here"))
                    .font(.callout.weight(.semibold))
                Text(
                    isLite
                        ? t("MD、TXT、DOCX、DOC、RTF、HTML、EPUB、PDF", "MD, TXT, DOCX, DOC, RTF, HTML, EPUB, PDF")
                        : t("MD、TXT、DOCX、DOC、HTML、EPUB、PDF、PPTX、XLSX", "MD, TXT, DOCX, DOC, HTML, EPUB, PDF, PPTX, XLSX")
                )
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: DS.Space.s)
            Button {
                chooseFiles()
            } label: {
                Label(t("添加文档…", "Add Documents…"), systemImage: "plus")
            }
            .controlSize(.small)
        }
        .padding(DS.Space.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            uiState.isDropTargeted ? Color.accentColor.opacity(0.14) : Color.primary.opacity(DS.Surface.fill),
            in: RoundedRectangle(cornerRadius: DS.Radius.large, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: DS.Radius.large, style: .continuous)
                .strokeBorder(
                    uiState.isDropTargeted ? Color.accentColor : Color.primary.opacity(DS.Surface.stroke),
                    style: StrokeStyle(lineWidth: uiState.isDropTargeted ? 1.8 : 1, dash: uiState.isDropTargeted ? [] : [5, 4])
                )
        }
        .onDrop(of: [.fileURL], isTargeted: $uiState.isDropTargeted) { providers in
            handleDroppedProviders(providers)
        }
    }

    // MARK: - ① Parsing Card (Collapsible, collapsed by default)

    private var parseSummaryBadges: [String] {
        var badges: [String] = []
        if !isLite {
            badges.append(uiState.options.parseFramework.localizedLabel(lang))
        } else {
            badges.append(service.isPandocAvailable ? "Pandoc" : t("原生解析", "Native"))
        }
        if uiState.options.outputFormat == .epub && uiState.options.epubAutoDetectChapters {
            badges.append(t("自动识别章节", "Auto chapters"))
        } else if uiState.options.skipHeadersFooters {
            badges.append(t("跳过页眉页脚", "Skip headers"))
        }
        return badges
    }

    private var parseSectionCard: some View {
        CollapsibleSettingsCard(
            t("1. 文档解析", "1. Parse Document"),
            subtitle: t("编码探测、解析引擎、章节切分与网页正文提取", "Encoding detection, parser, chapter split & article cleanup"),
            summaryBadges: parseSummaryBadges,
            isExpanded: $uiState.showParseSection
        ) {
            VStack(alignment: .leading, spacing: DS.Space.m) {
                if !isLite {
                    SettingsRow(t("解析框架", "Parse engine")) {
                        Picker("", selection: $uiState.options.parseFramework) {
                            ForEach(DocumentParseFramework.allCases) { fw in
                                Text(fw.localizedLabel(lang)).tag(fw)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 210)
                    }

                    if uiState.options.parseFramework == .auto || uiState.options.parseFramework == .picktypeVLM {
                        Toggle(
                            t("跳过 PDF 页眉页脚", "Skip PDF headers and footers"),
                            isOn: $uiState.options.skipHeadersFooters
                        )
                        .toggleStyle(.checkbox)
                    }

                    if uiState.options.parseFramework == .markitdown || uiState.options.parseFramework == .docling {
                        optionalFrameworkRow(uiState.options.parseFramework)
                    }
                } else {
                    Toggle(
                        t("跳过 PDF 页眉页脚", "Skip PDF headers and footers"),
                        isOn: $uiState.options.skipHeadersFooters
                    )
                    .toggleStyle(.checkbox)
                }

                Toggle(
                    t("将 PDF 整页照片图版作为高清插图嵌入 EPUB", "Embed full-page PDF photo plates as HD figures"),
                    isOn: $uiState.options.pdfEmbedFullPagePhotoPlates
                )
                .toggleStyle(.checkbox)

                if !isLite {
                    Toggle(
                        t("补跑异常页后同时保存修复版双层 PDF", "Also save repaired dual-layer PDF"),
                        isOn: $uiState.options.pdfSaveRepairedSearchablePDF
                    )
                    .toggleStyle(.checkbox)
                }

                Toggle(
                    t("网页输入仅提取正文（过滤导航与脚本）", "Extract main article from HTML inputs"),
                    isOn: $uiState.options.htmlExtractArticle
                )
                .toggleStyle(.checkbox)

                if uiState.options.outputFormat == .epub {
                    Divider()
                    HStack(spacing: DS.Space.s) {
                        Toggle(
                            t("自动识别章节与目录", "Auto-detect chapters & TOC"),
                            isOn: $uiState.options.epubAutoDetectChapters
                        )
                        .toggleStyle(.checkbox)
                        Spacer(minLength: DS.Space.xs)
                        let hasPreviewable = !uiState.previewableItems(from: service).isEmpty
                        Button(t("预览章节…", "Preview Chapters…")) {
                            uiState.refreshChapterPreview(from: service, lang: lang)
                            uiState.showChapterPreviewSheet = true
                        }
                        .controlSize(.small)
                        .disabled(!hasPreviewable || !uiState.options.epubAutoDetectChapters)
                    }

                    if uiState.options.epubAutoDetectChapters {
                        SettingsRow(t("章节规则", "Chapter rule")) {
                            Picker("", selection: $uiState.options.epubChapterRule) {
                                ForEach(ChapterRulePreset.allCases) { rule in
                                    Text(rule.localizedLabel(lang)).tag(rule)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 170)
                        }
                        if uiState.options.epubChapterRule == .custom {
                            SettingsRow(t("自定义正则", "Custom regex")) {
                                TextField(#"^第\d+章.*"#, text: $uiState.options.epubCustomChapterRegex)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.caption.monospaced())
                                    .frame(width: 240)
                            }
                        }
                        SettingsRow(t("分段方式", "Paragraph mode")) {
                            Picker("", selection: $uiState.options.epubParagraphMode) {
                                ForEach(PlainTextParagraphMode.allCases) { mode in
                                    Text(mode.localizedLabel(lang)).tag(mode)
                                }
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .frame(width: 230)
                        }
                    }
                }
            }
        }
    }

    // MARK: - ② AI Polish & ③ Convert+Translate Card (Collapsible)

    private var polishTranslateBadges: [String] {
        let polishReady = isPolishBackendAvailable
        let polishText = (polishReady && uiState.options.aiPolishLayout)
            ? t("精修：开", "Polish: On")
            : (polishReady ? t("精修：关", "Polish: Off") : t("精修：需通用模型", "Polish: Needs LLM"))
        let translateText: String = {
            if uiState.options.translateMode == .off {
                return t("翻译：关", "Translate: Off")
            }
            let target = uiState.options.useCustomTargetLanguage ? uiState.options.targetLanguage : settings.translationTargetLang
            return "\(uiState.options.translateMode.localizedLabel(lang)) · \(target.displayName)"
        }()
        return [polishText, translateText]
    }

    private var polishAndTranslateCard: some View {
        CollapsibleSettingsCard(
            t("2. 排版精修与 3. 转换并翻译", "2. AI Polish & 3. Translate"),
            subtitle: t("调用通用语言模型修复断行，或输出译文 / 双语对照", "Fix line wraps with a general LLM or translate output"),
            summaryBadges: polishTranslateBadges,
            isExpanded: $uiState.showPolishTranslateSection
        ) {
            VStack(alignment: .leading, spacing: DS.Space.m) {
                let polishBackend = polishBackendStatus
                let polishReady = isPolishBackendAvailable
                HStack(spacing: DS.Space.s) {
                    Toggle(
                        t("AI 排版精修", "AI layout polish"),
                        isOn: Binding(
                            get: { polishReady && uiState.options.aiPolishLayout },
                            set: { uiState.options.aiPolishLayout = $0 }
                        )
                    )
                    .toggleStyle(.checkbox)
                    .disabled(!polishReady)
                    Spacer(minLength: DS.Space.xs)
                    if !polishReady, let action = onOpenPolishSettings ?? onOpenTranslationSettings {
                        Button(t("前往设置…", "Settings…")) {
                            action()
                        }
                        .controlSize(.mini)
                    }
                }
                switch polishBackend {
                case .localGeneralLLM(let modelID):
                    let display = ModelCatalog.entry(id: modelID)?.localizedName(lang) ?? URL(fileURLWithPath: modelID).lastPathComponent
                    Text(t("使用本地通用模型（\(display)）修复断行与表格", "Uses local LLM (\(display)) to fix wraps and tables"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                case .byokAPI:
                    Text(t("使用已配置的云端接口修复断行与标题", "Uses configured cloud API to fix wraps and headings"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                case .unavailableSpecialistOnly:
                    StatusLine(
                        t("当前仅配专用翻译模型，需通用语言模型（如 Qwen3）或云端接口", "Dedicated MT model selected; choose a general LLM (e.g. Qwen3) or cloud API"),
                        kind: .warning
                    )
                case .unavailableNoAPIKey:
                    StatusLine(
                        t("请先在翻译设置填写云端接口密钥以启用排版精修", "Add a cloud API key in Translation Settings to enable layout polish"),
                        kind: .warning
                    )
                }

                Divider()

                SettingsRow(t("转换并翻译", "Translate output")) {
                    Picker("", selection: $uiState.options.translateMode) {
                        ForEach(DocumentTranslateMode.allCases) { mode in
                            Text(mode.localizedLabel(lang)).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 220)
                }

                if uiState.options.translateMode != .off {
                    HStack(spacing: DS.Space.m) {
                        Picker(t("目标语言", "Target"), selection: Binding(
                            get: { uiState.options.useCustomTargetLanguage ? uiState.options.targetLanguage : settings.translationTargetLang },
                            set: { next in
                                uiState.options.useCustomTargetLanguage = true
                                uiState.options.targetLanguage = next
                            }
                        )) {
                            ForEach(TranslationLanguage.allCases) { language in
                                Text(language.displayName).tag(language)
                            }
                        }
                        .frame(width: 180)

                        Spacer(minLength: DS.Space.xs)

                        let activeEngine: TranslationEngine = (isLite && settings.translationEngine == .localMLX) ? .google : settings.translationEngine
                        TagLabel(activeEngine.localizedShortLabel(lang), color: .secondary)

                        if let onOpenTranslationSettings {
                            Button(t("更改引擎…", "Engine…")) {
                                onOpenTranslationSettings()
                            }
                            .controlSize(.mini)
                        }
                    }
                }
            }
        }
    }

    // MARK: - ④ Output Format, Export Details & Output Folder

    private var outputFormatCard: some View {
        SettingsCard(t("4. 排版导出与保存位置", "4. Export & Output Folder")) {
            VStack(alignment: .leading, spacing: DS.Space.m) {
                WrappingFlowLayout(horizontalSpacing: DS.Space.s, verticalSpacing: DS.Space.s) {
                    ForEach(DocumentOutputFormat.allCases) { format in
                        let selected = uiState.options.outputFormat == format
                        Button {
                            uiState.options.outputFormat = format
                            if format == .epub {
                                uiState.options.includeTOC = true
                            }
                            uiState.selectedPresetID = nil
                        } label: {
                            Text(format.shortBadge)
                                .font(.caption.weight(selected ? .bold : .medium))
                                .foregroundStyle(selected ? .black : .primary)
                                .padding(.horizontal, DS.Space.m)
                                .padding(.vertical, DS.Space.xs)
                                .background(
                                    selected ? Color.accentColor : Color.primary.opacity(DS.Surface.fill),
                                    in: Capsule()
                                )
                                .overlay {
                                    Capsule().strokeBorder(selected ? Color.clear : Color.primary.opacity(DS.Surface.stroke), lineWidth: 1)
                                }
                        }
                        .buttonStyle(.plain)
                    }
                }

                if uiState.options.outputFormat == .pdf {
                    SettingsRow(t("排版引擎", "PDF engine")) {
                        Picker("", selection: $uiState.options.pdfEngine) {
                            ForEach(DocumentPDFEngine.allCases) { engine in
                                Text(engine.localizedLabel(lang)).tag(engine)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 240)
                    }

                    if uiState.options.pdfEngine == .typst && !service.isTypstAvailable {
                        let typstState = toolInstaller.state(for: .typst)
                        HStack(spacing: DS.Space.s) {
                            Image(systemName: "info.circle")
                                .foregroundStyle(.orange)
                            Text(t("未检测到 Typst，可下载安装或自动改用系统原生排版", "Typst not found; install directly or fall back to Native WebKit"))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Spacer(minLength: DS.Space.xs)
                            if typstState.isBusy {
                                ProgressView().controlSize(.mini)
                                Button(t("取消", "Cancel")) {
                                    toolInstaller.cancel(tool: .typst)
                                }
                                .controlSize(.mini)
                            } else {
                                Button(t("下载安装 Typst", "Install Typst")) {
                                    toolInstaller.install(.typst, lang: lang) {
                                        service.refreshToolAvailability(ocrBasePath: isLite ? nil : settings.ocrBasePath)
                                    }
                                }
                                .controlSize(.mini)
                            }
                        }
                    }

                    SettingsRow(t("纸张尺寸", "Paper size")) {
                        Picker("", selection: $uiState.options.paperSize) {
                            ForEach(DocumentPaperSize.allCases) { size in
                                Text(size.localizedLabel(lang)).tag(size)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 210)
                    }
                }

                if [.pdf, .html, .epub, .docx].contains(uiState.options.outputFormat) {
                    SettingsRow(t("视觉风格", "Visual style")) {
                        Picker("", selection: $uiState.options.stylePreset) {
                            ForEach(DocumentStylePreset.allCases) { preset in
                                Text(preset.localizedLabel(lang)).tag(preset)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 210)
                    }
                    if uiState.options.outputFormat == .docx {
                        Text(t("Word 导出将套用对应中文字体、表格与代码块样式", "Word export applies matching fonts, tables & code style"))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                if uiState.options.outputFormat == .pdf {
                    DisclosureGroup(
                        t("排版、页码与书签细节（\(uiState.options.fontSizePt)pt · \(uiState.options.pdfLineSpacing.localizedLabel(lang))）", "Typography, page numbers & bookmarks (\(uiState.options.fontSizePt)pt)"),
                        isExpanded: $uiState.showTypographyAdvanced
                    ) {
                        VStack(alignment: .leading, spacing: DS.Space.s) {
                            SettingsRow(t("正文字号", "Body font size")) {
                                Stepper(
                                    "\(uiState.options.fontSizePt) pt",
                                    value: $uiState.options.fontSizePt,
                                    in: 9...16
                                )
                                .frame(width: 120)
                            }
                            SettingsRow(t("页面边距", "Page margins")) {
                                Stepper(
                                    "\(uiState.options.marginMillimeters) mm",
                                    value: $uiState.options.marginMillimeters,
                                    in: 8...36,
                                    step: 2
                                )
                                .frame(width: 120)
                            }
                            SettingsRow(t("正文行距", "Line spacing")) {
                                Picker("", selection: $uiState.options.pdfLineSpacing) {
                                    ForEach(DocumentLineSpacing.allCases) { spacing in
                                        Text(spacing.localizedLabel(lang)).tag(spacing)
                                    }
                                }
                                .pickerStyle(.segmented)
                                .labelsHidden()
                                .frame(width: 190)
                            }
                            Toggle(
                                t("显示页眉与页码", "Show header & page numbers"),
                                isOn: $uiState.options.pdfIncludeHeaderFooter
                            )
                            .toggleStyle(.checkbox)
                            Toggle(
                                t("生成侧边栏目录书签", "Generate sidebar PDF bookmarks"),
                                isOn: $uiState.options.pdfGenerateBookmarks
                            )
                            .toggleStyle(.checkbox)
                        }
                        .padding(.top, DS.Space.s)
                    }
                    .font(.caption.weight(.medium))
                }

                if uiState.options.outputFormat == .epub {
                    DisclosureGroup(
                        t("电子书信息与排版细节（\(uiState.options.epubFirstLineIndent ? "首行缩进" : "无缩进") · 封面优化\(uiState.options.epubOptimizeCover ? "开" : "关")）", "Book metadata & typography"),
                        isExpanded: $uiState.showEPUBDetails
                    ) {
                        VStack(alignment: .leading, spacing: DS.Space.s) {
                            SettingsRow(t("电子书标题", "EPUB title")) {
                                TextField(t("留空自动使用书名（去副本号）", "Auto from filename"), text: $uiState.options.epubTitle)
                                    .textFieldStyle(.roundedBorder)
                                    .frame(width: 240)
                            }
                            SettingsRow(t("作者", "Author")) {
                                TextField(t("可选", "Optional"), text: $uiState.options.epubAuthor)
                                    .textFieldStyle(.roundedBorder)
                                    .frame(width: 240)
                            }
                            SettingsRow(t("封面图片", "Cover image")) {
                                HStack(spacing: DS.Space.s) {
                                    Text(
                                        uiState.options.epubCoverPath.isEmpty
                                            ? t("未设置", "None")
                                            : URL(fileURLWithPath: uiState.options.epubCoverPath).lastPathComponent
                                    )
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    Button(t("选择…", "Choose…")) {
                                        chooseCoverImage()
                                    }
                                    .controlSize(.small)
                                    if !uiState.options.epubCoverPath.isEmpty {
                                        Button(t("清除", "Clear")) {
                                            uiState.options.epubCoverPath = ""
                                        }
                                        .controlSize(.small)
                                    }
                                }
                            }
                            Toggle(
                                t("中文首行缩进 2 字", "CJK first-line indent (2em)"),
                                isOn: $uiState.options.epubFirstLineIndent
                            )
                            .toggleStyle(.checkbox)

                            Toggle(
                                t("封面自动优化（长边 ≤ 1600px）", "Optimize cover image (≤ 1600px)"),
                                isOn: $uiState.options.epubOptimizeCover
                            )
                            .toggleStyle(.checkbox)

                            Toggle(
                                t("竖排阅读模式（繁体/古籍）", "Vertical reading layout"),
                                isOn: $uiState.options.epubVerticalWriting
                            )
                            .toggleStyle(.checkbox)
                        }
                        .padding(.top, DS.Space.s)
                    }
                    .font(.caption.weight(.medium))
                }

                if uiState.options.outputFormat.supportsTOC {
                    HStack(spacing: DS.Space.m) {
                        Toggle(
                            t("生成文档目录", "Include table of contents"),
                            isOn: $uiState.options.includeTOC
                        )
                        .toggleStyle(.checkbox)
                        Spacer()
                        if uiState.options.includeTOC {
                            Stepper(
                                t("层级 \(uiState.options.tocDepth)", "Depth \(uiState.options.tocDepth)"),
                                value: $uiState.options.tocDepth,
                                in: 1...4
                            )
                            .frame(width: 120)
                        }
                    }
                }

                if uiState.options.outputFormat == .md {
                    Toggle(
                        t("使用 GitHub 风格表格与任务列表", "Use GitHub Flavored Markdown (GFM)"),
                        isOn: $uiState.options.useGFM
                    )
                    .toggleStyle(.checkbox)
                    Toggle(
                        t("清理多余样式标记（去 div / span 噪声）", "Strip redundant style & div/span markup"),
                        isOn: $uiState.options.cleanConvertedMarkdown
                    )
                    .toggleStyle(.checkbox)
                }

                if uiState.options.outputFormat == .md || uiState.options.outputFormat == .html {
                    Toggle(
                        t("提取内嵌图片到同名文件夹", "Extract embedded media to subfolder"),
                        isOn: $uiState.options.extractMedia
                    )
                    .toggleStyle(.checkbox)
                }

                Divider()
                SettingsRow(t("输出位置", "Output folder")) {
                    HStack(spacing: DS.Space.s) {
                        Text(
                            uiState.options.outputDirectory.isEmpty
                                ? t("与原文件同目录", "Same folder as source")
                                : uiState.options.outputDirectory
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        Button(t("更改…", "Choose…")) {
                            chooseOutputDirectory()
                        }
                        .controlSize(.small)
                        if !uiState.options.outputDirectory.isEmpty {
                            Button(t("重置", "Reset")) {
                                uiState.options.outputDirectory = ""
                            }
                            .controlSize(.small)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func optionalFrameworkRow(_ framework: DocumentParseFramework) -> some View {
        let installed = framework == .markitdown ? service.isMarkItDownAvailable : service.isDoclingAvailable
        let installing = service.installingFramework == framework
        HStack(spacing: DS.Space.s) {
            if installed {
                TagLabel(t("已安装", "Installed"), color: .green)
            } else {
                TagLabel(t("未安装", "Not installed"), color: .orange)
            }
            if let msg = service.frameworkInstallMessage {
                Text(msg)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: DS.Space.xs)
            if !installed {
                Button(installing ? t("安装中…", "Installing…") : t("安装 \(framework.localizedLabel(lang))", "Install \(framework.localizedLabel(lang))")) {
                    service.installOptionalFramework(
                        framework,
                        ocrBasePath: settings.ocrBasePath,
                        useChinaMirror: settings.useHFMirror,
                        lang: lang
                    )
                }
                .controlSize(.small)
                .disabled(installing || service.installingFramework != nil)
            }
        }
    }

    // MARK: - Queue Card

    private var queueCard: some View {
        SettingsCard(
            t("转换队列", "Conversion queue"),
            subtitle: service.items.isEmpty
                ? t("添加文档后在这里查看进度与结果", "Added documents appear here")
                : t("共 \(service.items.count) 个文档", "\(service.items.count) document(s)"),
            accessory: {
                if !service.items.isEmpty && !service.isRunning {
                    Button(t("清空列表", "Clear All")) {
                        service.clearAll()
                    }
                    .controlSize(.small)
                }
            }
        ) {
            if service.items.isEmpty {
                Text(t("尚未添加文档", "No documents queued"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, DS.Space.m)
            } else {
                VStack(alignment: .leading, spacing: DS.Space.s) {
                    ForEach(service.items) { item in
                        queueRow(item)
                    }
                }
            }
        }
    }

    private func queueRow(_ item: DocumentConversionItem) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            HStack(spacing: DS.Space.m) {
                Image(systemName: "doc.text.fill")
                    .foregroundStyle(.secondary)
                    .frame(width: 20)

                VStack(alignment: .leading, spacing: DS.Space.xs) {
                    Text(item.inputURL.lastPathComponent)
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.middle)

                    HStack(spacing: DS.Space.s) {
                        if let probe = item.probe {
                            Text(probe.localizedSummary(lang))
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                        }
                        statusLabel(item.status)
                    }
                }

                Spacer(minLength: DS.Space.s)

                if case .completed(let outURL, _, _, let route) = item.status {
                    if let report = item.qualityReport, report.hasNotableDetails {
                        Button {
                            uiState.inspectedReportItemID = item.id
                        } label: {
                            HStack(spacing: DS.Space.xs) {
                                Image(systemName: "checkmark.seal")
                                Text(report.compactBadgeText(lang))
                            }
                            .font(.caption2.weight(.medium))
                        }
                        .controlSize(.mini)
                        .buttonStyle(.bordered)
                        .help(t("查看转换质检报告", "View conversion report"))
                    }
                    TagLabel(route.badgeLabel(lang), color: .green)
                    Button {
                        NSWorkspace.shared.open(outURL)
                    } label: {
                        Image(systemName: "arrow.up.right.square")
                    }
                    .buttonStyle(.borderless)
                    .help(t("打开文件", "Open file"))
                    Button {
                        NSWorkspace.shared.activateFileViewerSelecting([outURL])
                    } label: {
                        Image(systemName: "folder")
                    }
                    .buttonStyle(.borderless)
                    .help(t("在 Finder 中显示", "Reveal in Finder"))
                }

                Button {
                    if item.status.isBusy {
                        service.cancelItem(id: item.id)
                    } else {
                        service.removeItem(id: item.id)
                    }
                } label: {
                    Image(systemName: item.status.isBusy ? "stop.circle" : "xmark.circle")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
            }

            if let report = item.pdfInspection, report.needsUserAttention {
                pdfInspectionBanner(item: item, report: report)
            }
        }
        .padding(.horizontal, DS.Space.m)
        .padding(.vertical, DS.Space.s)
        .background(Color.primary.opacity(DS.Surface.fill), in: RoundedRectangle(cornerRadius: DS.Radius.medium, style: .continuous))
    }

    private func pdfInspectionBanner(item: DocumentConversionItem, report: PDFInspectionReport) -> some View {
        let tint: Color = report.verdict == .scannedUnOCRd ? .red : .orange
        let metrics = report.localizedMetricsSummary(lang)
        return VStack(alignment: .leading, spacing: DS.Space.xs) {
            HStack(spacing: DS.Space.s) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(tint)
                Text(report.verdict.localizedTitle(lang))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(tint)
                TagLabel(t("健康度 \(report.healthScore)/100", "Health \(report.healthScore)/100"), color: tint)
                if !metrics.isEmpty {
                    Text(metrics)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                Spacer(minLength: 0)
            }

            HStack(spacing: DS.Space.s) {
                Button {
                    service.setPDFActionChoice(for: item.id, choice: .reOCRAbnormalPages)
                } label: {
                    Label(PDFInspectionActionChoice.reOCRAbnormalPages.localizedTitle(lang), systemImage: "doc.viewfinder")
                        .font(.caption2.weight(.semibold))
                }
                .controlSize(.mini)
                .buttonStyle(.bordered)
                .tint(item.pdfActionChoice == .reOCRAbnormalPages ? .accentColor : .secondary)

                Button {
                    service.setPDFActionChoice(for: item.id, choice: .deepCleanTextLayer)
                } label: {
                    Label(PDFInspectionActionChoice.deepCleanTextLayer.localizedTitle(lang), systemImage: "sparkles")
                        .font(.caption2.weight(.semibold))
                }
                .controlSize(.mini)
                .buttonStyle(.bordered)
                .tint(item.pdfActionChoice == .deepCleanTextLayer ? .accentColor : .secondary)

                if onSendInspectedPDFToBatchOCR != nil || onSendToBatchOCR != nil {
                    Button {
                        if let handoff = onSendInspectedPDFToBatchOCR {
                            handoff(item.inputURL, item.pdfInspection)
                        } else {
                            onSendToBatchOCR?([item.inputURL])
                        }
                        service.removeItem(id: item.id)
                    } label: {
                        Label(PDFInspectionActionChoice.sendToBatchOCR.localizedTitle(lang), systemImage: "arrow.up.forward.square")
                            .font(.caption2.weight(.semibold))
                    }
                    .controlSize(.mini)
                    .buttonStyle(.bordered)
                }

                Spacer(minLength: 0)
                if item.pdfActionChoice == nil && settings.docConvertAutoOCRMissingPages && !report.emptyPages.isEmpty {
                    Text(t("转换时自动补跑缺字页", "Auto-OCR on convert"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            if !isLite && item.pdfActionChoice == .reOCRAbnormalPages {
                Toggle(
                    t("同时保存修复后的无损双层 PDF", "Save repaired lossless PDF alongside"),
                    isOn: $uiState.options.pdfSaveRepairedSearchablePDF
                )
                .toggleStyle(.checkbox)
                .font(.caption2)
            }

            if !report.photoPlatePages.isEmpty && !uiState.options.pdfEmbedFullPagePhotoPlates {
                Text(t(
                    "含 \(report.photoPlatePages.count) 页图版：默认仅留文字，可在上方开启整页嵌入",
                    "\(report.photoPlatePages.count) photo plates: text only; enable plate embed above"
                ))
                .font(.caption2)
                .foregroundStyle(.secondary)
                .help(t(
                    "逐张裁图请使用完整版「内置视觉版面」解析框架",
                    "Use Full Layout Vision to split individual photos"
                ))
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, DS.Space.s)
        .padding(.vertical, DS.Space.xs)
        .background(tint.opacity(0.08), in: RoundedRectangle(cornerRadius: DS.Radius.small, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: DS.Radius.small, style: .continuous)
                .strokeBorder(tint.opacity(0.28), lineWidth: 1)
        }
    }

    @ViewBuilder
    private func statusLabel(_ status: DocumentConversionItemStatus) -> some View {
        switch status {
        case .queued:
            Text(t("等待中", "Queued"))
                .font(.caption2)
                .foregroundStyle(.secondary)
        case .converting(let stage):
            HStack(spacing: DS.Space.xs) {
                ProgressView().controlSize(.mini)
                Text(stage)
                    .font(.caption2)
                    .foregroundStyle(.orange)
            }
        case .completed(_, let bytes, let ms, _):
            Text("\(MediaProbeInfo.formatBytes(bytes)) · \(ms) ms")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.green)
        case .failed(let msg):
            Text(msg)
                .font(.caption2)
                .foregroundStyle(.red)
                .lineLimit(2)
        case .cancelled:
            Text(t("已取消", "Cancelled"))
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Bottom Bar

    private var bottomActionBar: some View {
        HStack(spacing: DS.Space.m) {
            let doneCount = service.items.filter { $0.status.isCompleted }.count
            let pendingCount = service.items.filter {
                switch $0.status {
                case .queued, .failed, .cancelled: true
                default: false
                }
            }.count
            Text(uiState.statusNote ?? t("待处理 \(pendingCount) · 已完成 \(doneCount)", "Queued \(pendingCount) · Done \(doneCount)"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Spacer()

            if doneCount > 0 && !service.isRunning {
                Button(t("清除已完成", "Clear Done")) {
                    service.clearCompleted()
                }
                .controlSize(.small)
            }

            if service.isRunning {
                Button(t("全部取消", "Cancel All")) {
                    service.cancelAll()
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
            } else {
                Button {
                    var effOpts = uiState.options
                    if !isPolishBackendAvailable {
                        effOpts.aiPolishLayout = false
                    }
                    uiState.syncExcludedChaptersToOptions()
                    effOpts.epubExcludedChapterLines = uiState.options.epubExcludedChapterLines
                    let ctx = DocumentConversionRuntimeContext(
                        settings: settings,
                        isLite: isLite,
                        mlxManager: mlxManager,
                        lexiconStore: lexiconStore
                    )
                    service.startConversion(options: effOpts, context: ctx, lang: lang, playSound: settings.playSound)
                } label: {
                    Label(t("开始转换", "Start Conversion"), systemImage: "play.fill")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)
                .disabled(pendingCount == 0)
            }
        }
        .padding(.horizontal, DS.Space.page)
        .padding(.vertical, DS.Space.m)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }

    // MARK: - File Pickers & Drop

    private var activeSourceKind: DocumentSourceKind {
        if let busy = service.items.first(where: { $0.status.isBusy }) {
            return DocumentSourceKind.infer(fromExtension: busy.inputURL.pathExtension)
        }
        if let pending = service.items.first(where: { !$0.status.isCompleted }) {
            return DocumentSourceKind.infer(fromExtension: pending.inputURL.pathExtension)
        }
        if let first = service.items.first {
            return DocumentSourceKind.infer(fromExtension: first.inputURL.pathExtension)
        }
        return .structured
    }

    private func documentPipelineStrip(ui: PipelineStripUIState) -> some View {
        let bp = PipelineBlueprintFactory.documentConvert(
            settings: settings,
            options: uiState.options,
            isLite: isLite,
            pandocReady: service.isPandocAvailable,
            typstReady: service.isTypstAvailable,
            sourceKind: activeSourceKind,
            lang: lang
        )
        let snap = pipelineTelemetry?.snapshot(for: .documentConvert) ?? .idle
        return InteractivePipelineView(
            blueprint: bp,
            snapshot: snap,
            uiState: ui,
            lang: lang,
            hoverStyle: settings.buttonHoverStyle,
            onToggleNode: { stage, enabled in
                switch stage {
                case .docClean:
                    uiState.options.cleanConvertedMarkdown = enabled
                    return .applied()
                case .docStructure:
                    if uiState.options.outputFormat == .epub {
                        uiState.options.epubAutoDetectChapters = enabled
                        return .applied()
                    }
                    return .blocked(reason: t("仅 EPUB 输出可关闭分章", "Only EPUB output can toggle chapters"))
                case .docPolish:
                    if enabled && !isPolishBackendAvailable {
                        let reason: String = {
                            switch polishBackendStatus {
                            case .unavailableSpecialistOnly:
                                return t("排版精修需要通用语言模型（如 Qwen3）或云端接口，当前仅配置了专用翻译模型", "Layout polish needs a general LLM (e.g. Qwen3) or cloud API; only a dedicated MT model is set")
                            case .unavailableNoAPIKey:
                                return t("排版精修需要先在翻译设置填写云端 API 密钥", "Add a cloud API key in Translation Settings to enable layout polish")
                            default:
                                return t("排版精修暂不可用，请检查模型或接口设置", "Layout polish unavailable; check model or API settings")
                            }
                        }()
                        return .blocked(
                            reason: reason,
                            actionLabel: isLite ? t("前往翻译设置…", "Translation Settings…") : t("前往模型/设置…", "Models & Settings…"),
                            actionID: "openPolishSettings"
                        )
                    }
                    uiState.options.aiPolishLayout = enabled
                    return .applied()
                case .docTranslate:
                    uiState.options.translateMode = enabled ? .bilingual : .off
                    return .applied()
                default:
                    return .blocked(reason: t("核心步骤不可跳过，点击可跳转到下方设置", "Core step cannot be skipped; click to jump to settings"))
                }
            },
            onSelectNode: { node in
                switch node.id {
                case .docInspect, .docExtract, .docClean, .docStructure, .docParse:
                    uiState.showParseSection = true
                    uiState.focusSection("docParse")
                case .docPolish, .docTranslate:
                    uiState.showPolishTranslateSection = true
                    uiState.focusSection("docPolishTranslate")
                case .docExport:
                    uiState.focusSection("docExport")
                default:
                    break
                }
            },
            onNoticeAction: { actionID in
                if actionID == "openPolishSettings" {
                    (onOpenPolishSettings ?? onOpenTranslationSettings)?()
                } else if actionID == "installPandoc" {
                    toolInstaller.install(.pandoc, lang: lang) {
                        service.refreshToolAvailability(ocrBasePath: isLite ? nil : settings.ocrBasePath)
                    }
                }
            },
            onDropInputURLs: { urls in service.addInputsAsync(urls) },
            onPickInput: { chooseFiles() },
            onRun: {
                if service.items.isEmpty {
                    chooseFiles()
                } else {
                    var effOpts = uiState.options
                    if !isPolishBackendAvailable {
                        effOpts.aiPolishLayout = false
                    }
                    uiState.syncExcludedChaptersToOptions()
                    effOpts.epubExcludedChapterLines = uiState.options.epubExcludedChapterLines
                    let ctx = DocumentConversionRuntimeContext(
                        settings: settings,
                        isLite: isLite,
                        mlxManager: mlxManager,
                        lexiconStore: lexiconStore
                    )
                    service.startConversion(options: effOpts, context: ctx, lang: lang, playSound: settings.playSound)
                }
            },
            onStop: { service.cancelAll() }
        )
    }

    private func chooseFiles() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        let baseExts = isLite
            ? DocumentConverterService.supportedInputExtensions.subtracting(["pptx", "xlsx"])
            : DocumentConverterService.supportedInputExtensions
        panel.allowedContentTypes = Array(baseExts).sorted().compactMap { UTType(filenameExtension: $0) }
        if panel.runModal() == .OK {
            service.addInputsAsync(panel.urls)
        }
    }

    private func chooseOutputDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            uiState.options.outputDirectory = url.path
        }
    }

    private func chooseCoverImage() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.png, .jpeg, .heic, .tiff]
        if panel.runModal() == .OK, let url = panel.url {
            uiState.options.epubCoverPath = url.path
        }
    }

    // MARK: - Chapter Preview Sheet

    private var chapterPreviewSheet: some View {
        VStack(alignment: .leading, spacing: DS.Space.m) {
            HStack(alignment: .center, spacing: DS.Space.m) {
                VStack(alignment: .leading, spacing: DS.Space.xs) {
                    Text(t("章节结构预览", "Chapter Structure Preview"))
                        .font(.headline)
                    let activeCount = uiState.previewChapters.filter { !uiState.excludedChapterLines.contains($0.id) }.count
                    Text(
                        uiState.previewSourceFilename.isEmpty
                            ? t("未选择文本文件", "No text file selected")
                            : t(
                                "\(uiState.previewSourceFilename) · \(uiState.previewDetectedEncoding) · 已选 \(activeCount)/\(uiState.previewChapters.count) 章",
                                "\(uiState.previewSourceFilename) · \(uiState.previewDetectedEncoding) · \(activeCount)/\(uiState.previewChapters.count) chapters"
                            )
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                }
                Spacer()
                Button(t("完成", "Done")) {
                    uiState.syncExcludedChaptersToOptions()
                    uiState.showChapterPreviewSheet = false
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }

            HStack(spacing: DS.Space.m) {
                let candidates = uiState.previewableItems(from: service)
                if candidates.count > 1 {
                    Picker(t("文件", "File"), selection: Binding(
                        get: { uiState.previewSourcePath },
                        set: { nextPath in
                            if let item = candidates.first(where: { $0.inputURL.standardizedFileURL.path == nextPath }) {
                                uiState.refreshChapterPreview(from: service, lang: lang, targetURL: item.inputURL)
                            }
                        }
                    )) {
                        ForEach(candidates) { item in
                            Text(item.inputURL.lastPathComponent).tag(item.inputURL.standardizedFileURL.path)
                        }
                    }
                    .frame(maxWidth: 220)
                }

                Picker(t("规则", "Rule"), selection: $uiState.options.epubChapterRule) {
                    ForEach(ChapterRulePreset.allCases) { rule in
                        Text(rule.localizedLabel(lang)).tag(rule)
                    }
                }
                .frame(width: 190)
                .onChange(of: uiState.options.epubChapterRule) { _, _ in
                    uiState.excludedChapterLines.removeAll()
                    uiState.refreshChapterPreview(from: service, lang: lang)
                }

                if uiState.options.epubChapterRule == .custom {
                    TextField(#"^第\d+章.*"#, text: $uiState.options.epubCustomChapterRegex)
                        .textFieldStyle(.roundedBorder)
                        .font(.caption.monospaced())
                    Button(t("重算", "Apply")) {
                        uiState.excludedChapterLines.removeAll()
                        uiState.refreshChapterPreview(from: service, lang: lang)
                    }
                    .controlSize(.small)
                }

                Spacer()

                if !uiState.excludedChapterLines.isEmpty {
                    Button(t("恢复全部", "Restore All")) {
                        uiState.excludedChapterLines.removeAll()
                    }
                    .controlSize(.small)
                }
            }

            Divider()

            if uiState.previewIsLoading {
                HStack(spacing: DS.Space.s) {
                    ProgressView().controlSize(.small)
                    Text(t("正在提取章节结构…", "Extracting chapters…"))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let err = uiState.previewError {
                StatusLine(err, kind: .warning)
                Spacer()
            } else if uiState.previewChapters.isEmpty {
                VStack(spacing: DS.Space.s) {
                    Image(systemName: "doc.text.magnifyingglass")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                    Text(t("当前规则未识别到章节标题，可尝试切换规则或自定义正则", "No chapters matched. Try another rule or custom regex."))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.vertical) {
                    LazyVStack(alignment: .leading, spacing: DS.Space.xs) {
                        ForEach(uiState.previewChapters) { chapter in
                            let included = !uiState.excludedChapterLines.contains(chapter.id)
                            HStack(spacing: DS.Space.s) {
                                Toggle("", isOn: Binding(
                                    get: { included },
                                    set: { keep in
                                        if keep {
                                            uiState.excludedChapterLines.remove(chapter.id)
                                        } else {
                                            uiState.excludedChapterLines.insert(chapter.id)
                                        }
                                    }
                                ))
                                .toggleStyle(.checkbox)
                                .labelsHidden()

                                Text("L\(chapter.lineNumber)")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .frame(width: 52, alignment: .trailing)

                                Text(chapter.title)
                                    .font(chapter.level == 1 && uiState.previewHasVolumes ? .callout.weight(.bold) : .callout.weight(.medium))
                                    .foregroundStyle(included ? .primary : .secondary)
                                    .strikethrough(!included)
                                    .lineLimit(1)
                                    .padding(.leading, chapter.level > 1 ? DS.Space.l : 0)

                                Spacer(minLength: DS.Space.s)

                                Text(chapter.previewSnippet)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .frame(maxWidth: 200, alignment: .trailing)
                            }
                            .padding(.horizontal, DS.Space.s)
                            .padding(.vertical, DS.Space.xs)
                            .background(
                                Color.primary.opacity(included ? DS.Surface.fill : 0),
                                in: RoundedRectangle(cornerRadius: DS.Radius.small, style: .continuous)
                            )
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .macOSScrollGutter(leading: DS.Space.xs, bottom: DS.Space.s)
            }
        }
        .padding(DS.Space.l)
        .frame(width: 620, height: 480)
    }

    // MARK: - Quality Report Sheet

    private func qualityReportSheet(item: DocumentConversionItem, report: DocumentConversionQualityReport) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.m) {
            HStack(spacing: DS.Space.m) {
                VStack(alignment: .leading, spacing: DS.Space.xs) {
                    Text(t("转换质检报告", "Conversion Quality Report"))
                        .font(.headline)
                    Text(item.inputURL.lastPathComponent)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer()
                Button(t("完成", "Done")) {
                    uiState.inspectedReportItemID = nil
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }

            Divider()

            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: DS.Space.s) {
                    if let enc = report.detectedEncoding {
                        reportRow(t("源编码", "Encoding"), enc)
                    }
                    if report.chaptersDetected > 0 {
                        reportRow(t("识别章节", "Chapters"), "\(report.chaptersDetected)")
                    }
                    if report.reOCRdPagesCount > 0 {
                        reportRow(t("补跑 OCR 页数", "Re-OCR pages"), "\(report.reOCRdPagesCount)")
                    }
                    if report.headersRemoved > 0 {
                        reportRow(t("移除页眉页脚", "Headers removed"), "\(report.headersRemoved)")
                    }
                    if report.ocrWordsRepaired > 0 {
                        reportRow(t("离线修复词数", "OCR words fixed"), "\(report.ocrWordsRepaired)")
                    }
                    if report.usedCoreMLReflow || report.coremlBoundariesEvaluated > 0 || report.coremlReflowMergedBreaks > 0 {
                        reportRow(
                            t("自研 CoreML 断行判定", "CoreML boundary checks"),
                            report.usedCoreMLReflow
                                ? t("\(report.coremlBoundariesEvaluated) 处（已启用）", "\(report.coremlBoundariesEvaluated) (active)")
                                : "\(report.coremlBoundariesEvaluated)"
                        )
                        if report.coremlReflowMergedBreaks > 0 {
                            reportRow(t("CoreML 合并断行", "CoreML breaks merged"), "\(report.coremlReflowMergedBreaks)")
                        }
                        if report.coremlReflowHyphens > 0 {
                            reportRow(t("词典接回连字符", "Hyphens rejoined"), "\(report.coremlReflowHyphens)")
                        }
                    }
                    if report.blankLinesCollapsed > 0 {
                        reportRow(t("折叠多余空行", "Blanks collapsed"), "\(report.blankLinesCollapsed)")
                    }
                    if report.imagesExtracted > 0 {
                        reportRow(t("提取内嵌插图", "Images extracted"), "\(report.imagesExtracted)")
                    }
                    if report.captionsBound > 0 {
                        reportRow(t("绑定图注数量", "Captions bound"), "\(report.captionsBound)")
                    }
                    if report.photoPlatesEmbedded > 0 {
                        reportRow(t("嵌入整页图版", "Photo plates"), "\(report.photoPlatesEmbedded)")
                    }
                    if report.obsidianImagesResolved > 0 {
                        reportRow(t("解析双链图片", "Wiki images"), "\(report.obsidianImagesResolved)")
                    }
                    if report.remoteImagesLocalized > 0 {
                        reportRow(t("下载网页图片", "Web images"), "\(report.remoteImagesLocalized)")
                    }
                    if report.l2PolishedBlocks > 0 {
                        reportRow(t("L2 精修段落", "L2 polished"), "\(report.l2PolishedBlocks)")
                    }
                    if report.l2SkippedCleanBlocks > 0 {
                        reportRow(t("直通干净段落", "Clean kept verbatim"), "\(report.l2SkippedCleanBlocks)")
                    }
                    if let repairedPDF = report.repairedSearchablePDFPath {
                        reportRow(t("修复版双层 PDF", "Repaired PDF"), repairedPDF)
                    }

                    if !report.warnings.isEmpty {
                        Divider()
                        Text(t("提示", "Notes"))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.orange)
                        ForEach(Array(report.warnings.enumerated()), id: \.offset) { _, msg in
                            StatusLine(msg, kind: .warning)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .macOSScrollGutter(leading: DS.Space.xs, bottom: DS.Space.s)
        }
        .padding(DS.Space.l)
        .frame(width: 440, height: 360)
    }

    private func reportRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label)
                .font(.callout)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(.callout.monospacedDigit().weight(.medium))
        }
        .padding(.horizontal, DS.Space.s)
        .padding(.vertical, DS.Space.xs)
        .background(Color.primary.opacity(DS.Surface.fill), in: RoundedRectangle(cornerRadius: DS.Radius.small, style: .continuous))
    }

    private func handleDroppedProviders(_ providers: [NSItemProvider]) -> Bool {
        var matched = false
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            matched = true
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                let url: URL? = {
                    if let u = item as? URL { return u }
                    if let data = item as? Data { return URL(dataRepresentation: data, relativeTo: nil) }
                    return nil
                }()
                if let url {
                    Task.detached(priority: .userInitiated) {
                        let docURLs = DocumentConverterService.collectSupportedInputs(from: [url])
                        let mediaURLs = docURLs.isEmpty ? MediaConverterService.collectSupportedInputs(from: [url]) : []
                        await MainActor.run {
                            if !docURLs.isEmpty {
                                service.addInputsAsync(docURLs)
                            } else if !mediaURLs.isEmpty, let onRoutedMediaURLs {
                                onRoutedMediaURLs(mediaURLs)
                            }
                        }
                    }
                }
            }
        }
        return matched
    }
}
