import AppKit
import LocalOCRCore
import SwiftUI
import UniformTypeIdentifiers

struct BatchOCRWindowView: View {
    @Bindable var settings: AppSettings
    let batchManager: BatchOCRManager
    let uiState: UIInteractionState
    var lexiconStore: LexiconStore? = nil
    var openLexicon: (() -> Void)? = nil
    var openModelsForRole: ((ModelRole) -> Void)? = nil

    private var lang: AppLanguage { settings.appLanguage }
    private func t(_ zh: String, _ en: String) -> String { L10n.t(zh, en, lang) }

    private var isDropTargeted: Bool { uiState.batchDropTargeted }
    private var isComicMode: Bool { settings.batchWorkbenchMode == .comicTranslate }

    private var secondRegionChoices: [DiscoveredModel] {
        let first = settings.selectedTextRegionsModel.lowercased()
        return uiState.installedModels.models(for: .textRegions).filter { $0.id.lowercased() != first }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            headerRow
                .padding(.horizontal, 24)
                .padding(.top, 16)
                .padding(.bottom, 12)

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        modeSwitcherBar
                        batchPipelineStrip
                        dropZone
                        engineModeSection
                            .id("batchEngine")
                            .searchHighlight(uiState.batchHighlightedSection == "batchEngine")
                        translationOptionsSection
                            .id("batchTranslate")
                            .searchHighlight(uiState.batchHighlightedSection == "batchTranslate")
                        if isComicMode {
                            comicOptionsSection
                                .id("batchComicSettings")
                                .searchHighlight(uiState.batchHighlightedSection == "batchComicSettings")
                        }
                        formatSelectionSection
                            .id("batchExport")
                            .searchHighlight(uiState.batchHighlightedSection == "batchExport")
                        outputLocationSection
                        fileQueueSection
                    }
                }
                .pageScrollGutter(bottom: 14)
                .clipped()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .onChange(of: uiState.batchScrollTarget) { _, target in
                    guard let target else { return }
                    withAnimation(.easeOut(duration: 0.16)) {
                        proxy.scrollTo(target, anchor: .top)
                    }
                    uiState.batchScrollTarget = nil
                }
            }

            Divider()
                .opacity(0.28)
                .padding(.horizontal, 24)

            actionFooter
                .padding(.horizontal, 24)
                .padding(.vertical, 12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(nsColor: .windowBackgroundColor))
        .onDrop(of: [.fileURL], isTargeted: Binding(
            get: { uiState.batchDropTargeted },
            set: { uiState.batchDropTargeted = $0 }
        )) { providers in
            handleDrop(providers: providers)
        }
    }

    private var headerRow: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(isComicMode ? t("漫画 / 图文原位翻译", "Manga & In-place Translation") : t("批量 OCR", "Batch OCR"))
                    .font(.title3.weight(.semibold))
                Text(settings.batchWorkbenchMode.localizedSubtitle(lang))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            if let lexiconStore {
                let count = lexiconStore.selectedCount(scope: .ocr)
                Button {
                    openLexicon?()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "books.vertical.fill").font(.caption2)
                        Text(t("词库 \(SubtitleWindowView.compact(count, lang)) 词 · 场景：\(lexiconStore.activeScenePreset?.name ?? "未选")", "Lexicon \(SubtitleWindowView.compact(count, lang)) · Scene: \(lexiconStore.activeScenePreset?.name ?? "none")")) // ui-lint: allow counts and scene name
                            .font(.caption2.weight(.semibold))
                            .lineLimit(1)
                    }
                    .fixedSize()
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.accentColor.opacity(0.14), in: Capsule())
                }
                .buttonStyle(.plain)
                .help(t("识别和翻译会用这些词（本次专属词优先）。点开「设置 › 领域词库」", "OCR and translation use these terms. Click to open Settings › Lexicon"))
            }
            Button(t("恢复默认", "Reset")) {
                let prevEngine = settings.batchEngineMode
                let prevPolicy = settings.batchPDFOCRPolicy
                let prevDocFormats = settings.batchFormats
                let prevComicFormats = settings.comicBatchFormats
                let prevTranslate = settings.batchTranslateEnabled
                let prevUseCustom = settings.batchUseCustomOutputDir
                let prevDir = settings.batchCustomOutputDir
                let prevSFX = settings.comicSFXStrategy
                let prevVertical = settings.comicVerticalTypesetting
                let prevCompress = settings.comicPDFCompressionEnabled
                let prevSecondRegion = settings.secondTextRegionsModel
                let targetSettings = settings
                let resetComic = isComicMode
                targetSettings.batchEngineMode = .auto
                targetSettings.batchUseCustomOutputDir = false
                targetSettings.batchCustomOutputDir = ""
                if resetComic {
                    targetSettings.comicBatchFormats = [.translatedPDF]
                    targetSettings.comicSFXStrategy = .sideNote
                    targetSettings.comicVerticalTypesetting = true
                    targetSettings.comicPDFCompressionEnabled = true
                    targetSettings.secondTextRegionsModel = ""
                } else {
                    targetSettings.batchPDFOCRPolicy = .smartIncremental
                    targetSettings.batchFormats = [.searchablePDF, .markdown]
                    targetSettings.batchTranslateEnabled = false
                }
                uiState.historyActions.offerActionUndo(
                    message: resetComic ? t("已恢复漫画翻译默认设置", "Reset manga translation defaults") : t("已恢复批量识别默认设置", "Reset batch OCR defaults")
                ) {
                    targetSettings.batchEngineMode = prevEngine
                    targetSettings.batchPDFOCRPolicy = prevPolicy
                    targetSettings.batchFormats = prevDocFormats
                    targetSettings.comicBatchFormats = prevComicFormats
                    targetSettings.batchTranslateEnabled = prevTranslate
                    targetSettings.batchUseCustomOutputDir = prevUseCustom
                    targetSettings.batchCustomOutputDir = prevDir
                    targetSettings.comicSFXStrategy = prevSFX
                    targetSettings.comicVerticalTypesetting = prevVertical
                    targetSettings.comicPDFCompressionEnabled = prevCompress
                    targetSettings.secondTextRegionsModel = prevSecondRegion
                    return true
                }
            }
            .controlSize(.small)
            .disabled(batchManager.jobState.isRunning)

            HoverGlassPillButton(
                id: "batch-add-files",
                title: t("添加文件/文件夹", "Add Files/Folders"),
                copiedTitle: nil,
                systemImage: "plus",
                uiState: uiState
            ) {
                pickFilesAndFolders()
            }
            .disabled(batchManager.jobState.isRunning)
        }
    }

    private var modeSwitcherBar: some View {
        HStack(spacing: DS.Space.m) {
            OptionButtons(
                t("处理模式", "Workflow Mode"),
                options: BatchWorkbenchMode.allCases.map { .init($0, $0.localizedTitle(lang), systemImage: $0.systemImage) },
                selection: $settings.batchWorkbenchMode
            )
            .fixedSize(horizontal: true, vertical: false)
            .disabled(batchManager.jobState.isRunning)

            Spacer(minLength: 0)

            Text(isComicMode
                 ? t("仅展示漫画原位翻译所需步骤", "Shows only comic in-place steps")
                 : t("不含漫画气泡与擦字步骤", "No comic bubble or inpaint steps"))
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, DS.Space.m)
        .padding(.vertical, DS.Space.s)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: DS.Radius.medium, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: DS.Radius.medium, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        }
    }

    private var dropZone: some View {
        Button {
            pickFilesAndFolders()
        } label: {
            VStack(spacing: 8) {
                Image(systemName: isDropTargeted ? "arrow.down.doc.fill" : (isComicMode ? "rectangle.3.group.bubble" : "tray.and.arrow.down"))
                    .font(.title2)
                    .foregroundStyle(isDropTargeted ? Color.accentColor : Color.secondary)
                Text(isDropTargeted
                     ? t("松开添加到批量队列", "Release to add to batch queue")
                     : (isComicMode
                        ? t("点击选择或拖放 .cbz 漫画包、扫描 PDF 或漫画图片到这里", "Click or drop .cbz manga archives, scanned PDFs, or comic images here")
                        : t("点击选择或拖放 PDF、图片或文件夹到这里（拖入 .cbz 会自动切到漫画模式）", "Click or drop PDFs, images, or folders here (.cbz auto-switches to Manga mode)")))
                    .font(.callout.weight(.medium))
                Text(t("结果放在原文件旁边，不覆盖原件", "Saved next to the original, never overwriting it"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(
                        isDropTargeted ? Color.accentColor : Color.primary.opacity(0.10),
                        lineWidth: isDropTargeted ? 2 : 1
                    )
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(batchManager.jobState.isRunning)
    }

    private var engineModeSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(t("识别引擎", "OCR Engine"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                OptionButtons(
                    t("识别引擎", "OCR Engine"),
                    options: BatchEngineMode.allCases.map { .init($0, $0.localizedDisplayName(lang)) },
                    selection: $settings.batchEngineMode
                )
                .fixedSize(horizontal: true, vertical: false)
                .disabled(batchManager.jobState.isRunning)
            }
            Text(settings.batchEngineMode.localizedHint(lang))
                .font(.caption2)
                .foregroundStyle(.secondary)

            if !isComicMode {
                HStack {
                    Text(t("PDF 已有文字层", "Existing PDF Text Layer"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    OptionButtons(
                        t("PDF 已有文字层", "Existing PDF Text Layer"),
                        options: BatchPDFOCRPolicy.allCases.map { .init($0, $0.localizedShortTitle(lang)) },
                        selection: $settings.batchPDFOCRPolicy
                    )
                    .fixedSize(horizontal: true, vertical: false)
                    .disabled(batchManager.jobState.isRunning)
                }
                .padding(.top, DS.Space.xs)
                Text(settings.batchPDFOCRPolicy.localizedHint(lang))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var formatSelectionSection: some View {
        let formatPool = isComicMode ? BatchExportFormat.comicFormats : BatchExportFormat.documentFormats
        let activeFormats = settings.activeBatchFormats(for: settings.batchWorkbenchMode)
        return VStack(alignment: .leading, spacing: 8) {
            Text(isComicMode ? t("漫画导出格式（可多选）", "Manga Export Formats (Multi-select)") : t("文档导出格式（可多选）", "Document Export Formats (Multi-select)"))
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            WrappingFlowLayout(horizontalSpacing: 8, verticalSpacing: 8) {
                ForEach(formatPool) { fmt in
                    let isSelected = activeFormats.contains(fmt)
                    Button {
                        batchManager.toggleFormat(fmt)
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                            Text(fmt.localizedDisplayName(lang))
                                .font(.caption)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(
                            isSelected ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.05),
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                        )
                        .overlay {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(isSelected ? Color.accentColor.opacity(0.45) : Color.primary.opacity(0.08), lineWidth: 1)
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(batchManager.jobState.isRunning)
                }
            }
        }
    }

    private var translationOptionsSection: some View {
        HStack(spacing: 8) {
            Toggle(t("同时输出译文 MD", "Export Translated MD"), isOn: $settings.batchTranslateEnabled)
                .toggleStyle(.checkbox)
                .font(.caption)
                .fixedSize(horizontal: true, vertical: false)
                .disabled(batchManager.jobState.isRunning)

            Spacer()

            Text(t("目标语", "Target"))
                .font(.caption2)
                .foregroundStyle(.secondary)
            Picker("", selection: $settings.translationTargetLang) {
                ForEach(TranslationLanguage.allCases) { item in
                    Text(item.displayName).tag(item)
                }
            }
            .labelsHidden()
            .frame(width: 96)
            .disabled(batchManager.jobState.isRunning)

            Picker("", selection: $settings.translationEngine) {
                ForEach(TranslationEngine.allCases.filter { $0 != .appleOffline }) { eng in
                    Text(eng.localizedShortLabel(lang)).tag(eng)
                }
            }
            .labelsHidden()
            .frame(width: 112)
            .disabled(batchManager.jobState.isRunning)

            if settings.translationPersona != .general {
                Text(settings.translationPersona.shortBadge)
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(.tint.opacity(0.14), in: Capsule())
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        }
    }

    private var comicOptionsSection: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            HStack {
                Text(t("漫画排版与拟声词", "Manga Typesetting & SFX"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button(t("配置漫画模型…", "Manga Models…")) {
                    openModelsForRole?(.textRegions)
                }
                .controlSize(.mini)
            }

            HStack(spacing: DS.Space.m) {
                HStack(spacing: DS.Space.xs) {
                    Text(t("拟声词", "SFX"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Picker("", selection: $settings.comicSFXStrategy) {
                        ForEach(ComicSFXStrategy.allCases) { sfx in
                            Text(sfx.localizedDisplayName(lang)).tag(sfx)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 220)
                    .disabled(batchManager.jobState.isRunning)
                }

                Spacer(minLength: DS.Space.s)

                HStack(spacing: DS.Space.xs) {
                    Text(t("第二区域模型", "2nd region"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Picker("", selection: $settings.secondTextRegionsModel) {
                        Text(t("不使用", "Off")).tag("")
                        ForEach(secondRegionChoices, id: \.id) { model in
                            Text(ModelCatalog.entry(id: model.id)?.localizedName(lang) ?? model.displayName).tag(model.id)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 170)
                    .disabled(secondRegionChoices.isEmpty || batchManager.jobState.isRunning)
                }
            }

            HStack(spacing: DS.Space.l) {
                Toggle(t("细长气泡里竖排中文", "Vertical Chinese in tall bubbles"), isOn: $settings.comicVerticalTypesetting)
                    .toggleStyle(.checkbox)
                    .font(.caption)
                    .disabled(batchManager.jobState.isRunning)

                Toggle(t("压缩输出 PDF 的图片", "Compress images in output PDFs"), isOn: $settings.comicPDFCompressionEnabled)
                    .toggleStyle(.checkbox)
                    .font(.caption)
                    .disabled(batchManager.jobState.isRunning)
                Spacer()
            }
        }
        .padding(.horizontal, DS.Space.m)
        .padding(.vertical, DS.Space.s)
        .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: DS.Radius.medium, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: DS.Radius.medium, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        }
    }

    private var outputLocationSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(t("输出位置", "Output Folder"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                OptionButtons(
                    t("输出位置", "Output Folder"),
                    options: [.init(false, t("原文件所在目录 (默认)", "Same as Source (Default)")), .init(true, t("自定义输出目录", "Custom Folder"))],
                    selection: $settings.batchUseCustomOutputDir
                )
                .fixedSize(horizontal: true, vertical: false)
                .disabled(batchManager.jobState.isRunning)
            }

            if settings.batchUseCustomOutputDir {
                HStack(spacing: 8) {
                    Text(settings.batchCustomOutputDir)
                        .font(.caption.monospaced())
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(.secondary)
                    Spacer()
                    HoverGlassPillButton(
                        id: "batch-choose-outdir",
                        title: t("更改…", "Change…"),
                        copiedTitle: nil,
                        uiState: uiState,
                        compact: true
                    ) {
                        chooseCustomOutputDir()
                    }
                    .disabled(batchManager.jobState.isRunning)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                }
            }
        }
    }

    private var fileQueueSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(t("待识别队列 (\(batchManager.items.count))", "Queue (\(batchManager.items.count))"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if !batchManager.items.isEmpty && !batchManager.jobState.isRunning {
                    HoverGlassPillButton(
                        id: "batch-clear-queue",
                        title: t("清空队列", "Clear Queue"),
                        copiedTitle: nil,
                        uiState: uiState,
                        compact: true
                    ) {
                        batchManager.clearQueue()
                    }
                }
            }

            if batchManager.items.isEmpty {
                Text(t("队列为空，请点击上方拖拽区或右上角“添加文件/文件夹”", "Queue empty — click drop zone above or Add Files/Folders"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 110)
                    .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            } else {
                LazyVStack(spacing: 8) {
                    ForEach(batchManager.items) { item in
                        queueRow(item)
                    }
                }
            }
        }
    }

    private func queueRow(_ item: BatchQueueItem) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            HStack(spacing: 12) {
                Text(item.isCBZ ? "CBZ" : (item.isPDF ? "PDF" : "IMG"))
                    .font(.caption2.monospaced().weight(.bold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(.tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 6))

                VStack(alignment: .leading, spacing: 4) {
                    Text(item.fileName)
                        .font(.callout)
                        .lineLimit(1)
                    if case .done = item.status, let stats = item.pdfStats {
                        Text(stats.localizedSummary(lang))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.green)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    } else {
                        Text(item.sourceURL.deletingLastPathComponent().path)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.head)
                    }
                }

                Spacer()

                statusView(for: item)
            }

            if !isComicMode,
               item.isPDF,
               case .queued = item.status,
               let report = item.pdfInspection,
               report.needsUserAttention {
                batchPDFInspectionStrip(report)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        }
        .contentShape(Rectangle())
        .fileItemActions(
            source: item.sourceURL,
            outputs: { if case .done(_, let outs) = item.status { return outs.map { URL(fileURLWithPath: $0.path) } } else { return [] } }(),
            lang: lang,
            onRemove: batchManager.jobState.isRunning ? nil : { batchManager.removeItem(id: item.id) }
        )
    }

    private func batchPDFInspectionStrip(_ report: PDFInspectionReport) -> some View {
        let tint: Color = report.verdict == .scannedUnOCRd ? .red : .orange
        return HStack(spacing: DS.Space.s) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.caption2)
                .foregroundStyle(tint)
            Text(report.verdict.localizedTitle(lang))
                .font(.caption2.weight(.semibold))
                .foregroundStyle(tint)
            TagLabel(t("健康度 \(report.healthScore)/100", "Health \(report.healthScore)/100"), color: tint)
            let metrics = report.localizedMetricsSummary(lang)
            if !metrics.isEmpty {
                Text(metrics)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if report.verdict == .dirtyOCR && settings.batchPDFOCRPolicy != .replaceAllOCR {
                Button(t("改用全本替换", "Replace All")) {
                    settings.batchPDFOCRPolicy = .replaceAllOCR
                }
                .controlSize(.mini)
                .buttonStyle(.bordered)
                .disabled(batchManager.jobState.isRunning)
            }
        }
        .padding(.horizontal, DS.Space.s)
        .padding(.vertical, DS.Space.xs)
        .background(tint.opacity(0.08), in: RoundedRectangle(cornerRadius: DS.Radius.small, style: .continuous))
    }

    @ViewBuilder
    private func statusView(for item: BatchQueueItem) -> some View {
        switch item.status {
        case .queued:
            HStack(spacing: 8) {
                Text(t("等待中", "Queued"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                if !batchManager.jobState.isRunning {
                    Button {
                        batchManager.removeItem(id: item.id)
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
        case .running(let currentPage, let totalPages):
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text(totalPages > 1 ? t("第 \(currentPage)/\(totalPages) 页", "Page \(currentPage)/\(totalPages)") : t("识别中", "Running"))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.tint)
            }
        case .done(let sec, let outputs):
            HStack(spacing: 8) {
                Text(String(format: "%.1fs", sec))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.green)
                if let first = outputs.first {
                    HoverGlassPillButton(
                        id: "reveal-\(item.id)",
                        title: t("打开所在目录", "Reveal"),
                        copiedTitle: nil,
                        uiState: uiState,
                        compact: true
                    ) {
                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: first.path)])
                    }
                }
            }
        case .error(let msg):
            Text(msg)
                .font(.caption2)
                .foregroundStyle(.red)
                .lineLimit(2)
                .multilineTextAlignment(.trailing)
                .help(msg)
        }
    }

    private var actionFooter: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch batchManager.jobState {
            case .starting:
                ProgressView()
                    .progressViewStyle(.linear)
                Text(t("正在启动本地引擎…", "Starting local engine…"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            case .running(let p):
                VStack(alignment: .leading, spacing: 4) {
                    ProgressView(value: Double(p.overallPercent), total: 100.0)
                    HStack {
                        Text("\(p.stage) · \(p.currentFile) (\(p.currentPage)/\(p.totalPages)) · \(p.currentEngine.uppercased())")
                            .font(.caption)
                            .lineLimit(1)
                        Spacer()
                        Text(progressMetricsText(p))
                            .font(.caption)
                            .numericMetricText()
                            .foregroundStyle(.secondary)
                    }
                }
            case .completed(let completed, let total, let elapsed, let vPages, let mPages, let summary):
                if completed == 0 && total > 0 {
                    Text(L10n.isEnglish(lang)
                        ? String(format: "✕ Batch OCR failed (0/%d) · Elapsed %.1fs", total, elapsed)
                        : String(format: "✕ 批量识别失败 (0/%d) · 耗时 %.1fs", total, elapsed))
                        .font(.caption)
                        .foregroundStyle(.red)
                } else if completed < total {
                    Text(L10n.isEnglish(lang)
                        ? String(format: "⚠ Partially completed (%d/%d) in %.1fs (Vision %d pg / MLX %d pg) · Saved to: %@", completed, total, elapsed, vPages, mPages, summary)
                        : String(format: "⚠ 部分完成 (%d/%d) · 耗时 %.1fs（Vision %d 页 / MLX %d 页）· 保存至: %@", completed, total, elapsed, vPages, mPages, summary))
                        .font(.caption)
                        .foregroundStyle(.orange)
                } else {
                    Text(L10n.isEnglish(lang)
                        ? String(format: "✓ Completed (%d/%d) in %.1fs (Vision %d pg / MLX %d pg) · Saved to: %@", completed, total, elapsed, vPages, mPages, summary)
                        : String(format: "✓ 完成 (%d/%d) · 耗时 %.1fs（Vision %d 页 / MLX %d 页）· 保存至: %@", completed, total, elapsed, vPages, mPages, summary))
                        .font(.caption)
                        .foregroundStyle(.green)
                }
            case .failed(let msg):
                Text("\(t("失败", "Failed")): \(msg)")
                    .font(.caption)
                    .foregroundStyle(.red)
            case .cancelled:
                Text(t("已停止批量任务", "Batch task cancelled"))
                    .font(.caption)
                    .foregroundStyle(.orange)
            default:
                EmptyView()
            }

            HStack {
                Spacer()
                if batchManager.jobState.isRunning {
                    Button(t("停止识别", "Stop")) {
                        batchManager.cancelBatch()
                    }
                    .buttonStyle(.glass)
                } else {
                    Button {
                        batchManager.startBatch()
                    } label: {
                        Label(
                            isComicMode ? t("开始漫画原位翻译", "Start Manga Translation") : t("开始批量 OCR", "Start Batch OCR"),
                            systemImage: "play.fill"
                        )
                            .padding(.horizontal, 12)
                            .padding(.vertical, 4)
                    }
                    .buttonStyle(.glassProminent)
                    .disabled(batchManager.items.isEmpty)
                }
            }
        }
    }

    private func progressMetricsText(_ p: BatchRunningProgress) -> String {
        var parts = ["\(p.overallPercent)%"]
        if p.elapsedSec >= 1 {
            parts.append(String(format: t("已用 %.0fs", "Elapsed %.0fs"), p.elapsedSec))
        }
        if let eta = p.etaSec, eta >= 1 {
            parts.append(String(format: t("剩余 ~%.0fs", "ETA ~%.0fs"), eta))
        }
        return parts.joined(separator: " · ")
    }

    private var batchPipelineStrip: some View {
        let lexCount = lexiconStore?.selectedCount(scope: .ocr) ?? 0
        let mode = settings.batchWorkbenchMode
        let bp = PipelineBlueprintFactory.batchOCR(
            settings: settings,
            mode: mode,
            mlxReady: uiState.envStatusPythonOK,
            lexiconCount: lexCount
        )
        let snap = uiState.pipelineTelemetry.snapshot(for: .batchOCR)
        return InteractivePipelineView(
            blueprint: bp,
            snapshot: snap,
            uiState: uiState.batchPipelineUI,
            lang: lang,
            hoverStyle: settings.buttonHoverStyle,
            onToggleNode: { stage, enabled in
                switch stage {
                case .batchLayout:
                    if mode == .comicTranslate {
                        settings.selectedTextRegionsModel = enabled ? ModelCatalog.defaultModelID(for: .textRegions) : ""
                    } else {
                        settings.selectedLayoutModel = enabled ? AppSettings.defaultLayoutModel : ""
                    }
                    return .applied()
                case .batchCropText:
                    settings.selectedCropTextModel = enabled ? ModelCatalog.defaultModelID(for: .cropText) : ""
                    return .applied()
                case .batchLexiconTM:
                    settings.translationMemoryEnabled = enabled
                    if !enabled && lexCount > 0 {
                        return .blocked(
                            reason: t("翻译记忆已关闭，但当前仍有 \(lexCount) 个领域词条生效", "Memory turned off, but \(lexCount) lexicon terms are still active"),
                            actionLabel: t("打开领域词库", "Open Lexicon"),
                            actionID: "openLexicon"
                        )
                    }
                    return .applied()
                case .batchInpaint:
                    settings.selectedInpaintModel = enabled ? ModelCatalog.defaultModelID(for: .inpaint) : ""
                    return .applied()
                case .batchTranslate:
                    if mode == .comicTranslate {
                        return .blocked(reason: t("漫画原位翻译模式必须保留翻译步骤", "Manga translation mode requires translation"))
                    }
                    settings.batchTranslateEnabled = enabled
                    return .applied()
                default:
                    return .blocked(reason: t("核心步骤不可跳过，点击可跳转到对应设置", "Core step cannot be skipped; click to jump to settings"))
                }
            },
            onSelectNode: { node in
                switch node.id {
                case .batchIngest, .batchRecognize:
                    uiState.focusBatchSection("batchEngine")
                case .batchLayout:
                    openModelsForRole?(mode == .comicTranslate ? .textRegions : .layout)
                case .batchCropText:
                    openModelsForRole?(.cropText)
                case .batchLexiconTM:
                    openLexicon?()
                case .batchInpaint:
                    openModelsForRole?(.inpaint)
                case .batchTranslate:
                    uiState.focusBatchSection(mode == .comicTranslate ? "batchComicSettings" : "batchTranslate")
                case .batchExport:
                    uiState.focusBatchSection("batchExport")
                default:
                    break
                }
            },
            onNoticeAction: { actionID in
                if actionID == "openLexicon" {
                    openLexicon?()
                } else if actionID == "focusBatchExport" {
                    uiState.focusBatchSection("batchExport")
                }
            },
            onDropInputURLs: { urls in batchManager.addInputsAsync(urls) },
            onPickInput: { pickFilesAndFolders() },
            onRun: {
                if batchManager.items.isEmpty { pickFilesAndFolders() }
                else { batchManager.startBatch() }
            },
            onStop: { batchManager.cancelBatch() }
        )
    }

    private func pickFilesAndFolders() {
        let panel = NSOpenPanel()
        panel.title = L10n.now("添加要批量 OCR 的文件或文件夹", "Add files or folders for batch OCR")
        panel.prompt = L10n.now("添加到队列", "Add to Queue")
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        var types: [UTType] = [.pdf, .image, .zip]
        if let cbzType = UTType(filenameExtension: "cbz") {
            types.append(cbzType)
        }
        panel.allowedContentTypes = types
        if panel.runModal() == .OK {
            batchManager.addInputsAsync(panel.urls)
        }
    }

    private func chooseCustomOutputDir() {
        let panel = NSOpenPanel()
        panel.title = L10n.now("选择批量 OCR 输出文件夹", "Choose the output folder for batch OCR")
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url {
            settings.batchCustomOutputDir = url.path
        }
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        let matching = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !matching.isEmpty else { return false }
        for provider in matching {
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                guard let data = item as? Data,
                      let url = URL(dataRepresentation: data, relativeTo: nil) else { return }
                Task { @MainActor in
                    batchManager.addInputsAsync([url])
                }
            }
        }
        return true
    }
}
