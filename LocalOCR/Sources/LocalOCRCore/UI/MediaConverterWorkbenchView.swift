import AppKit
import Foundation
import Observation
import SwiftUI
import UniformTypeIdentifiers

@MainActor
@Observable
public final class MediaConverterUIState {
    public var options = MediaConversionOptions()
    public var selectedPresetID: String? = "mp4-hw"
    public var showTranscodeSection = false
    public var showVideoAdvanced = false
    public var showAudioAdvanced = false
    public var showTrimSection = false
    public var newPresetName = ""
    public var trimStartText = ""
    public var trimEndText = ""
    public var isDropTargeted = false
    public var statusNote: String? = nil
    public var highlightedSectionID: String? = nil
    public var scrollTargetID: String? = nil
    @ObservationIgnored private var highlightTask: Task<Void, Never>?

    public init() {}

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

    public func resetToDefaults() -> (options: MediaConversionOptions, presetID: String?, trimStart: String, trimEnd: String) {
        let snap = (options, selectedPresetID, trimStartText, trimEndText)
        options = MediaConversionOptions()
        selectedPresetID = "mp4-hw"
        trimStartText = ""
        trimEndText = ""
        return snap
    }

    public func restoreSnapshot(_ snap: (options: MediaConversionOptions, presetID: String?, trimStart: String, trimEnd: String)) {
        options = snap.options
        selectedPresetID = snap.presetID
        trimStartText = snap.trimStart
        trimEndText = snap.trimEnd
    }

    public func applyPreset(_ preset: MediaConversionPreset) {
        let keepDir = options.outputDirectory
        let keepSub = options.sendToSubtitlesAfterConvert
        options = preset.options
        options.outputDirectory = keepDir
        options.sendToSubtitlesAfterConvert = keepSub
        selectedPresetID = preset.id
        trimStartText = options.trimStartSeconds.map { MediaProbeInfo.formatDuration($0) } ?? ""
        trimEndText = options.trimEndSeconds.map { MediaProbeInfo.formatDuration($0) } ?? ""
    }

    public func syncTrimFromText() {
        options.trimStartSeconds = Self.parseTimeInput(trimStartText)
        options.trimEndSeconds = Self.parseTimeInput(trimEndText)
    }

    public static func parseTimeInput(_ raw: String) -> Double? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.contains(":") {
            let parts = trimmed.split(separator: ":").compactMap { Double($0) }
            guard !parts.isEmpty else { return nil }
            if parts.count == 2 { return max(0, parts[0] * 60 + parts[1]) }
            if parts.count == 3 { return max(0, parts[0] * 3600 + parts[1] * 60 + parts[2]) }
            return nil
        }
        guard let v = Double(trimmed), v >= 0 else { return nil }
        return v
    }
}

public struct MediaConverterWorkbenchView: View {
    @Bindable public var service: MediaConverterService
    @Bindable public var uiState: MediaConverterUIState
    public let settings: AppSettings
    public let showHeader: Bool
    public let undoCenter: DestructiveActionCenter?
    public let onSendToSubtitles: ((URL) -> Void)?
    public let onRoutedDocumentURLs: (([URL]) -> Void)?
    public let pipelineTelemetry: PipelineTelemetryStore?
    public let pipelineUI: PipelineStripUIState?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let toolInstaller = ToolBinaryInstaller.shared

    public init(
        service: MediaConverterService,
        uiState: MediaConverterUIState,
        settings: AppSettings,
        showHeader: Bool = true,
        undoCenter: DestructiveActionCenter? = nil,
        pipelineTelemetry: PipelineTelemetryStore? = nil,
        pipelineUI: PipelineStripUIState? = nil,
        onSendToSubtitles: ((URL) -> Void)? = nil,
        onRoutedDocumentURLs: (([URL]) -> Void)? = nil
    ) {
        self.service = service
        self.uiState = uiState
        self.settings = settings
        self.showHeader = showHeader
        self.undoCenter = undoCenter
        self.pipelineTelemetry = pipelineTelemetry
        self.pipelineUI = pipelineUI
        self.onSendToSubtitles = onSendToSubtitles
        self.onRoutedDocumentURLs = onRoutedDocumentURLs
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
                        if !service.isFFmpegAvailable {
                            missingFFmpegBanner
                                .id("missingFFmpeg")
                                .searchHighlight(uiState.highlightedSectionID == "missingFFmpeg")
                        }
                        if let pipelineUI {
                            mediaPipelineStrip(ui: pipelineUI)
                        }
                        presetStrip
                        dropZoneCard
                        if !service.items.isEmpty {
                            queueCard
                                .id("mediaProbe")
                                .searchHighlight(uiState.highlightedSectionID == "mediaProbe")
                        }
                        trimSectionCard
                            .id("mediaTrim")
                            .searchHighlight(uiState.highlightedSectionID == "mediaTrim")
                        transcodeSectionCard
                            .id("mediaTranscode")
                            .searchHighlight(uiState.highlightedSectionID == "mediaTranscode")
                        outputFormatCard
                            .id("mediaMux")
                            .searchHighlight(uiState.highlightedSectionID == "mediaMux")
                        let warnings = MediaConverterService.preflightWarnings(items: service.items, options: uiState.options, lang: lang, availableEncoders: service.availableEncoders)
                        if !warnings.isEmpty {
                            VStack(alignment: .leading, spacing: DS.Space.xs) {
                                ForEach(warnings, id: \.self) { msg in
                                    StatusLine(msg, kind: .warning)
                                }
                            }
                            .padding(.horizontal, DS.Space.xs)
                        }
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
            service.refreshToolAvailability()
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(alignment: .center, spacing: DS.Space.m) {
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                Text(t("格式转换", "Convert Media"))
                    .font(.title3.weight(.bold))
                Text(t("音视频批量转码、无损换壳与响度归一化", "Batch FFmpeg video/audio transcode, remux & loudness normalize"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: DS.Space.s)
            if service.isFFmpegAvailable {
                let hwReady = service.availableEncoders.contains("h264_videotoolbox")
                TagLabel(
                    hwReady ? t("FFmpeg · 硬件加速就绪", "FFmpeg · HW Ready") : t("FFmpeg · 已就绪", "FFmpeg · Ready"),
                    color: .green
                )
            } else {
                TagLabel(t("未检测到 FFmpeg", "FFmpeg Missing"), color: .orange)
            }
        }
    }

    private var missingFFmpegBanner: some View {
        let installState = toolInstaller.state(for: .ffmpeg)
        return SettingsCard(
            t("需要安装 FFmpeg", "FFmpeg is required"),
            subtitle: t("免 Homebrew 下载官方静态版（含 ffprobe），双架构可用", "Downloads official static FFmpeg + ffprobe — no Homebrew needed"),
            accessory: {
                HStack(spacing: DS.Space.xs) {
                    if installState.isBusy {
                        Button(t("取消", "Cancel")) {
                            toolInstaller.cancel(tool: .ffmpeg)
                        }
                        .controlSize(.small)
                    } else {
                        Button(t("下载安装 FFmpeg", "Install FFmpeg")) {
                            toolInstaller.install(.ffmpeg, lang: lang) {
                                service.refreshToolAvailability()
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        Button(t("手动指定…", "Locate…")) {
                            toolInstaller.locateExistingBinary(for: .ffmpeg, lang: lang) {
                                service.refreshToolAvailability()
                            }
                        }
                        .controlSize(.small)
                        Button(t("重新检测", "Refresh")) {
                            service.refreshToolAvailability()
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
                Text(t("安装到 Picktype 托管目录，不修改系统文件、免密码", "Installs into Picktype's managed bin folder (no sudo)"))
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
                        uiState.syncTrimFromText()
                        service.saveCustomPreset(name: uiState.newPresetName, options: uiState.options)
                        uiState.newPresetName = ""
                    }
                    .controlSize(.small)
                    .disabled(uiState.newPresetName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    Button(t("恢复默认", "Reset")) {
                        let snap = uiState.resetToDefaults()
                        let targetUI = uiState
                        undoCenter?.offerActionUndo(message: t("已恢复音视频转换默认设置", "Reset media converter defaults")) {
                            targetUI.restoreSnapshot(snap)
                            return true
                        }
                    }
                    .controlSize(.small)
                }
            }

            ScrollView(.horizontal, showsIndicators: false) { // ui-lint: allow horizontal pill strip hides scrollbar
                HStack(spacing: DS.Space.s) {
                    ForEach(MediaConversionPreset.builtIn + service.customPresets) { preset in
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
            Image(systemName: "arrow.down.doc.fill")
                .font(.title2)
                .foregroundStyle(uiState.isDropTargeted ? Color.accentColor : .secondary)
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                Text(t("拖入单个或多个音视频文件、或整个文件夹", "Drop audio/video files or a folder here"))
                    .font(.callout.weight(.semibold))
                Text(t("MP4、MOV、MKV、M4A、MP3、FLAC、WAV 等", "MP4, MOV, MKV, M4A, MP3, FLAC, WAV & more"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: DS.Space.s)
            Button {
                chooseFiles()
            } label: {
                Label(t("添加文件…", "Add Files…"), systemImage: "plus")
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

    // MARK: - ② Trim Card (Collapsible, collapsed by default)

    private var trimSummaryBadges: [String] {
        if let start = uiState.options.trimStartSeconds {
            let endLabel = uiState.options.trimEndSeconds.map { MediaProbeInfo.formatDuration($0) } ?? t("末尾", "End")
            return ["\(MediaProbeInfo.formatDuration(start)) → \(endLabel)"]
        }
        if let end = uiState.options.trimEndSeconds {
            return ["00:00 → \(MediaProbeInfo.formatDuration(end))"]
        }
        return [t("完整时长", "Full length")]
    }

    private var trimSectionCard: some View {
        CollapsibleSettingsCard(
            t("2. 区间裁切", "2. Trim Range"),
            subtitle: t("留空则转换完整时长，支持 01:30 或秒数", "Leave blank for full length; e.g. 01:30 or 90"),
            summaryBadges: trimSummaryBadges,
            isExpanded: $uiState.showTrimSection,
            accessory: {
                if uiState.options.trimStartSeconds != nil || uiState.options.trimEndSeconds != nil {
                    Button(t("清除", "Clear")) {
                        uiState.options.trimStartSeconds = nil
                        uiState.options.trimEndSeconds = nil
                        uiState.trimStartText = ""
                        uiState.trimEndText = ""
                    }
                    .controlSize(.small)
                }
            }
        ) {
            VStack(alignment: .leading, spacing: DS.Space.m) {
                let firstDur = service.items.compactMap { $0.probe?.durationSeconds }.first(where: { $0 > 0 }) ?? 0
                SettingsRow(
                    t("时间段裁切", "Trim range"),
                    help: firstDur > 0
                        ? t("参考总时长 \(MediaProbeInfo.formatDuration(firstDur))，支持 01:30 或秒数", "Source duration \(MediaProbeInfo.formatDuration(firstDur)); e.g. 01:30 or 90")
                        : t("留空则转换完整时长，支持 01:30 或秒数", "Leave blank for full length; e.g. 01:30 or 90")
                ) {
                    HStack(spacing: DS.Space.xs) {
                        TextField(t("开始", "Start"), text: $uiState.trimStartText)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 84)
                            .onChange(of: uiState.trimStartText) { _, _ in uiState.syncTrimFromText() }
                        Text("→").foregroundStyle(.secondary)
                        TextField(t("结束", "End"), text: $uiState.trimEndText)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 84)
                            .onChange(of: uiState.trimEndText) { _, _ in uiState.syncTrimFromText() }
                    }
                }
                if firstDur > 1 {
                    HStack(spacing: DS.Space.s) {
                        Text(t("起点", "In"))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .frame(width: 32, alignment: .leading)
                        Slider(value: Binding(
                            get: { min(firstDur, max(0, uiState.options.trimStartSeconds ?? 0)) },
                            set: { next in
                                let clamped = min(next, (uiState.options.trimEndSeconds ?? firstDur) - 0.5)
                                uiState.options.trimStartSeconds = clamped > 0.1 ? clamped : nil
                                uiState.trimStartText = clamped > 0.1 ? MediaProbeInfo.formatDuration(clamped) : ""
                            }
                        ), in: 0...firstDur)
                        Text(t("终点", "Out"))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .frame(width: 32, alignment: .trailing)
                        Slider(value: Binding(
                            get: { min(firstDur, max(0, uiState.options.trimEndSeconds ?? firstDur)) },
                            set: { next in
                                let clamped = max(next, (uiState.options.trimStartSeconds ?? 0) + 0.5)
                                uiState.options.trimEndSeconds = clamped < firstDur - 0.1 ? clamped : nil
                                uiState.trimEndText = clamped < firstDur - 0.1 ? MediaProbeInfo.formatDuration(clamped) : ""
                            }
                        ), in: 0...firstDur)
                    }
                }
            }
        }
    }

    // MARK: - ③ Transcode Card (Collapsible, collapsed by default)

    private var transcodeSummaryBadges: [String] {
        var badges: [String] = []
        if uiState.options.container.isAnimatedImage {
            badges.append(uiState.options.container == .gif ? t("\(uiState.options.gifColors) 色", "\(uiState.options.gifColors) colors") : "WebP \(uiState.options.webpQuality)")
            badges.append(uiState.options.frameRate.localizedLabel(lang))
            return badges
        }
        if !uiState.options.container.isAudioOnly {
            badges.append(uiState.options.videoEncoder.localizedLabel(lang))
            if uiState.options.videoEncoder != .streamCopy && uiState.options.videoEncoder != .none {
                switch uiState.options.qualityMode {
                case .crf: badges.append("CRF \(uiState.options.crfValue)")
                case .targetSize: badges.append("≤\(Int(uiState.options.targetSizeMB)) MB")
                case .vbr, .cbr: badges.append(String(format: "%.1f Mbps", uiState.options.videoBitrateMbps))
                }
            }
        }
        if !uiState.options.stripAudio && uiState.options.audioCodec != .none {
            badges.append(uiState.options.audioCodec.localizedLabel(lang))
        }
        if uiState.options.voiceDenoise { badges.append(t("降噪", "Denoise")) }
        if uiState.options.loudnessNormalize { badges.append(t("响度", "Loudnorm")) }
        return badges
    }

    private var transcodeSectionCard: some View {
        CollapsibleSettingsCard(
            t("3. 编码转码参数", "3. Encoding & Filters"),
            subtitle: t("选择视频/音频编码、画质模式、分辨率与声音处理", "Video/audio codecs, quality mode, scaling & audio filters"),
            summaryBadges: transcodeSummaryBadges,
            isExpanded: $uiState.showTranscodeSection
        ) {
            VStack(alignment: .leading, spacing: DS.Space.m) {
                if !uiState.options.container.isAudioOnly && !uiState.options.container.isAnimatedImage {
                    SettingsRow(t("视频编码", "Video encoder")) {
                        Picker("", selection: Binding(
                            get: { uiState.options.videoEncoder },
                            set: { next in
                                uiState.options.videoEncoder = next
                                uiState.selectedPresetID = nil
                                if next == .streamCopy {
                                    uiState.options.audioCodec = .copy
                                } else if uiState.options.audioCodec == .copy {
                                    uiState.options.audioCodec = uiState.options.container.supportedAudioCodecs.first ?? .aac
                                }
                                uiState.options = MediaConverterService.sanitizeOptions(uiState.options)
                            }
                        )) {
                            ForEach(uiState.options.container.supportedVideoEncoders) { enc in
                                Text(enc.localizedLabel(lang)).tag(enc)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 220)
                    }
                }

                if !uiState.options.container.isAnimatedImage && uiState.options.container.supportedAudioCodecs.count > 1 {
                    SettingsRow(t("音频编码", "Audio codec")) {
                        Picker("", selection: Binding(
                            get: { uiState.options.audioCodec },
                            set: { next in
                                uiState.options.audioCodec = next
                                uiState.options.stripAudio = (next == .none)
                                uiState.selectedPresetID = nil
                            }
                        )) {
                            ForEach(uiState.options.container.supportedAudioCodecs) { codec in
                                Text(codec.localizedLabel(lang)).tag(codec)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 180)
                    }
                }

                if uiState.options.container.isAnimatedImage {
                    GroupDivider()
                    animatedImageControls
                } else {
                    if !uiState.options.container.isAudioOnly && uiState.options.videoEncoder != .none && uiState.options.videoEncoder != .streamCopy {
                        GroupDivider()
                        videoParametersControls
                    }
                    if !uiState.options.stripAudio && uiState.options.audioCodec != .none && uiState.options.audioCodec != .copy {
                        GroupDivider()
                        audioParametersControls
                    }
                }
            }
        }
    }

    // MARK: - ④ Output Format, Muxing & Save Location

    private var outputFormatCard: some View {
        SettingsCard(t("4. 封装输出与保存位置", "4. Package & Output Folder")) {
            VStack(alignment: .leading, spacing: DS.Space.m) {
                SettingsRow(t("目标格式", "Container")) {
                    Picker("", selection: Binding(
                        get: { uiState.options.container },
                        set: { next in
                            uiState.options.container = next
                            uiState.selectedPresetID = nil
                            uiState.options = MediaConverterService.sanitizeOptions(uiState.options)
                        }
                    )) {
                        ForEach(MediaOutputContainer.allCases) { container in
                            Text(container.localizedLabel(lang)).tag(container)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 180)
                }

                if !uiState.options.container.isAudioOnly && !uiState.options.container.isAnimatedImage {
                    SettingsRow(t("字幕处理", "Subtitles")) {
                        Picker("", selection: $uiState.options.subtitleStrategy) {
                            ForEach(MediaSubtitleStrategy.allCases) { st in
                                Text(st.localizedLabel(lang)).tag(st)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 210)
                    }
                    Toggle(
                        t("保留全部音轨与章节", "Preserve all audio tracks & chapters"),
                        isOn: Binding(
                            get: { uiState.options.preserveAllAudioTracks },
                            set: { on in
                                uiState.options.preserveAllAudioTracks = on
                                uiState.options.preserveChapters = on
                            }
                        )
                    )
                    .toggleStyle(.checkbox)
                } else if uiState.options.container.supportsCoverArt {
                    Toggle(
                        t("保留专辑封面与标签", "Preserve album art & metadata"),
                        isOn: $uiState.options.preserveCoverArt
                    )
                    .toggleStyle(.checkbox)
                }

                SettingsRow(t("批量并发数", "Concurrency")) {
                    Picker("", selection: $uiState.options.maxConcurrency) {
                        Text(t("1 个（省资源）", "1 (Steady)")).tag(1)
                        Text(t("2 个（更快）", "2 (Parallel)")).tag(2)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 210)
                }

                if onSendToSubtitles != nil {
                    Toggle(
                        t("转换完成后自动送入「视频生成字幕」", "Send converted files straight to Subtitles"),
                        isOn: $uiState.options.sendToSubtitlesAfterConvert
                    )
                }

                Divider()
                HStack(spacing: DS.Space.s) {
                    Text(t("保存到", "Save to"))
                        .font(.callout)
                        .frame(width: 68, alignment: .leading)
                    Text(uiState.options.outputDirectory.isEmpty ? t("与源文件同一文件夹", "Same folder as source") : uiState.options.outputDirectory)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    if !uiState.options.outputDirectory.isEmpty {
                        Button(t("重置", "Reset")) {
                            uiState.options.outputDirectory = ""
                        }
                        .controlSize(.small)
                    }
                    Button(t("选择…", "Browse…")) {
                        chooseOutputDirectory()
                    }
                    .controlSize(.small)
                }
            }
        }
    }

    // MARK: - Animated GIF / WebP Controls

    private var animatedImageControls: some View {
            VStack(alignment: .leading, spacing: DS.Space.m) {
                SettingsRow(t("分辨率", "Resolution")) {
                    Picker("", selection: $uiState.options.resolution) {
                        ForEach([MediaResolutionPreset.p480, .p720, .p1080, .original, .custom]) { res in
                            Text(res.localizedLabel(lang)).tag(res)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 170)
                }

                SettingsRow(t("帧率", "Frame rate")) {
                    Picker("", selection: $uiState.options.frameRate) {
                        ForEach([MediaFrameRatePreset.fps15, .fps24, .fps30, .original]) { fps in
                            Text(fps.localizedLabel(lang)).tag(fps)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 170)
                }

                if uiState.options.container == .gif {
                    SettingsRow(t("调色板色数", "Palette colors")) {
                        Picker("", selection: $uiState.options.gifColors) {
                            Text("64").tag(64)
                            Text("128").tag(128)
                            Text("256").tag(256)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 170)
                    }
                } else {
                    SettingsRow(t("WebP 画质", "WebP quality")) {
                        HStack(spacing: DS.Space.s) {
                            Slider(value: Binding(
                                get: { Double(uiState.options.webpQuality) },
                                set: { uiState.options.webpQuality = Int($0.rounded()) }
                            ), in: 50...95, step: 5)
                            .frame(width: 140)
                            Text("\(uiState.options.webpQuality)")
                                .font(.caption.monospacedDigit().weight(.semibold))
                                .frame(width: 28, alignment: .trailing)
                        }
                    }
                }

                SettingsRow(t("循环次数", "Loop count")) {
                    Picker("", selection: $uiState.options.gifLoopCount) {
                        Text(t("无限循环", "Forever")).tag(0)
                        Text(t("播放 1 次", "Once")).tag(1)
                        Text(t("播放 3 次", "3 times")).tag(3)
                    }
                    .labelsHidden()
                    .frame(width: 140)
                }
            }
    }

    // MARK: - Video Fine-Tuning Controls

    private var videoParametersControls: some View {
            VStack(alignment: .leading, spacing: DS.Space.m) {
                SettingsRow(t("画质控制", "Quality mode")) {
                    OptionButtons(
                        t("画质控制", "Quality mode"),
                        options: MediaQualityMode.allCases.map { .init($0, $0.localizedLabel(lang)) },
                        selection: $uiState.options.qualityMode
                    )
                }

                if uiState.options.qualityMode == .crf {
                    SettingsRow(t("画质系数（越小越清晰）", "Quality (lower = sharper)")) {
                        HStack(spacing: DS.Space.s) {
                            Slider(value: Binding(
                                get: { Double(uiState.options.crfValue) },
                                set: { uiState.options.crfValue = Int($0.rounded()) }
                            ), in: 16...32, step: 1)
                            .frame(width: 140)
                            Text("\(uiState.options.crfValue)")
                                .font(.caption.monospacedDigit().weight(.semibold))
                                .frame(width: 28, alignment: .trailing)
                        }
                    }
                } else if uiState.options.qualityMode == .targetSize {
                    SettingsRow(t("目标体积 (MB)", "Target size (MB)")) {
                        HStack(spacing: DS.Space.xs) {
                            ForEach([10.0, 25.0, 50.0, 100.0], id: \.self) { mb in
                                let active = abs(uiState.options.targetSizeMB - mb) < 0.1
                                Button("\(Int(mb))M") {
                                    uiState.options.targetSizeMB = mb
                                }
                                .buttonStyle(.bordered)
                                .tint(active ? .accentColor : .secondary)
                                .controlSize(.mini)
                            }
                            TextField("MB", value: $uiState.options.targetSizeMB, format: .number)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 60)
                        }
                    }
                } else {
                    SettingsRow(t("目标码率 (Mbps)", "Target bitrate (Mbps)")) {
                        HStack(spacing: DS.Space.s) {
                            Slider(value: $uiState.options.videoBitrateMbps, in: 1...40, step: 0.5)
                                .frame(width: 140)
                            Text(String(format: "%.1f", uiState.options.videoBitrateMbps))
                                .font(.caption.monospacedDigit().weight(.semibold))
                                .frame(width: 36, alignment: .trailing)
                        }
                    }
                }

                DisclosureGroup(
                    t("更多画面参数（分辨率、帧率、旋转、HDR）", "More video options (scale, fps, rotate, HDR)"),
                    isExpanded: $uiState.showVideoAdvanced
                ) {
                    VStack(alignment: .leading, spacing: DS.Space.m) {
                        SettingsRow(t("分辨率", "Resolution")) {
                            Picker("", selection: $uiState.options.resolution) {
                                ForEach(MediaResolutionPreset.allCases) { res in
                                    Text(res.localizedLabel(lang)).tag(res)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 170)
                        }

                        if uiState.options.resolution != .original && uiState.options.resolution != .custom {
                            Toggle(t("低于目标分辨率时不放大", "Do not upscale smaller videos"), isOn: $uiState.options.avoidUpscaling)
                                .toggleStyle(.checkbox)
                        }

                        if uiState.options.resolution == .custom {
                            SettingsRow(t("自定义宽高", "Custom W × H")) {
                                HStack(spacing: DS.Space.xs) {
                                    TextField("W", value: $uiState.options.customWidth, format: .number.grouping(.never))
                                        .textFieldStyle(.roundedBorder)
                                        .frame(width: 72)
                                    Text("×").foregroundStyle(.secondary)
                                    TextField("H", value: $uiState.options.customHeight, format: .number.grouping(.never))
                                        .textFieldStyle(.roundedBorder)
                                        .frame(width: 72)
                                }
                            }
                        }

                        SettingsRow(t("帧率", "Frame rate")) {
                            Picker("", selection: $uiState.options.frameRate) {
                                ForEach(MediaFrameRatePreset.allCases) { fps in
                                    Text(fps.localizedLabel(lang)).tag(fps)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 170)
                        }

                        SettingsRow(t("画面旋转", "Rotation")) {
                            Picker("", selection: $uiState.options.videoRotation) {
                                ForEach(MediaVideoRotation.allCases) { rot in
                                    Text(rot.localizedLabel(lang)).tag(rot)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 150)
                        }

                        Toggle(t("水平翻转镜像", "Flip horizontally"), isOn: $uiState.options.flipHorizontal)
                        Toggle(t("HDR 转标准动态范围（防止发灰）", "Tone-map HDR to SDR"), isOn: $uiState.options.hdrToSDR)
                        Toggle(t("移除音轨（导出静音视频）", "Strip audio track"), isOn: $uiState.options.stripAudio)
                    }
                    .padding(.top, DS.Space.s)
                }
                .font(.caption.weight(.medium))
            }
    }

    // MARK: - Audio Fine-Tuning Controls

    private var audioParametersControls: some View {
            VStack(alignment: .leading, spacing: DS.Space.m) {
                if uiState.options.audioCodec == .aac || uiState.options.audioCodec == .mp3 || uiState.options.audioCodec == .opus || uiState.options.audioCodec == .vorbis {
                    SettingsRow(t("音频码率", "Audio bitrate")) {
                        Picker("", selection: $uiState.options.audioBitrateKbps) {
                            ForEach([64, 96, 128, 160, 192, 256, 320], id: \.self) { kbps in
                                Text("\(kbps) kbps").tag(kbps)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 140)
                    }
                }

                Toggle(t("响度归一化（拉齐忽大忽小的声音）", "Normalize loudness (EBU R128)"), isOn: $uiState.options.loudnessNormalize)
                if uiState.options.loudnessNormalize {
                    Toggle(t("广播级双遍响度分析（更稳）", "Two-pass loudness analysis"), isOn: $uiState.options.loudnessTwoPass)
                        .toggleStyle(.checkbox)
                }
                Toggle(t("人声降噪（减弱会议与底噪）", "Voice denoise (reduce hiss & hum)"), isOn: $uiState.options.voiceDenoise)

                DisclosureGroup(
                    t("更多声音参数（采样率、声道）", "More audio options (sample rate, channels)"),
                    isExpanded: $uiState.showAudioAdvanced
                ) {
                    VStack(alignment: .leading, spacing: DS.Space.m) {
                        SettingsRow(t("采样率", "Sample rate")) {
                            Picker("", selection: $uiState.options.audioSampleRate) {
                                Text(t("保持原采样率", "Original")).tag(0)
                                Text("48 kHz").tag(48000)
                                if uiState.options.audioCodec != .opus {
                                    Text("44.1 kHz").tag(44100)
                                }
                                Text("16 kHz").tag(16000)
                            }
                            .labelsHidden()
                            .frame(width: 150)
                        }

                        SettingsRow(t("声道", "Channels")) {
                            Picker("", selection: $uiState.options.audioChannels) {
                                Text(t("保持原声道", "Original")).tag(0)
                                Text(t("立体声", "Stereo")).tag(2)
                                Text(t("单声道", "Mono")).tag(1)
                            }
                            .labelsHidden()
                            .frame(width: 150)
                        }
                    }
                    .padding(.top, DS.Space.s)
                }
                .font(.caption.weight(.medium))
            }
    }

    // MARK: - Queue List

    private var queueCard: some View {
        SettingsCard(
            t("转换队列（\(service.items.count)）", "Queue (\(service.items.count))"),
            accessory: {
                if !service.items.isEmpty {
                    Button(t("清空队列", "Clear")) {
                        service.clearAll()
                    }
                    .controlSize(.small)
                }
            }
        ) {
            if service.items.isEmpty {
                HelpText(t("还没有待转换文件，请从上方拖入或点击「添加文件…」。", "No files queued yet. Drop media above or click Add Files."))
                    .frame(maxWidth: .infinity, minHeight: 56, alignment: .center)
            } else {
                VStack(spacing: DS.Space.s) {
                    ForEach(service.items) { item in
                        queueRow(item)
                    }
                }
            }
        }
    }

    private func queueRow(_ item: MediaConversionItem) -> some View {
        let estBytes = MediaConverterService.estimateOutputBytes(probe: item.probe, options: uiState.options)
        return VStack(alignment: .leading, spacing: DS.Space.xs) {
            HStack(spacing: DS.Space.s) {
                if let thumbData = item.thumbnailImageData, let nsImg = NSImage(data: thumbData) {
                    Image(nsImage: nsImg)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: 44, height: 28)
                        .clipShape(RoundedRectangle(cornerRadius: DS.Radius.small, style: .continuous))
                } else {
                    Image(systemName: item.probe?.hasVideo == true ? "film" : "waveform")
                        .foregroundStyle(.secondary)
                        .frame(width: 24)
                }

                VStack(alignment: .leading, spacing: DS.Space.xs) {
                    Text(item.inputURL.lastPathComponent)
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let probe = item.probe {
                        let sizeLine: String = {
                            let src = MediaProbeInfo.formatBytes(probe.fileSizeBytes)
                            if let estBytes {
                                return "\(src) → ~\(MediaProbeInfo.formatBytes(estBytes))"
                            }
                            return src
                        }()
                        Text("\(probe.localizedSummary(lang)) · \(sizeLine)")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    } else if case .probing = item.status {
                        Text(t("正在读取媒体信息…", "Probing media info…"))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer(minLength: DS.Space.s)

                rowStatusActions(item)
            }

            if case .converting(let progress, let speed, let eta) = item.status {
                HStack(spacing: DS.Space.s) {
                    ProgressView(value: progress)
                        .progressViewStyle(.linear)
                    let pct = Int((progress * 100).rounded())
                    let etaText = eta.map { " · ETA \(MediaProbeInfo.formatDuration($0))" } ?? ""
                    Text("\(pct)% · \(speed)\(etaText)")
                        .font(.caption2)
                        .numericMetricText()
                        .foregroundStyle(.secondary)
                }
            } else if case .failed(let msg) = item.status {
                StatusLine(msg, kind: .warning)
            }
        }
        .padding(DS.Space.s)
        .background(Color.primary.opacity(DS.Surface.fill), in: RoundedRectangle(cornerRadius: DS.Radius.medium, style: .continuous))
    }

    @ViewBuilder
    private func rowStatusActions(_ item: MediaConversionItem) -> some View {
        switch item.status {
        case .queued, .probing:
            Button {
                service.removeItem(id: item.id)
            } label: {
                Image(systemName: "xmark")
                    .font(.caption)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
        case .converting:
            Button(t("取消", "Cancel")) {
                service.cancelItem(id: item.id)
            }
            .controlSize(.mini)
        case .completed(let outURL, let outBytes, _):
            HStack(spacing: DS.Space.xs) {
                Text(MediaProbeInfo.formatBytes(outBytes))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.green)
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([outURL])
                } label: {
                    Image(systemName: "folder")
                }
                .controlSize(.mini)
                .help(t("在 Finder 中显示", "Reveal in Finder"))
                if let onSendToSubtitles {
                    Button {
                        onSendToSubtitles(outURL)
                    } label: {
                        Image(systemName: "captions.bubble")
                    }
                    .controlSize(.mini)
                    .help(t("送入视频生成字幕", "Send to Subtitles"))
                }
            }
        case .failed, .cancelled:
            HStack(spacing: DS.Space.xs) {
                TagLabel(
                    item.status == .cancelled ? t("已取消", "Cancelled") : t("失败", "Failed"),
                    color: item.status == .cancelled ? .secondary : .orange
                )
                Button {
                    service.removeItem(id: item.id)
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }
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
                    uiState.syncTrimFromText()
                    service.startConversion(options: uiState.options, playSound: settings.playSound)
                } label: {
                    Label(t("开始转换", "Start Conversion"), systemImage: "play.fill")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)
                .disabled(!service.isFFmpegAvailable || pendingCount == 0)
            }
        }
        .padding(.horizontal, DS.Space.page)
        .padding(.vertical, DS.Space.m)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }

    // MARK: - File Helpers

    private func mediaPipelineStrip(ui: PipelineStripUIState) -> some View {
        let bp = PipelineBlueprintFactory.mediaConvert(
            options: uiState.options,
            ffmpegReady: service.isFFmpegAvailable,
            hwAccelReady: service.availableEncoders.contains("h264_videotoolbox"),
            lang: lang
        )
        let snap = pipelineTelemetry?.snapshot(for: .mediaConvert) ?? .idle
        return InteractivePipelineView(
            blueprint: bp,
            snapshot: snap,
            uiState: ui,
            lang: lang,
            hoverStyle: settings.buttonHoverStyle,
            onToggleNode: { stage, enabled in
                if stage == .mediaTrim {
                    if enabled && !service.isFFmpegAvailable {
                        return .blocked(
                            reason: t("请先安装 FFmpeg 后再设置区间裁切", "Install FFmpeg before trimming"),
                            actionLabel: t("下载安装 FFmpeg", "Install FFmpeg"),
                            actionID: "installFFmpeg"
                        )
                    }
                    if enabled {
                        uiState.showTrimSection = true
                        if uiState.options.trimStartSeconds == nil { uiState.options.trimStartSeconds = 0 }
                    } else {
                        uiState.options.trimStartSeconds = nil
                        uiState.options.trimEndSeconds = nil
                        uiState.trimStartText = ""
                        uiState.trimEndText = ""
                    }
                    return .applied()
                }
                return .blocked(reason: t("核心步骤不可跳过，点击可跳转到下方设置", "Core step cannot be skipped; click to jump to settings"))
            },
            onSelectNode: { node in
                switch node.id {
                case .mediaProbe:
                    if !service.isFFmpegAvailable {
                        uiState.focusSection("missingFFmpeg")
                    } else if !service.items.isEmpty {
                        uiState.focusSection("mediaProbe")
                    } else {
                        chooseFiles()
                    }
                case .mediaTrim:
                    uiState.showTrimSection = true
                    uiState.focusSection("mediaTrim")
                case .mediaTranscode:
                    uiState.showTranscodeSection = true
                    uiState.focusSection("mediaTranscode")
                case .mediaMux:
                    uiState.focusSection("mediaMux")
                default:
                    break
                }
            },
            onNoticeAction: { actionID in
                if actionID == "installFFmpeg" {
                    toolInstaller.install(.ffmpeg, lang: lang) {
                        service.refreshToolAvailability()
                    }
                }
            },
            onDropInputURLs: { urls in service.addInputsAsync(urls) },
            onPickInput: { chooseFiles() },
            onRun: {
                if service.items.isEmpty { chooseFiles() }
                else {
                    uiState.syncTrimFromText()
                    service.startConversion(options: uiState.options, playSound: settings.playSound)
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
        panel.allowedContentTypes = [.audiovisualContent, .audio, .movie, .mpeg4Movie, .quickTimeMovie, .mp3, .wav, .aiff]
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
                        let mediaURLs = MediaConverterService.collectSupportedInputs(from: [url])
                        let docURLs = mediaURLs.isEmpty ? DocumentConverterService.collectSupportedInputs(from: [url]) : []
                        await MainActor.run {
                            if !mediaURLs.isEmpty {
                                service.addInputsAsync(mediaURLs)
                            } else if !docURLs.isEmpty, let onRoutedDocumentURLs {
                                onRoutedDocumentURLs(docURLs)
                            }
                        }
                    }
                }
            }
        }
        return matched
    }
}
