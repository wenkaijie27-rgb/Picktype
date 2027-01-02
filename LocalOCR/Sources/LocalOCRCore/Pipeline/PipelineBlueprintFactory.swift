import Foundation

// MARK: - Real Blueprint Builders for All 6 Picktype Pipelines

@MainActor
public enum PipelineBlueprintFactory {
    private static func modelName(for role: ModelRole, modelID: String, lang: AppLanguage) -> String {
        let trimmed = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return L10n.t("已停用", "Off", lang)
        }
        if let entry = ModelCatalog.entry(id: trimmed) {
            return entry.localizedName(lang)
        }
        return URL(fileURLWithPath: trimmed).lastPathComponent
    }

    // 1. Video / Audio Subtitles (or existing subtitle files)
    public static func subtitles(
        settings: AppSettings,
        ffmpegReady: Bool,
        whisperReady: Bool,
        lexiconCount: Int,
        subtitleFilesOnly: Bool = false,
        lang: AppLanguage? = nil
    ) -> PipelineBlueprint {
        let activeLang = lang ?? settings.appLanguage
        let vadOn = !settings.selectedVADModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasHotwords = !settings.subtitleCustomHotwords.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let lexOn = lexiconCount > 0 || hasHotwords
        let proofreadOn = settings.subtitleLLMProofreadMode != .off
        let translateOn = settings.subtitleTranslateMode != .none

        let phoneticNode = PipelineNodeSpec(
            id: .subPhoneticFix,
            titleZh: "同音快纠", titleEn: "Sound-alike Fix",
            summaryZh: "本地修正读音相近错字", summaryEn: "Fix homophones locally",
            detailZh: "依据词库与历史校对记忆，快速修正读音相近的专有名词拼写错误。",
            detailEn: "Applies fast phonetic matching from the lexicon and past proofreading edits.",
            bypassEffectZh: "保留转写模型的原始拼写。", bypassEffectEn: "Keeps raw spelling from transcription.",
            systemImage: "wand.and.stars.inverse",
            category: .lexicon,
            isOptional: true,
            engineLabel: L10n.t("本地词库规则", "Local lexicon", activeLang),
            isReady: true,
            isEnabled: settings.subtitlePhoneticCorrectionEnabled,
            currentSettings: [
                PipelineSettingSummary(labelZh: "同音快纠", labelEn: "Phonetic fix", value: settings.subtitlePhoneticCorrectionEnabled ? L10n.t("开启", "On", activeLang) : L10n.t("关闭", "Off", activeLang)),
            ],
            actionHint: .openSettings
        )

        let llmProofreadNode = PipelineNodeSpec(
            id: .subLLMProofread,
            titleZh: "上下文精校", titleEn: "Context Proofread",
            summaryZh: "结合前后句修正术语", summaryEn: "Refine terms using context",
            detailZh: "按需或全文调用语言模型，结合上下句语义统一术语写法与标点断句。",
            detailEn: "Uses a language model on demand or full text to refine terminology and punctuation.",
            bypassEffectZh: "跳过大模型二次精校。", bypassEffectEn: "Skips language-model proofreading.",
            systemImage: "text.magnifyingglass",
            category: .model,
            isOptional: true,
            engineLabel: settings.subtitleProofreadProvider == .customAPI
                ? settings.customAPIModel
                : modelName(for: .translateLocal, modelID: settings.effectiveProofreadModel, lang: activeLang),
            isReady: true,
            isEnabled: proofreadOn,
            currentSettings: [
                PipelineSettingSummary(labelZh: "模式", labelEn: "Mode", value: settings.subtitleLLMProofreadMode.localizedTitle(activeLang)),
                PipelineSettingSummary(
                    labelZh: "引擎", labelEn: "Engine",
                    value: settings.subtitleProofreadProvider == .customAPI
                        ? (settings.customAPIModel.isEmpty ? L10n.t("云端接口", "Cloud API", activeLang) : settings.customAPIModel)
                        : modelName(for: .translateLocal, modelID: settings.effectiveProofreadModel, lang: activeLang)
                ),
            ]
        )

        let translateNode = PipelineNodeSpec(
            id: .subTranslate,
            titleZh: "字幕翻译", titleEn: "Translate",
            summaryZh: "生成译文或双语对照字幕", summaryEn: "Create translated or bilingual cues",
            detailZh: "保留原始时间轴与断句结构，按设定人设和术语表翻译为目标语言。",
            detailEn: "Translates cues while preserving timing and respecting glossary rules.",
            bypassEffectZh: "仅导出原语言字幕文件。", bypassEffectEn: "Exports original-language subtitles only.",
            systemImage: "character.bubble",
            category: .model,
            modelRole: .translateLocal,
            isOptional: true,
            engineLabel: settings.translationEngine.localizedShortLabel(activeLang),
            isReady: true,
            isEnabled: translateOn,
            currentSettings: [
                PipelineSettingSummary(labelZh: "模式", labelEn: "Mode", value: settings.subtitleTranslateMode.localizedDisplayName(activeLang)),
                PipelineSettingSummary(labelZh: "引擎", labelEn: "Engine", value: settings.translationEngine.localizedShortLabel(activeLang)),
                PipelineSettingSummary(labelZh: "目标语", labelEn: "Target", value: settings.translationTargetLang.displayName),
            ]
        )

        if subtitleFilesOnly {
            return PipelineBlueprint(
                kind: .subtitles,
                titleZh: "已有字幕处理流水线",
                titleEn: "Subtitle file pipeline",
                input: PipelineEndpointDescriptor(
                    titleZh: "已有字幕", titleEn: "Subtitles",
                    subtitleZh: "SRT / ASS / VTT", subtitleEn: "SRT / ASS / VTT",
                    systemImage: "doc.text",
                    acceptsFileDrop: true
                ),
                nodes: [phoneticNode, llmProofreadNode, translateNode],
                output: PipelineEndpointDescriptor(
                    titleZh: "处理后字幕", titleEn: "Processed",
                    subtitleZh: "SRT / ASS / VTT", subtitleEn: "SRT / ASS / VTT",
                    systemImage: "doc.text.fill",
                    acceptsFileDrop: false
                )
            )
        }

        let nodes: [PipelineNodeSpec] = [
            PipelineNodeSpec(
                id: .subExtractAudio,
                titleZh: "提取音轨", titleEn: "Extract Audio",
                summaryZh: "分离 16kHz 单声道语音", summaryEn: "Prepare 16kHz mono speech track",
                detailZh: "从视频或音频中解码出清晰的 16kHz 单声道波形，供后续检测与转写使用。",
                detailEn: "Decodes a clean 16kHz mono waveform from media files for detection and transcription.",
                bypassEffectZh: "核心步骤，无法跳过。", bypassEffectEn: "Core step; cannot be skipped.",
                systemImage: "waveform.path.ecg",
                category: .tool,
                isOptional: false,
                engineLabel: "FFmpeg",
                isReady: ffmpegReady,
                isEnabled: true,
                currentSettings: [
                    PipelineSettingSummary(labelZh: "格式", labelEn: "Format", value: L10n.t("16kHz 单声道 WAV", "16kHz mono WAV", activeLang)),
                    PipelineSettingSummary(labelZh: "状态", labelEn: "Status", value: ffmpegReady ? L10n.t("已就绪", "Ready", activeLang) : L10n.t("未安装 FFmpeg", "FFmpeg missing", activeLang), isWarning: !ffmpegReady),
                ],
                unavailableReasonZh: ffmpegReady ? nil : L10n.t("未检测到 FFmpeg，无法提取音轨。", "FFmpeg is not installed; audio extraction unavailable.", .zhHans),
                unavailableReasonEn: ffmpegReady ? nil : "FFmpeg is not installed; audio extraction unavailable.",
                actionHint: ffmpegReady ? .readOnly : .openSettings
            ),
            PipelineNodeSpec(
                id: .subVAD,
                titleZh: "找人声片段", titleEn: "Find Speech",
                summaryZh: "跳过静音与背景噪声", summaryEn: "Skip silence and background noise",
                detailZh: "先找出有人说话的时间段，再分段送去转写，减少静音幻觉并提升长视频稳定性。",
                detailEn: "Detects active speech segments first to prevent hallucinations on silence.",
                bypassEffectZh: "整段音频将直接送去转写。", bypassEffectEn: "The entire audio track goes straight to transcription.",
                systemImage: "waveform.and.magnifyingglass",
                category: .model,
                modelRole: .voiceActivity,
                isOptional: true,
                engineLabel: modelName(for: .voiceActivity, modelID: settings.selectedVADModel, lang: activeLang),
                isReady: vadOn,
                isEnabled: vadOn,
                currentSettings: [
                    PipelineSettingSummary(labelZh: "检测模型", labelEn: "VAD model", value: modelName(for: .voiceActivity, modelID: settings.selectedVADModel, lang: activeLang), isWarning: !vadOn),
                ],
                unavailableReasonZh: vadOn ? nil : L10n.t("未选择人声检测模型，可点击前往设置选择。", "No voice activity model selected.", .zhHans),
                unavailableReasonEn: vadOn ? nil : "No voice activity model selected.",
                actionHint: .openSettings
            ),
            PipelineNodeSpec(
                id: .subTranscribe,
                titleZh: "语音转文字", titleEn: "Transcribe",
                summaryZh: "将语音转为带时间轴字幕", summaryEn: "Convert speech into timed cues",
                detailZh: "使用当前选定的语音转写模型生成原始字幕文本与时间轴。",
                detailEn: "Runs the selected speech recognition model to produce raw timed subtitle cues.",
                bypassEffectZh: "核心步骤，无法跳过。", bypassEffectEn: "Core step; cannot be skipped.",
                systemImage: "captions.bubble",
                category: .model,
                modelRole: .transcribe,
                isOptional: false,
                engineLabel: modelName(for: .transcribe, modelID: settings.subtitleModel, lang: activeLang),
                isReady: whisperReady,
                isEnabled: true,
                currentSettings: [
                    PipelineSettingSummary(labelZh: "转写模型", labelEn: "Model", value: modelName(for: .transcribe, modelID: settings.subtitleModel, lang: activeLang), isWarning: !whisperReady),
                    PipelineSettingSummary(labelZh: "识别语言", labelEn: "Source", value: settings.subtitleLanguage.localizedDisplayName(activeLang)),
                ],
                unavailableReasonZh: whisperReady ? nil : L10n.t("未检测到 whisper-cli 或语音模型，请在模型下载中安装。", "whisper-cli or speech model missing.", .zhHans),
                unavailableReasonEn: whisperReady ? nil : "whisper-cli or speech model missing."
            ),
            PipelineNodeSpec(
                id: .subLexiconPrompt,
                titleZh: "词库前排提示", titleEn: "Prompt Terms",
                summaryZh: "把人名和术语放到提示最前", summaryEn: "Bias model with key names & terms",
                detailZh: "优先将本次只言片语、常用纠错和领域术语塞入识别提示，提高专有名词命中率。",
                detailEn: "Places session terms, learned fixes, and domain words ahead of the model prompt.",
                bypassEffectZh: "模型仅凭通用词表识别专有名词。", bypassEffectEn: "Uses only the model's general vocabulary.",
                systemImage: "text.badge.star",
                category: .lexicon,
                isOptional: true,
                engineLabel: lexiconCount > 0 ? L10n.t("\(lexiconCount) 词启用", "\(lexiconCount) terms", activeLang) : L10n.t("未启用词库", "No terms", activeLang),
                isReady: true,
                isEnabled: lexOn,
                currentSettings: [
                    PipelineSettingSummary(labelZh: "领域词库", labelEn: "Lexicon", value: L10n.t("\(lexiconCount) 词", "\(lexiconCount) terms", activeLang)),
                    PipelineSettingSummary(labelZh: "本次人名", labelEn: "Hotwords", value: hasHotwords ? L10n.t("已填写", "Set", activeLang) : L10n.t("未填写", "Empty", activeLang)),
                ]
            ),
            PipelineNodeSpec(
                id: .subSpeakers,
                titleZh: "区分说话人", titleEn: "Speakers",
                summaryZh: "为每句字幕标出说话人", summaryEn: "Attribute lines to each speaker",
                detailZh: "按声纹聚类区分不同说话人，并在导出字幕或会议纪要时保留说话人标记。",
                detailEn: "Clusters voices across the recording to label speakers in subtitles and minutes.",
                bypassEffectZh: "导出字幕不标注说话人。", bypassEffectEn: "Subtitles are exported without speaker labels.",
                systemImage: "person.2.wave.2",
                category: .model,
                modelRole: .speakers,
                isOptional: true,
                engineLabel: modelName(for: .speakers, modelID: settings.selectedSpeakersModel, lang: activeLang),
                isReady: !settings.selectedSpeakersModel.isEmpty,
                isEnabled: settings.subtitleSpeakerLabels,
                currentSettings: [
                    PipelineSettingSummary(labelZh: "标注说话人", labelEn: "Speaker labels", value: settings.subtitleSpeakerLabels ? L10n.t("开启", "On", activeLang) : L10n.t("关闭", "Off", activeLang)),
                    PipelineSettingSummary(labelZh: "声纹模型", labelEn: "Model", value: modelName(for: .speakers, modelID: settings.selectedSpeakersModel, lang: activeLang), isWarning: settings.selectedSpeakersModel.isEmpty),
                ],
                unavailableReasonZh: settings.selectedSpeakersModel.isEmpty ? L10n.t("尚未选择说话人区分模型。", "No speaker diarization model selected.", .zhHans) : nil,
                unavailableReasonEn: settings.selectedSpeakersModel.isEmpty ? "No speaker diarization model selected." : nil
            ),
            phoneticNode,
            llmProofreadNode,
            translateNode,
        ]

        return PipelineBlueprint(
            kind: .subtitles,
            titleZh: "视频字幕流水线",
            titleEn: "Subtitle pipeline",
            input: PipelineEndpointDescriptor(
                titleZh: "音视频", titleEn: "Media",
                subtitleZh: "拖入视频/音频", subtitleEn: "Drop media",
                systemImage: "film",
                acceptsFileDrop: true
            ),
            nodes: nodes,
            output: PipelineEndpointDescriptor(
                titleZh: "字幕文件", titleEn: "Subtitles",
                subtitleZh: "SRT / ASS / VTT", subtitleEn: "SRT / ASS / VTT",
                systemImage: "doc.text",
                acceptsFileDrop: false
            )
        )
    }

    // 2. Batch OCR (5 nodes) vs Manga & In-place Translation (8 nodes)
    public static func batchOCR(
        settings: AppSettings,
        mode: BatchWorkbenchMode? = nil,
        mlxReady: Bool,
        lexiconCount: Int,
        lang: AppLanguage? = nil
    ) -> PipelineBlueprint {
        let activeLang = lang ?? settings.appLanguage
        let resolvedMode = mode ?? settings.batchWorkbenchMode

        if resolvedMode == .documentOCR {
            let layoutOn = !settings.selectedLayoutModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let docFormats = settings.activeBatchFormats(for: .documentOCR)
            let docNodes: [PipelineNodeSpec] = [
                PipelineNodeSpec(
                    id: .batchIngest,
                    titleZh: "页面分流", titleEn: "Page Router",
                    summaryZh: "拆分文档页面并评估复杂度", summaryEn: "Split PDF & image pages by complexity",
                    detailZh: "读取输入 PDF 与图片并逐页评估，判断每页适合系统快速识别还是本地模型精读。",
                    detailEn: "Expands PDFs and images into pages and routes each page to the right engine.",
                    bypassEffectZh: "核心步骤，无法跳过。", bypassEffectEn: "Core step; cannot be skipped.",
                    systemImage: "rectangle.stack",
                    category: .tool,
                    isOptional: false,
                    engineLabel: settings.batchEngineMode.localizedDisplayName(activeLang),
                    isReady: true,
                    isEnabled: true,
                    currentSettings: [
                        PipelineSettingSummary(labelZh: "路由策略", labelEn: "Routing", value: settings.batchEngineMode.localizedDisplayName(activeLang)),
                    ]
                ),
                PipelineNodeSpec(
                    id: .batchLayout,
                    titleZh: "版面分析", titleEn: "Layout Analysis",
                    summaryZh: "识别多栏阅读顺序、表格与公式", summaryEn: "Detect columns, tables & formulas",
                    detailZh: "分析多栏排版、表格、公式与插图区域，并输出正确阅读顺序。",
                    detailEn: "Analyzes multi-column reading order, tables, formulas, and figure regions.",
                    bypassEffectZh: "不做版面分块，直接整页识别。", bypassEffectEn: "Skips layout detection and reads whole pages.",
                    systemImage: "square.grid.2x2",
                    category: .model,
                    modelRole: .layout,
                    isOptional: true,
                    engineLabel: modelName(for: .layout, modelID: settings.selectedLayoutModel, lang: activeLang),
                    isReady: layoutOn,
                    isEnabled: layoutOn,
                    currentSettings: [
                        PipelineSettingSummary(labelZh: "版面模型", labelEn: "Model", value: modelName(for: .layout, modelID: settings.selectedLayoutModel, lang: activeLang), isWarning: !layoutOn),
                    ],
                    unavailableReasonZh: layoutOn ? nil : L10n.t("未选择版面分析模型，可在模型选择中启用。", "No layout analysis model selected.", .zhHans),
                    unavailableReasonEn: layoutOn ? nil : "No layout analysis model selected.",
                    actionHint: .openSettings
                ),
                PipelineNodeSpec(
                    id: .batchRecognize,
                    titleZh: "主力文字识别", titleEn: "Recognize",
                    summaryZh: "提取正文、表格与公式", summaryEn: "Extract body text, tables & math",
                    detailZh: "结合系统识别与本地视觉模型完成逐页文字识别，兼顾速度与复杂版面准确度。",
                    detailEn: "Combines built-in recognition and local visual models for high-accuracy OCR.",
                    bypassEffectZh: "核心步骤，无法跳过。", bypassEffectEn: "Core step; cannot be skipped.",
                    systemImage: "doc.text.viewfinder",
                    category: .model,
                    modelRole: .fineOCR,
                    isOptional: false,
                    engineLabel: modelName(for: .fineOCR, modelID: settings.selectedVLMModel, lang: activeLang),
                    isReady: mlxReady || settings.batchEngineMode == .vision,
                    isEnabled: true,
                    currentSettings: [
                        PipelineSettingSummary(labelZh: "精细模型", labelEn: "Fine model", value: modelName(for: .fineOCR, modelID: settings.selectedVLMModel, lang: activeLang)),
                        PipelineSettingSummary(labelZh: "运行环境", labelEn: "Runtime", value: (mlxReady || settings.batchEngineMode == .vision) ? L10n.t("已就绪", "Ready", activeLang) : L10n.t("MLX 未就绪", "MLX missing", activeLang), isWarning: !(mlxReady || settings.batchEngineMode == .vision)),
                    ],
                    unavailableReasonZh: (mlxReady || settings.batchEngineMode == .vision) ? nil : L10n.t("本地 MLX 运行环境未就绪，可切换仅用系统 Vision 或在设置中检查环境。", "Local MLX runtime is not ready.", .zhHans),
                    unavailableReasonEn: (mlxReady || settings.batchEngineMode == .vision) ? nil : "Local MLX runtime is not ready."
                ),
                PipelineNodeSpec(
                    id: .batchTranslate,
                    titleZh: "译文导出", titleEn: "Translate MD",
                    summaryZh: "可选同步输出译文版 Markdown", summaryEn: "Optionally export translated Markdown",
                    detailZh: "在识别结束后按所选翻译引擎、目标语与领域词库输出一份译文版 Markdown。",
                    detailEn: "Optionally exports a translated Markdown copy using your engine, target language, and glossary.",
                    bypassEffectZh: "仅导出原文识别结果。", bypassEffectEn: "Exports recognized source text only.",
                    systemImage: "character.bubble",
                    category: .model,
                    modelRole: .translateLocal,
                    isOptional: true,
                    engineLabel: settings.translationEngine.localizedShortLabel(activeLang),
                    isReady: true,
                    isEnabled: settings.batchTranslateEnabled,
                    currentSettings: [
                        PipelineSettingSummary(labelZh: "翻译 MD", labelEn: "Translated MD", value: settings.batchTranslateEnabled ? L10n.t("开启", "On", activeLang) : L10n.t("关闭", "Off", activeLang)),
                        PipelineSettingSummary(labelZh: "引擎 / 目标", labelEn: "Engine", value: "\(settings.translationEngine.localizedShortLabel(activeLang)) · \(settings.translationTargetLang.displayName)"),
                        PipelineSettingSummary(labelZh: "领域词库", labelEn: "Lexicon", value: L10n.t("\(lexiconCount) 词", "\(lexiconCount) terms", activeLang)),
                    ]
                ),
                PipelineNodeSpec(
                    id: .batchExport,
                    titleZh: "封装导出", titleEn: "Export",
                    summaryZh: "输出双层 PDF、MD、Word 等文件", summaryEn: "Write searchable PDF, MD & Word files",
                    detailZh: "按所选格式在原文件旁生成双层可搜索 PDF、Markdown、纯文本、Word、网页或 JSON。",
                    detailEn: "Writes searchable PDFs, Markdown, plain text, DOCX, HTML, or JSON beside each source.",
                    bypassEffectZh: "核心步骤，无法跳过。", bypassEffectEn: "Core step; cannot be skipped.",
                    systemImage: "square.and.arrow.up",
                    category: .output,
                    isOptional: false,
                    engineLabel: L10n.t("\(docFormats.count) 种格式", "\(docFormats.count) formats", activeLang),
                    isReady: true,
                    isEnabled: true,
                    currentSettings: [
                        PipelineSettingSummary(labelZh: "格式数", labelEn: "Formats", value: L10n.t("\(docFormats.count) 种", "\(docFormats.count)", activeLang)),
                        PipelineSettingSummary(labelZh: "输出位置", labelEn: "Output", value: settings.batchUseCustomOutputDir ? L10n.t("自定义目录", "Custom folder", activeLang) : L10n.t("原文件旁", "Next to source", activeLang)),
                    ]
                ),
            ]
            return PipelineBlueprint(
                kind: .batchOCR,
                titleZh: "文档 / 书籍 OCR 流水线",
                titleEn: "Document & book OCR pipeline",
                input: PipelineEndpointDescriptor(
                    titleZh: "文档 / 图片", titleEn: "Docs / Images",
                    subtitleZh: "PDF / 图片", subtitleEn: "PDF / Img",
                    systemImage: "doc.viewfinder",
                    acceptsFileDrop: true
                ),
                nodes: docNodes,
                output: PipelineEndpointDescriptor(
                    titleZh: "双层 PDF / 文本", titleEn: "PDF / Text",
                    subtitleZh: "PDF / MD / DOCX", subtitleEn: "PDF / MD / DOCX",
                    systemImage: "folder.badge.gearshape",
                    acceptsFileDrop: false
                )
            )
        }

        // Comic / In-place Translation Mode (8 nodes)
        let regionOn = !settings.selectedTextRegionsModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let secondRegion = settings.secondTextRegionsModel.trimmingCharacters(in: .whitespacesAndNewlines)
        let cropOn = !settings.selectedCropTextModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let inpaintOn = !settings.selectedInpaintModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let lexTMOn = lexiconCount > 0 || settings.translationMemoryEnabled
        let comicFormats = settings.activeBatchFormats(for: .comicTranslate)

        let nodes: [PipelineNodeSpec] = [
            PipelineNodeSpec(
                id: .batchIngest,
                titleZh: "页面拆包", titleEn: "Unpack Pages",
                summaryZh: "展开漫画归档与图文页面", summaryEn: "Unpack CBZ archives & comic pages",
                detailZh: "读取 .cbz 漫画包、PDF 或图片序列，按阅读顺序展开为逐页图像。",
                detailEn: "Extracts pages from CBZ archives, PDFs, or image folders in reading order.",
                bypassEffectZh: "核心步骤，无法跳过。", bypassEffectEn: "Core step; cannot be skipped.",
                systemImage: "rectangle.stack",
                category: .tool,
                isOptional: false,
                engineLabel: settings.batchEngineMode.localizedDisplayName(activeLang),
                isReady: true,
                isEnabled: true,
                currentSettings: [
                    PipelineSettingSummary(labelZh: "路由策略", labelEn: "Routing", value: settings.batchEngineMode.localizedDisplayName(activeLang)),
                ]
            ),
            PipelineNodeSpec(
                id: .batchLayout,
                titleZh: "气泡与文字区域", titleEn: "Bubbles & Regions",
                summaryZh: "定位对话框、拟声与排版文字", summaryEn: "Locate speech bubbles & lettering",
                detailZh: "检测漫画气泡、旁白框和背景文字位置，支持叠加第二个区域模型减少漏框。",
                detailEn: "Detects speech bubbles and text regions, with optional second detector pass.",
                bypassEffectZh: "不做气泡检测，改用常规版面切分。", bypassEffectEn: "Skips bubble detector and falls back to generic layout.",
                systemImage: "square.grid.2x2",
                category: .model,
                modelRole: .textRegions,
                isOptional: true,
                engineLabel: modelName(for: .textRegions, modelID: settings.selectedTextRegionsModel, lang: activeLang),
                isReady: regionOn,
                isEnabled: regionOn,
                currentSettings: {
                    var list = [
                        PipelineSettingSummary(labelZh: "主区域模型", labelEn: "Primary", value: modelName(for: .textRegions, modelID: settings.selectedTextRegionsModel, lang: activeLang), isWarning: !regionOn),
                    ]
                    if !secondRegion.isEmpty {
                        list.append(PipelineSettingSummary(labelZh: "第二模型", labelEn: "Second", value: modelName(for: .textRegions, modelID: secondRegion, lang: activeLang)))
                    }
                    return list
                }(),
                unavailableReasonZh: regionOn ? nil : L10n.t("未选择文字区域检测模型，可在模型选择中启用。", "No text-region model selected.", .zhHans),
                unavailableReasonEn: regionOn ? nil : "No text-region model selected.",
                actionHint: .openSettings
            ),
            PipelineNodeSpec(
                id: .batchRecognize,
                titleZh: "主力文字识别", titleEn: "Recognize",
                summaryZh: "提取气泡与旁白文字", summaryEn: "Read bubble & caption text",
                detailZh: "识别各区域内的对白与旁白文字，竖排日文按从右上到左下顺序重组。",
                detailEn: "Recognizes dialogue and captions, reordering vertical Japanese right-to-left.",
                bypassEffectZh: "核心步骤，无法跳过。", bypassEffectEn: "Core step; cannot be skipped.",
                systemImage: "doc.text.viewfinder",
                category: .model,
                modelRole: .fineOCR,
                isOptional: false,
                engineLabel: modelName(for: .fineOCR, modelID: settings.selectedVLMModel, lang: activeLang),
                isReady: mlxReady || settings.batchEngineMode == .vision,
                isEnabled: true,
                currentSettings: [
                    PipelineSettingSummary(labelZh: "精细模型", labelEn: "Fine model", value: modelName(for: .fineOCR, modelID: settings.selectedVLMModel, lang: activeLang)),
                    PipelineSettingSummary(labelZh: "运行环境", labelEn: "Runtime", value: (mlxReady || settings.batchEngineMode == .vision) ? L10n.t("已就绪", "Ready", activeLang) : L10n.t("MLX 未就绪", "MLX missing", activeLang), isWarning: !(mlxReady || settings.batchEngineMode == .vision)),
                ],
                unavailableReasonZh: (mlxReady || settings.batchEngineMode == .vision) ? nil : L10n.t("本地 MLX 运行环境未就绪，可切换仅用系统 Vision 或在设置中检查环境。", "Local MLX runtime is not ready.", .zhHans),
                unavailableReasonEn: (mlxReady || settings.batchEngineMode == .vision) ? nil : "Local MLX runtime is not ready."
            ),
            PipelineNodeSpec(
                id: .batchCropText,
                titleZh: "小字补读", titleEn: "Small Text",
                summaryZh: "重读竖排、拟声与手写小块", summaryEn: "Re-read tiny crops & lettering",
                detailZh: "针对漫画手写、拟声字或模糊小字裁片进行补充识别，降低漏字率。",
                detailEn: "Re-reads small or stylized crops such as comic lettering and sound effects.",
                bypassEffectZh: "仅使用主力识别结果。", bypassEffectEn: "Uses only primary OCR output.",
                systemImage: "text.viewfinder",
                category: .model,
                modelRole: .cropText,
                isOptional: true,
                engineLabel: modelName(for: .cropText, modelID: settings.selectedCropTextModel, lang: activeLang),
                isReady: cropOn,
                isEnabled: cropOn,
                currentSettings: [
                    PipelineSettingSummary(labelZh: "补读模型", labelEn: "Model", value: modelName(for: .cropText, modelID: settings.selectedCropTextModel, lang: activeLang), isWarning: !cropOn),
                ],
                unavailableReasonZh: cropOn ? nil : L10n.t("未选择小字补读模型。", "No small-text crop OCR model selected.", .zhHans),
                unavailableReasonEn: cropOn ? nil : "No small-text crop OCR model selected.",
                actionHint: .openSettings
            ),
            PipelineNodeSpec(
                id: .batchLexiconTM,
                titleZh: "词库与记忆", titleEn: "Glossary & TM",
                summaryZh: "复用译名表与历史译句", summaryEn: "Reuse terminology & past translations",
                detailZh: "先匹配本地翻译记忆缓存，并把已勾选领域术语注入翻译提示。",
                detailEn: "Reuses cached translation memory and injects selected domain terms.",
                bypassEffectZh: "每次独立翻译，不复用译名与缓存。", bypassEffectEn: "Translates fresh without glossary or memory.",
                systemImage: "books.vertical",
                category: .lexicon,
                isOptional: true,
                engineLabel: lexiconCount > 0 ? L10n.t("\(lexiconCount) 词启用", "\(lexiconCount) terms", activeLang) : L10n.t("翻译记忆", "Memory", activeLang),
                isReady: true,
                isEnabled: lexTMOn,
                currentSettings: [
                    PipelineSettingSummary(labelZh: "领域词库", labelEn: "Lexicon", value: L10n.t("\(lexiconCount) 词", "\(lexiconCount) terms", activeLang)),
                    PipelineSettingSummary(labelZh: "翻译记忆", labelEn: "Memory", value: settings.translationMemoryEnabled ? L10n.t("开启", "On", activeLang) : L10n.t("关闭", "Off", activeLang)),
                ],
                actionHint: .openSettings
            ),
            PipelineNodeSpec(
                id: .batchInpaint,
                titleZh: "擦字补画", titleEn: "Erase & Fill",
                summaryZh: "抹除原字并还原漫画底图", summaryEn: "Remove source text & restore art",
                detailZh: "在漫画或排版文档原位翻译时，先抹去原文字并修补背景纹理。",
                detailEn: "Erases original lettering and reconstructs background artwork for typesetting.",
                bypassEffectZh: "改用纯底色块覆盖原文字。", bypassEffectEn: "Covers original text with a flat background fill.",
                systemImage: "wand.and.rays",
                category: .model,
                modelRole: .inpaint,
                isOptional: true,
                engineLabel: modelName(for: .inpaint, modelID: settings.selectedInpaintModel, lang: activeLang),
                isReady: inpaintOn,
                isEnabled: inpaintOn,
                currentSettings: [
                    PipelineSettingSummary(labelZh: "修补模型", labelEn: "Model", value: modelName(for: .inpaint, modelID: settings.selectedInpaintModel, lang: activeLang), isWarning: !inpaintOn),
                ],
                unavailableReasonZh: inpaintOn ? nil : L10n.t("未选择擦字补画模型，将改用纯色块覆盖。", "No inpainting model selected.", .zhHans),
                unavailableReasonEn: inpaintOn ? nil : "No inpainting model selected.",
                actionHint: .openSettings
            ),
            PipelineNodeSpec(
                id: .batchTranslate,
                titleZh: "翻译与原位嵌字", titleEn: "Translate & Typeset",
                summaryZh: "翻译并回填气泡译文与拟声词", summaryEn: "Translate & typeset bubbles and SFX",
                detailZh: "按目标语言、人设和拟声策略翻译对白并原位排入气泡（支持细长气泡竖排中文）。",
                detailEn: "Translates dialogue and typesets it inside bubbles with your SFX and vertical options.",
                bypassEffectZh: "核心步骤，无法跳过。", bypassEffectEn: "Core step; cannot be skipped.",
                systemImage: "character.bubble",
                category: .model,
                modelRole: .translateLocal,
                isOptional: false,
                engineLabel: settings.translationEngine.localizedShortLabel(activeLang),
                isReady: true,
                isEnabled: true,
                currentSettings: [
                    PipelineSettingSummary(labelZh: "引擎 / 目标", labelEn: "Engine", value: "\(settings.translationEngine.localizedShortLabel(activeLang)) · \(settings.translationTargetLang.displayName)"),
                    PipelineSettingSummary(labelZh: "拟声词策略", labelEn: "SFX", value: settings.comicSFXStrategy.shortLabel),
                    PipelineSettingSummary(labelZh: "竖排中文", labelEn: "Vertical", value: settings.comicVerticalTypesetting ? L10n.t("开启", "On", activeLang) : L10n.t("关闭", "Off", activeLang)),
                ]
            ),
            PipelineNodeSpec(
                id: .batchExport,
                titleZh: "封装导出", titleEn: "Export",
                summaryZh: "打包译制版 PDF 与 CBZ 漫画包", summaryEn: "Package translated PDF & CBZ",
                detailZh: "按所选格式在原文件旁输出保留原画质的译制版 PDF 或 .cbz 漫画包。",
                detailEn: "Writes translated PDF or .cbz comic archives beside each source file.",
                bypassEffectZh: "核心步骤，无法跳过。", bypassEffectEn: "Core step; cannot be skipped.",
                systemImage: "square.and.arrow.up",
                category: .output,
                isOptional: false,
                engineLabel: L10n.t("\(comicFormats.count) 种格式", "\(comicFormats.count) formats", activeLang),
                isReady: true,
                isEnabled: true,
                currentSettings: [
                    PipelineSettingSummary(labelZh: "格式数", labelEn: "Formats", value: L10n.t("\(comicFormats.count) 种", "\(comicFormats.count)", activeLang)),
                    PipelineSettingSummary(labelZh: "输出位置", labelEn: "Output", value: settings.batchUseCustomOutputDir ? L10n.t("自定义目录", "Custom folder", activeLang) : L10n.t("原文件旁", "Next to source", activeLang)),
                ]
            ),
        ]

        return PipelineBlueprint(
            kind: .batchOCR,
            titleZh: "漫画 / 图文原位翻译流水线",
            titleEn: "Manga & in-place translation pipeline",
            input: PipelineEndpointDescriptor(
                titleZh: "漫画 / 图文", titleEn: "Comics / Pages",
                subtitleZh: "CBZ / PDF / 图片", subtitleEn: "CBZ / PDF / Img",
                systemImage: "rectangle.3.group.bubble",
                acceptsFileDrop: true
            ),
            nodes: nodes,
            output: PipelineEndpointDescriptor(
                titleZh: "译制成品", titleEn: "Translated",
                subtitleZh: "译制 PDF / CBZ", subtitleEn: "PDF / CBZ",
                systemImage: "folder.badge.gearshape",
                acceptsFileDrop: false
            )
        )
    }

    // 3. Document Format Conversion (Adaptive 3-branch: PDF 7-node / TXT 5-node / Structured 4-node)
    public static func documentConvert(
        settings: AppSettings,
        options: DocumentConversionOptions,
        isLite: Bool,
        pandocReady: Bool,
        typstReady: Bool,
        sourceKind: DocumentSourceKind = .structured,
        lang: AppLanguage? = nil
    ) -> PipelineBlueprint {
        let activeLang = lang ?? settings.appLanguage
        let translateOn = options.translateMode != .off
        let hasAPIKey = !(KeychainStore.loadAPIKey() ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let polishBackend = DocumentMarkdownPipeline.resolvePolishBackend(
            settings: settings,
            isLite: isLite,
            hasAPIKey: hasAPIKey
        )
        let (polishReady, polishLabel): (Bool, String) = {
            switch polishBackend {
            case .localGeneralLLM(let modelID):
                return (true, modelName(for: .translateLocal, modelID: modelID, lang: activeLang))
            case .byokAPI(let model):
                return (true, model.isEmpty ? L10n.t("云端接口", "Cloud API", activeLang) : model)
            case .unavailableSpecialistOnly:
                return (false, L10n.t("需通用模型", "Needs general LLM", activeLang))
            case .unavailableNoAPIKey:
                return (false, L10n.t("需配置密钥", "Needs API key", activeLang))
            }
        }()

        let polishNode = PipelineNodeSpec(
            id: .docPolish,
            titleZh: sourceKind == .pdf ? L10n.t("脏段精修", "Targeted Polish", .zhHans) : L10n.t("排版精修", "Layout Polish", .zhHans),
            titleEn: sourceKind == .pdf ? "Targeted Polish" : "Layout Polish",
            summaryZh: sourceKind == .pdf ? L10n.t("仅对残留噪点段落调用模型", "Polish only flagged noisy blocks", .zhHans) : L10n.t("修复断行、层级与表格格式", "Clean line wraps & headings", .zhHans),
            summaryEn: sourceKind == .pdf ? "Polish only flagged noisy blocks" : "Clean line wraps & headings",
            detailZh: sourceKind == .pdf
                ? L10n.t("跳过干净正文，仅把仍有噪点或断行的段落交给通用语言模型精修，并执行保真校验。", "Leaves clean prose verbatim and sends only flagged noisy blocks through a general LLM with fidelity checks.", .zhHans)
                : L10n.t("调用通用语言模型或云端接口清理扫描件和网页的多余换行、错乱标题和表格。", "Uses a general LLM or cloud API to fix broken paragraphs, headings, and messy tables.", .zhHans),
            detailEn: sourceKind == .pdf
                ? "Leaves clean prose verbatim and sends only flagged noisy blocks through a general LLM with fidelity checks."
                : "Uses a general LLM or cloud API to fix broken paragraphs, headings, and messy tables.",
            bypassEffectZh: "直接保留原始解析结构。", bypassEffectEn: "Keeps raw parsed Markdown structure.",
            systemImage: "sparkles",
            category: .model,
            isOptional: true,
            engineLabel: polishLabel,
            isReady: polishReady,
            isEnabled: options.aiPolishLayout && polishReady,
            currentSettings: [
                PipelineSettingSummary(labelZh: "精修开关", labelEn: "Status", value: (options.aiPolishLayout && polishReady) ? L10n.t("开启", "On", activeLang) : L10n.t("关闭", "Off", activeLang)),
                PipelineSettingSummary(labelZh: "可用引擎", labelEn: "Backend", value: polishLabel, isWarning: !polishReady),
            ],
            unavailableReasonZh: {
                switch polishBackend {
                case .unavailableSpecialistOnly:
                    return L10n.t("当前仅配了专用翻译模型，需通用语言模型（如 Qwen3）或云端 API。", "Dedicated MT model selected; choose a general LLM (e.g. Qwen3) or cloud API.", .zhHans)
                case .unavailableNoAPIKey:
                    return L10n.t("请先在翻译设置填写云端 API 密钥以启用排版精修。", "Configure a cloud API key in Translation Settings to enable layout polish.", .zhHans)
                default:
                    return nil
                }
            }(),
            unavailableReasonEn: {
                switch polishBackend {
                case .unavailableSpecialistOnly:
                    return "Dedicated MT model selected; choose a general LLM (e.g. Qwen3) or cloud API."
                case .unavailableNoAPIKey:
                    return "Configure a cloud API key in Translation Settings to enable layout polish."
                default:
                    return nil
                }
            }()
        )

        let coreMLReady = LineBreakCoreMLClassifier.shared.isLoaded
        let activeTranslationEngine = settings.translationEngine.localizedShortLabel(activeLang)
        let resolvedExtractEngine: String = {
            switch options.parseFramework {
            case .auto:
                return isLite ? L10n.t("PDFKit 坐标引擎", "PDFKit Layout", activeLang) : L10n.t("PyMuPDF 坐标引擎", "PyMuPDF Layout", activeLang)
            case .nativeFast:
                return L10n.t("PDFKit 坐标引擎", "PDFKit Layout", activeLang)
            case .picktypeVLM:
                return L10n.t("视觉版面 VLM", "Vision Layout VLM", activeLang)
            case .markitdown:
                return "MarkItDown"
            case .docling:
                return "Docling"
            }
        }()
        let resolvedExportEngine: String = {
            switch options.outputFormat {
            case .epub:
                return "Pandoc · EPUB 3"
            case .pdf:
                if typstReady && options.pdfEngine == .typst {
                    return "Typst · PDF"
                }
                return options.pdfGenerateBookmarks ? L10n.t("WebKit · 书签 PDF", "WebKit · Bookmarks", activeLang) : "WebKit · PDF"
            case .docx:
                return "Pandoc · Word"
            case .md:
                return "Markdown"
            case .html:
                return "HTML"
            case .txt:
                return "Plain Text"
            case .rtf:
                return "RTF"
            }
        }()

        let translateNode = PipelineNodeSpec(
            id: .docTranslate,
            titleZh: "转换并翻译", titleEn: "Translate",
            summaryZh: "生成译文或双语对照（含图注）", summaryEn: "Translate prose & figure captions",
            detailZh: "跳过代码块与分隔线，逐段翻译正文与图片说明并按所选模式重组输出。",
            detailEn: "Translates prose blocks and figure captions while preserving code fences and layout.",
            bypassEffectZh: "保持文档原语言导出。", bypassEffectEn: "Exports the document in its source language.",
            systemImage: "character.bubble",
            category: .model,
            isOptional: true,
            engineLabel: activeTranslationEngine,
            isReady: true,
            isEnabled: translateOn,
            currentSettings: [
                PipelineSettingSummary(labelZh: "翻译引擎", labelEn: "Engine", value: activeTranslationEngine),
                PipelineSettingSummary(labelZh: "输出模式", labelEn: "Mode", value: options.translateMode.localizedLabel(activeLang)),
                PipelineSettingSummary(labelZh: "目标语言", labelEn: "Target", value: (options.useCustomTargetLanguage ? options.targetLanguage : settings.translationTargetLang).displayName),
            ]
        )

        let exportNode = PipelineNodeSpec(
            id: .docExport,
            titleZh: "排版导出", titleEn: "Render Export",
            summaryZh: options.outputFormat == .epub
                ? L10n.t("EPUB 3 深浅主题排版与目录", "Theme-safe EPUB 3 & TOC", .zhHans)
                : (options.outputFormat == .pdf && options.pdfGenerateBookmarks
                    ? L10n.t("矢量分页、页码与目录书签", "Vector pages, numbers & bookmarks", .zhHans)
                    : (options.outputFormat == .docx
                        ? L10n.t("套用中文排版 Word 模板", "Styled CJK Word template", .zhHans)
                        : L10n.t("生成目标格式与矢量分页", "Build target format & pages", .zhHans))),
            summaryEn: options.outputFormat == .epub
                ? "Theme-safe EPUB 3 & TOC"
                : (options.outputFormat == .pdf && options.pdfGenerateBookmarks
                    ? "Vector pages, numbers & bookmarks"
                    : (options.outputFormat == .docx ? "Styled CJK Word template" : "Build target format & pages")),
            detailZh: "通过原生排版引擎、Pandoc 或 Typst 输出带书签页码 PDF、EPUB 3 电子书及预设样式 Word。",
            detailEn: "Renders bookmarked PDFs, theme-safe EPUB 3 books, and styled DOCX files.",
            bypassEffectZh: "核心步骤，无法跳过。", bypassEffectEn: "Core step; cannot be skipped.",
            systemImage: "doc.richtext",
            category: .output,
            isOptional: false,
            engineLabel: resolvedExportEngine,
            isReady: true,
            isEnabled: true,
            currentSettings: [
                PipelineSettingSummary(labelZh: "导出引擎", labelEn: "Engine", value: resolvedExportEngine),
                PipelineSettingSummary(labelZh: "视觉风格", labelEn: "Style", value: options.stylePreset.localizedLabel(activeLang)),
                PipelineSettingSummary(labelZh: "生成目录", labelEn: "TOC", value: options.includeTOC ? L10n.t("层级 \(options.tocDepth)", "Depth \(options.tocDepth)", activeLang) : L10n.t("关闭", "Off", activeLang)),
            ]
        )

        if sourceKind == .pdf {
            let pdfNodes: [PipelineNodeSpec] = [
                PipelineNodeSpec(
                    id: .docInspect,
                    titleZh: "PDF 体检", titleEn: "PDF Inspect",
                    summaryZh: "检测缺字页、脏 OCR 与图版页", summaryEn: "Check OCR health & photo plates",
                    detailZh: "先评估文字层覆盖率、噪声比例和整页照片图版，发现异常时给出 3 选 1 处理提示。",
                    detailEn: "Scores text coverage, OCR noise, and photo plates before conversion begins.",
                    bypassEffectZh: "核心步骤，无法跳过。", bypassEffectEn: "Core step; cannot be skipped.",
                    systemImage: "stethoscope",
                    category: .tool,
                    isOptional: false,
                    engineLabel: isLite ? L10n.t("PDFKit 文本体检", "PDFKit Inspect", activeLang) : L10n.t("PyMuPDF 文本体检", "PyMuPDF Inspect", activeLang),
                    isReady: true,
                    isEnabled: true,
                    currentSettings: [
                        PipelineSettingSummary(labelZh: "自动补跑缺字页", labelEn: "Auto-OCR missing", value: settings.docConvertAutoOCRMissingPages ? L10n.t("开启", "On", activeLang) : L10n.t("关闭", "Off", activeLang)),
                        PipelineSettingSummary(labelZh: "整页图版嵌入", labelEn: "Photo plates", value: options.pdfEmbedFullPagePhotoPlates ? L10n.t("开启", "On", activeLang) : L10n.t("关闭", "Off", activeLang)),
                    ]
                ),
                PipelineNodeSpec(
                    id: .docExtract,
                    titleZh: "坐标与插图", titleEn: "Layout & Media",
                    summaryZh: "双栏重排并提取内嵌高清插图", summaryEn: "Reading order & native image crops",
                    detailZh: "按页面坐标还原多栏阅读顺序，并提取过滤水印后的内嵌插图或视觉版面裁图。",
                    detailEn: "Reconstructs reading order from coordinates and extracts non-watermark figures.",
                    bypassEffectZh: "核心步骤，无法跳过。", bypassEffectEn: "Core step; cannot be skipped.",
                    systemImage: "photo.on.rectangle.angled",
                    category: .tool,
                    isOptional: false,
                    engineLabel: resolvedExtractEngine,
                    isReady: true,
                    isEnabled: true,
                    currentSettings: [
                        PipelineSettingSummary(labelZh: "解析引擎", labelEn: "Engine", value: resolvedExtractEngine),
                        PipelineSettingSummary(labelZh: "提取插图", labelEn: "Extract media", value: options.extractMedia ? L10n.t("开启", "On", activeLang) : L10n.t("关闭", "Off", activeLang)),
                    ]
                ),
                PipelineNodeSpec(
                    id: .docClean,
                    titleZh: "断行重组与清洗", titleEn: "Reflow & Clean",
                    summaryZh: "CoreML 合段、接连字符与去页眉", summaryEn: "CoreML reflow, hyphens & headers",
                    detailZh: "运行自研 LineBreakReflowClassifier (24 KB) 判定断行边界，并执行词典接连字符、去页眉和离线纠错。",
                    detailEn: "Runs LineBreakReflowClassifier (24 KB) on ambiguous breaks plus dictionary hyphen and header repair.",
                    bypassEffectZh: "保留原始抽取断行与页眉页脚。", bypassEffectEn: "Keeps raw extracted wraps and headers.",
                    systemImage: "wand.and.stars",
                    category: coreMLReady ? .model : .tool,
                    isOptional: true,
                    engineLabel: coreMLReady ? L10n.t("自研 CoreML · 词典", "CoreML · Dict", activeLang) : L10n.t("离线词典规则", "Offline Rules", activeLang),
                    isReady: true,
                    isEnabled: options.cleanConvertedMarkdown,
                    currentSettings: [
                        PipelineSettingSummary(labelZh: "自研模型", labelEn: "CoreML", value: coreMLReady ? "LineBreak CoreML (24 KB)" : L10n.t("未加载（规则兜底）", "Unavailable (rules)", activeLang), isWarning: !coreMLReady),
                        PipelineSettingSummary(labelZh: "跳过页眉页脚", labelEn: "Skip headers", value: options.skipHeadersFooters ? L10n.t("开启", "On", activeLang) : L10n.t("关闭", "Off", activeLang)),
                        PipelineSettingSummary(labelZh: "离线纠错", labelEn: "L1 repair", value: options.cleanConvertedMarkdown ? L10n.t("开启", "On", activeLang) : L10n.t("关闭", "Off", activeLang)),
                    ]
                ),
                PipelineNodeSpec(
                    id: .docStructure,
                    titleZh: "目录锚定与分章", titleEn: "TOC & Chapters",
                    summaryZh: "锚定印刷目录、书签与图注说明", summaryEn: "Anchor printed TOC, bookmarks & captions",
                    detailZh: "优先校验并锚定印刷目录或 PDF 书签（屏蔽页眉误判与图版标题），并绑定插图说明。",
                    detailEn: "Validates and anchors printed Contents or PDF bookmarks while binding figure captions.",
                    bypassEffectZh: "按原始段落顺序输出，不拆分章节。", bypassEffectEn: "Keeps flat paragraph order without chapter splits.",
                    systemImage: "list.bullet.indent",
                    category: .tool,
                    isOptional: options.outputFormat == .epub,
                    engineLabel: options.outputFormat == .epub
                        ? L10n.t("印刷目录 · PDF 书签", "Contents · Bookmarks", activeLang)
                        : L10n.t("图注绑定", "Captions", activeLang),
                    isReady: true,
                    isEnabled: options.outputFormat == .epub ? options.epubAutoDetectChapters : true,
                    currentSettings: [
                        PipelineSettingSummary(labelZh: "目录来源", labelEn: "TOC source", value: options.epubAutoDetectChapters ? L10n.t("印刷目录 · 书签", "Contents · Bookmarks", activeLang) : L10n.t("关闭", "Off", activeLang)),
                        PipelineSettingSummary(labelZh: "图注绑定", labelEn: "Captions", value: L10n.t("空间邻近绑定", "Spatial bind", activeLang)),
                    ]
                ),
                polishNode,
                translateNode,
                exportNode,
            ]
            return PipelineBlueprint(
                kind: .documentConvert,
                titleZh: "PDF 文档转换流水线",
                titleEn: "PDF conversion pipeline",
                input: PipelineEndpointDescriptor(
                    titleZh: "PDF 文档", titleEn: "PDF",
                    subtitleZh: "原生 / 扫描件", subtitleEn: "Native / Scanned",
                    systemImage: "doc.viewfinder",
                    acceptsFileDrop: true
                ),
                nodes: pdfNodes,
                output: PipelineEndpointDescriptor(
                    titleZh: "目标文档", titleEn: "Result",
                    subtitleZh: options.outputFormat.shortBadge, subtitleEn: options.outputFormat.shortBadge,
                    systemImage: "doc.checkmark",
                    acceptsFileDrop: false
                )
            )
        }

        if sourceKind == .plainText {
            let txtNodes: [PipelineNodeSpec] = [
                PipelineNodeSpec(
                    id: .docParse,
                    titleZh: "编码侦测", titleEn: "Detect Encoding",
                    summaryZh: "识别 UTF-8、GB18030、Big5 等", summaryEn: "Detect UTF-8, GB18030, Big5 & more",
                    detailZh: "自动识别中文与日文历史文本编码，避免乱码并统一换行符。",
                    detailEn: "Detects legacy CJK encodings automatically to avoid garbled characters.",
                    bypassEffectZh: "核心步骤，无法跳过。", bypassEffectEn: "Core step; cannot be skipped.",
                    systemImage: "textformat.abc",
                    category: .tool,
                    isOptional: false,
                    engineLabel: "UTF-8 / GB18030 / Big5",
                    isReady: true,
                    isEnabled: true,
                    currentSettings: [
                        PipelineSettingSummary(labelZh: "编码检测", labelEn: "Encoding", value: L10n.t("多编码探测", "Multi-encoding", activeLang)),
                    ]
                ),
                PipelineNodeSpec(
                    id: .docClean,
                    titleZh: "断行重组与清洗", titleEn: "Reflow & Clean",
                    summaryZh: "CoreML 合段、压空行与去页眉", summaryEn: "CoreML reflow, blanks & headers",
                    detailZh: "运行自研 LineBreakReflowClassifier (24 KB) 合并硬断行，压缩旧版隔行空行并去除重复页眉。",
                    detailEn: "Runs LineBreakReflowClassifier (24 KB) to merge hard wraps, collapse blanks, and drop headers.",
                    bypassEffectZh: "按原文空行与换行原样分段。", bypassEffectEn: "Preserves original blank lines and breaks.",
                    systemImage: "wand.and.stars",
                    category: coreMLReady ? .model : .tool,
                    isOptional: true,
                    engineLabel: coreMLReady ? L10n.t("自研 CoreML · 词典", "CoreML · Dict", activeLang) : L10n.t("分段重建规则", "Rebuild Rules", activeLang),
                    isReady: true,
                    isEnabled: options.cleanConvertedMarkdown,
                    currentSettings: [
                        PipelineSettingSummary(labelZh: "自研模型", labelEn: "CoreML", value: coreMLReady ? "LineBreak CoreML (24 KB)" : L10n.t("未加载（规则兜底）", "Unavailable (rules)", activeLang), isWarning: !coreMLReady),
                        PipelineSettingSummary(labelZh: "分段方式", labelEn: "Paragraphs", value: options.epubParagraphMode.localizedLabel(activeLang)),
                        PipelineSettingSummary(labelZh: "隔行清洗", labelEn: "Clean blanks", value: options.cleanConvertedMarkdown ? L10n.t("开启", "On", activeLang) : L10n.t("关闭", "Off", activeLang)),
                    ]
                ),
                PipelineNodeSpec(
                    id: .docStructure,
                    titleZh: "多级分章与封面", titleEn: "Chapters & Cover",
                    summaryZh: "切分卷章目录并优化封面尺寸", summaryEn: "Split volume/chapter TOC & cover",
                    detailZh: "支持按卷、章、节规则切分电子书目录，并自动优化封面图片体积。",
                    detailEn: "Splits books into volumes and chapters and optimizes cover art size.",
                    bypassEffectZh: "不分章，作为单一文档导出。", bypassEffectEn: "Exports as a single flat document.",
                    systemImage: "books.vertical",
                    category: .tool,
                    isOptional: options.outputFormat == .epub,
                    engineLabel: L10n.t("多级章节规则", "Chapter Rules", activeLang),
                    isReady: true,
                    isEnabled: options.outputFormat == .epub ? options.epubAutoDetectChapters : true,
                    currentSettings: [
                        PipelineSettingSummary(labelZh: "章节规则", labelEn: "Rule", value: options.epubChapterRule.localizedLabel(activeLang)),
                        PipelineSettingSummary(labelZh: "封面优化", labelEn: "Cover opt", value: options.epubOptimizeCover ? L10n.t("开启", "On", activeLang) : L10n.t("关闭", "Off", activeLang)),
                    ]
                ),
                translateNode,
                exportNode,
            ]
            return PipelineBlueprint(
                kind: .documentConvert,
                titleZh: "纯文本电子书与排版流水线",
                titleEn: "Plain-text structuring pipeline",
                input: PipelineEndpointDescriptor(
                    titleZh: "纯文本 TXT", titleEn: "Plain Text",
                    subtitleZh: "TXT 电子书 / 文稿", subtitleEn: "TXT novels / notes",
                    systemImage: "doc.text",
                    acceptsFileDrop: true
                ),
                nodes: txtNodes,
                output: PipelineEndpointDescriptor(
                    titleZh: "目标文档", titleEn: "Result",
                    subtitleZh: options.outputFormat.shortBadge, subtitleEn: options.outputFormat.shortBadge,
                    systemImage: "doc.checkmark",
                    acceptsFileDrop: false
                )
            )
        }

        let structuredNodes: [PipelineNodeSpec] = [
            PipelineNodeSpec(
                id: .docParse,
                titleZh: "结构与媒体解析", titleEn: "Structure & Media",
                summaryZh: "YAML、Obsidian、脚注与图片本地化", summaryEn: "YAML, wiki images, notes & HTML media",
                detailZh: "读取 Markdown 前置元信息与 Obsidian 图片链接，保留 DOCX 脚注并按需下载网页图片。",
                detailEn: "Parses YAML metadata, Obsidian wiki images, DOCX footnotes, and optional web images.",
                bypassEffectZh: "核心步骤，无法跳过。", bypassEffectEn: "Core step; cannot be skipped.",
                systemImage: "doc.text.magnifyingglass",
                category: .tool,
                isOptional: false,
                engineLabel: (options.outputFormat == .epub && options.epubAutoDetectChapters)
                    ? L10n.t("编码探测 · 章节切分", "Decode & Chapters", activeLang)
                    : options.parseFramework.localizedLabel(activeLang),
                isReady: pandocReady || options.parseFramework == .nativeFast,
                isEnabled: true,
                currentSettings: [
                    PipelineSettingSummary(labelZh: "解析框架", labelEn: "Framework", value: options.parseFramework.localizedLabel(activeLang)),
                    PipelineSettingSummary(labelZh: "提取媒体", labelEn: "Extract media", value: options.extractMedia ? L10n.t("开启", "On", activeLang) : L10n.t("关闭", "Off", activeLang)),
                    PipelineSettingSummary(labelZh: "网页正文提取", labelEn: "Main article", value: options.htmlExtractArticle ? L10n.t("开启", "On", activeLang) : L10n.t("关闭", "Off", activeLang)),
                    PipelineSettingSummary(labelZh: "章节切分", labelEn: "Chapters", value: options.epubAutoDetectChapters ? options.epubChapterRule.localizedLabel(activeLang) : L10n.t("关闭", "Off", activeLang)),
                ],
                unavailableReasonZh: (pandocReady || options.parseFramework == .nativeFast) ? nil : L10n.t("未检测到 Pandoc，点击下方「下载安装」可免 Homebrew 获取。", "Pandoc not found; install it directly from the banner below.", .zhHans),
                unavailableReasonEn: (pandocReady || options.parseFramework == .nativeFast) ? nil : "Pandoc not found; install it directly from the banner below."
            ),
            polishNode,
            translateNode,
            exportNode,
        ]

        return PipelineBlueprint(
            kind: .documentConvert,
            titleZh: "文档转换流水线",
            titleEn: "Document conversion pipeline",
            input: PipelineEndpointDescriptor(
                titleZh: "源文档", titleEn: "Source",
                subtitleZh: "MD / DOCX / HTML / EPUB", subtitleEn: "MD / DOCX / HTML",
                systemImage: "doc.badge.plus",
                acceptsFileDrop: true
            ),
            nodes: structuredNodes,
            output: PipelineEndpointDescriptor(
                titleZh: "目标文档", titleEn: "Result",
                subtitleZh: options.outputFormat.shortBadge, subtitleEn: options.outputFormat.shortBadge,
                systemImage: "doc.checkmark",
                acceptsFileDrop: false
            )
        )
    }

    // 4. Media Format Conversion (Full & Lite)
    public static func mediaConvert(
        options: MediaConversionOptions,
        ffmpegReady: Bool,
        hwAccelReady: Bool,
        lang: AppLanguage
    ) -> PipelineBlueprint {
        let trimOn = options.trimStartSeconds != nil || options.trimEndSeconds != nil
        let isAudioOnly = options.container.isAudioOnly
        let isAnimated = options.container.isAnimatedImage
        let isCopy = options.videoEncoder == .streamCopy && !isAudioOnly && !isAnimated

        let bpTitleZh: String
        let bpTitleEn: String
        let transcodeTitleZh: String
        let transcodeTitleEn: String
        let transcodeSummaryZh: String
        let transcodeSummaryEn: String
        let transcodeIcon: String
        let transcodeEngineLabel: String
        let muxTitleZh: String
        let muxTitleEn: String
        let muxSummaryZh: String
        let muxSummaryEn: String

        if isAudioOnly {
            bpTitleZh = L10n.t("音频转码流水线", "Audio conversion pipeline", .zhHans)
            bpTitleEn = "Audio conversion pipeline"
            transcodeTitleZh = L10n.t("音频提取与编码", "Audio Encode", .zhHans)
            transcodeTitleEn = "Audio Encode"
            transcodeSummaryZh = L10n.t("提取音轨并执行降噪/响度与编码", "Extract and encode audio track", .zhHans)
            transcodeSummaryEn = "Extract and encode audio track"
            transcodeIcon = "waveform"
            transcodeEngineLabel = options.audioCodec.localizedLabel(lang)
            muxTitleZh = L10n.t("音频封装", "Audio Package", .zhHans)
            muxTitleEn = "Audio Package"
            muxSummaryZh = L10n.t("写入标签、章节与专辑封面", "Write metadata, chapters & cover art", .zhHans)
            muxSummaryEn = "Write metadata, chapters & cover art"
        } else if isAnimated {
            bpTitleZh = L10n.t("动图生成流水线", "Animated image pipeline", .zhHans)
            bpTitleEn = "Animated image pipeline"
            transcodeTitleZh = L10n.t("调色板与帧率采样", "Palette & Frames", .zhHans)
            transcodeTitleEn = "Palette & Frames"
            transcodeSummaryZh = L10n.t("按目标帧率与分辨率采样优化调色板", "Sample frames and optimize palette", .zhHans)
            transcodeSummaryEn = "Sample frames and optimize palette"
            transcodeIcon = "photo.stack"
            transcodeEngineLabel = options.container == .gif
                ? L10n.t("\(options.gifColors) 色", "\(options.gifColors) colors", lang)
                : "Q\(options.webpQuality)"
            muxTitleZh = L10n.t("动图输出", "Animated Output", .zhHans)
            muxTitleEn = "Animated Output"
            muxSummaryZh = L10n.t("封装循环动图文件", "Write animated image file", .zhHans)
            muxSummaryEn = "Write animated image file"
        } else if isCopy {
            bpTitleZh = L10n.t("无损换壳流水线", "Lossless remux pipeline", .zhHans)
            bpTitleEn = "Lossless remux pipeline"
            transcodeTitleZh = L10n.t("流拷贝（不重编码）", "Stream Copy", .zhHans)
            transcodeTitleEn = "Stream Copy"
            transcodeSummaryZh = L10n.t("无损直拷原始音视频流", "Remux streams without re-encoding", .zhHans)
            transcodeSummaryEn = "Remux streams without re-encoding"
            transcodeIcon = "arrow.left.arrow.right"
            transcodeEngineLabel = L10n.t("无损换壳", "Remux", lang)
            muxTitleZh = L10n.t("重新封装", "Repackage", .zhHans)
            muxTitleEn = "Repackage"
            muxSummaryZh = L10n.t("保留多轨、封面与兼容字幕", "Keep tracks, cover art & subtitles", .zhHans)
            muxSummaryEn = "Keep tracks, cover art & subtitles"
        } else {
            bpTitleZh = L10n.t("视频转码流水线", "Video transcode pipeline", .zhHans)
            bpTitleEn = "Video transcode pipeline"
            transcodeTitleZh = L10n.t("编码转码", "Transcode", .zhHans)
            transcodeTitleEn = "Transcode"
            transcodeSummaryZh = L10n.t("按设定画质与音质重新编码", "Encode with target video & audio", .zhHans)
            transcodeSummaryEn = "Encode with target video & audio"
            transcodeIcon = "cpu"
            if options.qualityMode == .targetSize {
                transcodeEngineLabel = "≤\(Int(options.targetSizeMB))MB"
            } else {
                transcodeEngineLabel = hwAccelReady ? L10n.t("硬件加速", "HW Accel", lang) : "FFmpeg"
            }
            muxTitleZh = L10n.t("封装输出", "Package", .zhHans)
            muxTitleEn = "Package"
            muxSummaryZh = L10n.t("保留多轨、封面与兼容字幕", "Map tracks, cover art & subtitles", .zhHans)
            muxSummaryEn = "Map tracks, cover art & subtitles"
        }

        let nodes: [PipelineNodeSpec] = [
            PipelineNodeSpec(
                id: .mediaProbe,
                titleZh: "媒体探针", titleEn: "Inspect",
                summaryZh: "探测编码、多音轨、字幕与封面", summaryEn: "Probe codecs, tracks, subs & art",
                detailZh: "解析分辨率、帧率、色深、全部音轨、内封字幕、专辑封面与章节信息。",
                detailEn: "Inspects resolution, bit depth, multi-audio tracks, subtitles, cover art, and chapters.",
                bypassEffectZh: "核心步骤，无法跳过。", bypassEffectEn: "Core step; cannot be skipped.",
                systemImage: "info.circle",
                category: .tool,
                isOptional: false,
                engineLabel: "ffprobe",
                isReady: ffmpegReady,
                isEnabled: true,
                currentSettings: [
                    PipelineSettingSummary(labelZh: "探针状态", labelEn: "Probe", value: ffmpegReady ? L10n.t("已就绪", "Ready", lang) : L10n.t("未安装 FFmpeg", "FFmpeg missing", lang), isWarning: !ffmpegReady),
                ],
                unavailableReasonZh: ffmpegReady ? nil : L10n.t("未检测到 FFmpeg/ffprobe，可点击下方「下载安装」免 Homebrew 获取。", "FFmpeg/ffprobe not installed; use direct install below.", .zhHans),
                unavailableReasonEn: ffmpegReady ? nil : "FFmpeg/ffprobe not installed; use direct install below.",
                actionHint: ffmpegReady ? .readOnly : .jumpBelow
            ),
            PipelineNodeSpec(
                id: .mediaTrim,
                titleZh: "区间裁切", titleEn: "Trim",
                summaryZh: "按起止时间截取片段", summaryEn: "Cut by start and end timestamps",
                detailZh: "仅截取指定时间区间内的画面与声音，缩短后续转码耗时。",
                detailEn: "Extracts only the chosen time range before transcoding.",
                bypassEffectZh: "保留完整音视频时长。", bypassEffectEn: "Keeps the full media duration.",
                systemImage: "scissors",
                category: .tool,
                isOptional: true,
                engineLabel: trimOn ? L10n.t("已设区间", "Range set", lang) : L10n.t("未裁切", "Full length", lang),
                isReady: ffmpegReady,
                isEnabled: trimOn,
                currentSettings: [
                    PipelineSettingSummary(
                        labelZh: "区间", labelEn: "Range",
                        value: trimOn
                            ? "\(options.trimStartSeconds.map { MediaProbeInfo.formatDuration($0) } ?? "00:00") → \(options.trimEndSeconds.map { MediaProbeInfo.formatDuration($0) } ?? L10n.t("末尾", "End", lang))"
                            : L10n.t("完整时长", "Full length", lang)
                    ),
                ],
                unavailableReasonZh: ffmpegReady ? nil : L10n.t("需先安装 FFmpeg 后再裁切时长。", "Install FFmpeg before trimming.", .zhHans),
                unavailableReasonEn: ffmpegReady ? nil : "Install FFmpeg before trimming."
            ),
            PipelineNodeSpec(
                id: .mediaTranscode,
                titleZh: transcodeTitleZh, titleEn: transcodeTitleEn,
                summaryZh: transcodeSummaryZh,
                summaryEn: transcodeSummaryEn,
                detailZh: options.voiceDenoise
                    ? L10n.t("执行人声降噪、响度归一化与兼容编码转码（支持按目标体积反推码率）。", "Applies voice denoise, loudness normalization, and container-safe encoding.", .zhHans)
                    : L10n.t("支持硬件加速、按目标体积压缩、竖屏防放大缩放、人声降噪与响度归一化。", "Supports HW acceleration, target-size bitrate, orientation-safe scaling, denoise, and loudnorm.", .zhHans),
                detailEn: options.voiceDenoise
                    ? "Applies voice denoise, loudness normalization, and container-safe encoding."
                    : "Supports HW acceleration, target-size bitrate, orientation-safe scaling, denoise, and loudnorm.",
                bypassEffectZh: "核心步骤，无法跳过。", bypassEffectEn: "Core step; cannot be skipped.",
                systemImage: transcodeIcon,
                category: .tool,
                isOptional: false,
                engineLabel: transcodeEngineLabel,
                isReady: ffmpegReady,
                isEnabled: true,
                currentSettings: {
                    var list: [PipelineSettingSummary] = []
                    if !isAudioOnly && !isAnimated {
                        list.append(PipelineSettingSummary(labelZh: "视频编码", labelEn: "Video", value: options.videoEncoder.localizedLabel(lang)))
                        if options.videoEncoder != .streamCopy {
                            let qVal: String = {
                                switch options.qualityMode {
                                case .crf: return "CRF \(options.crfValue)"
                                case .targetSize: return "≤\(Int(options.targetSizeMB)) MB"
                                case .vbr, .cbr: return String(format: "%.1f Mbps", options.videoBitrateMbps)
                                }
                            }()
                            list.append(PipelineSettingSummary(labelZh: "画质", labelEn: "Quality", value: qVal))
                        }
                    }
                    if isAnimated {
                        list.append(PipelineSettingSummary(labelZh: "帧率", labelEn: "FPS", value: options.frameRate.localizedLabel(lang)))
                        list.append(PipelineSettingSummary(labelZh: "分辨率", labelEn: "Resolution", value: options.resolution.localizedLabel(lang)))
                    }
                    if !options.stripAudio && !isAnimated {
                        list.append(PipelineSettingSummary(labelZh: "音频", labelEn: "Audio", value: options.audioCodec.localizedLabel(lang)))
                    }
                    if options.voiceDenoise || options.loudnessNormalize {
                        list.append(PipelineSettingSummary(
                            labelZh: "声音处理", labelEn: "Audio FX",
                            value: [
                                options.voiceDenoise ? L10n.t("降噪", "Denoise", lang) : nil,
                                options.loudnessNormalize ? L10n.t("响度归一化", "Loudnorm", lang) : nil,
                            ].compactMap { $0 }.joined(separator: " · ")
                        ))
                    }
                    return list
                }(),
                unavailableReasonZh: ffmpegReady ? nil : L10n.t("未检测到 FFmpeg，无法转码。", "FFmpeg is required for transcoding.", .zhHans),
                unavailableReasonEn: ffmpegReady ? nil : "FFmpeg is required for transcoding."
            ),
            PipelineNodeSpec(
                id: .mediaMux,
                titleZh: muxTitleZh, titleEn: muxTitleEn,
                summaryZh: muxSummaryZh, summaryEn: muxSummaryEn,
                detailZh: "按容器规范写入多音轨、章节、专辑封面与兼容字幕，绝不覆盖原文件。",
                detailEn: "Muxes multi-audio, chapters, album art, and compatible subtitles safely.",
                bypassEffectZh: "核心步骤，无法跳过。", bypassEffectEn: "Core step; cannot be skipped.",
                systemImage: "shippingbox",
                category: .output,
                isOptional: false,
                engineLabel: options.container.fileExtension.uppercased(),
                isReady: ffmpegReady,
                isEnabled: true,
                currentSettings: [
                    PipelineSettingSummary(labelZh: "容器格式", labelEn: "Container", value: options.container.localizedLabel(lang)),
                    PipelineSettingSummary(labelZh: "并发数", labelEn: "Parallel", value: "\(options.maxConcurrency)"),
                    PipelineSettingSummary(labelZh: "目录", labelEn: "Folder", value: options.outputDirectory.isEmpty ? L10n.t("源文件旁", "Source folder", lang) : URL(fileURLWithPath: options.outputDirectory).lastPathComponent),
                ],
                unavailableReasonZh: ffmpegReady ? nil : L10n.t("未检测到 FFmpeg，无法封装输出。", "FFmpeg is required for packaging.", .zhHans),
                unavailableReasonEn: ffmpegReady ? nil : "FFmpeg is required for packaging."
            ),
        ]

        return PipelineBlueprint(
            kind: .mediaConvert,
            titleZh: bpTitleZh,
            titleEn: bpTitleEn,
            input: PipelineEndpointDescriptor(
                titleZh: "源文件", titleEn: "Media",
                subtitleZh: "MP4 / MOV / WAV", subtitleEn: "MP4 / MOV / WAV",
                systemImage: "film.stack",
                acceptsFileDrop: true
            ),
            nodes: nodes,
            output: PipelineEndpointDescriptor(
                titleZh: "转码成品", titleEn: "Output",
                subtitleZh: options.container.fileExtension.uppercased(), subtitleEn: options.container.fileExtension.uppercased(),
                systemImage: "checkmark.seal",
                acceptsFileDrop: false
            )
        )
    }

    // 5. Screenshot OCR (Full: 4 nodes incl. local refine; Lite: 3 nodes)
    public static func screenshotOCR(
        settings: AppSettings,
        isLite: Bool,
        mlxReady: Bool,
        lang: AppLanguage? = nil
    ) -> PipelineBlueprint {
        let activeLang = lang ?? settings.appLanguage
        var nodes: [PipelineNodeSpec] = [
            PipelineNodeSpec(
                id: .shotFreeze,
                titleZh: "定格屏幕", titleEn: "Freeze Screen",
                summaryZh: "留住弹出菜单与悬停提示", summaryEn: "Keep menus & tooltips visible",
                detailZh: "按下快捷键瞬间先抓取当前画面定格，避免点击时下拉菜单或气泡收起。",
                detailEn: "Captures the frame instantly so open menus and popovers stay frozen while selecting.",
                bypassEffectZh: "直接拉起实时框选截屏。", bypassEffectEn: "Uses live interactive region capture.",
                systemImage: "snowflake",
                category: .tool,
                isOptional: true,
                engineLabel: "ScreenCaptureKit",
                isReady: true,
                isEnabled: settings.freezeScreenOnCapture,
                currentSettings: [
                    PipelineSettingSummary(labelZh: "定格屏幕", labelEn: "Freeze", value: settings.freezeScreenOnCapture ? L10n.t("开启", "On", activeLang) : L10n.t("关闭", "Off", activeLang)),
                ],
                actionHint: .openSettings
            ),
            PipelineNodeSpec(
                id: .shotVision,
                titleZh: "系统快速识字", titleEn: "Built-in OCR",
                summaryZh: "立即提取文字并写入剪贴板", summaryEn: "Read text fast and copy",
                detailZh: "调用 macOS 原生识别框架在本地快速读出截图文字，结果先复制到剪贴板。",
                detailEn: "Uses macOS Vision to extract text locally and copy it right away.",
                bypassEffectZh: "核心步骤，无法跳过。", bypassEffectEn: "Core step; cannot be skipped.",
                systemImage: "eye",
                category: .model,
                isOptional: false,
                engineLabel: "Apple Vision",
                isReady: true,
                isEnabled: true,
                currentSettings: [
                    PipelineSettingSummary(labelZh: "识别级别", labelEn: "Level", value: settings.visionRecognitionLevel.localizedTitle(activeLang)),
                    PipelineSettingSummary(labelZh: "语言纠错", labelEn: "Correction", value: settings.visionUsesLanguageCorrection ? L10n.t("开启", "On", activeLang) : L10n.t("关闭", "Off", activeLang)),
                ],
                actionHint: .openSettings
            ),
        ]

        if !isLite {
            nodes.append(
                PipelineNodeSpec(
                    id: .shotFineMLX,
                    titleZh: "本地精细重识", titleEn: "Fine Refine",
                    summaryZh: "复杂表格公式二次精读", summaryEn: "Re-read tables & formulas",
                    detailZh: "当截图包含表格、公式或竖排混排时，自动升级本地大模型重写并更新剪贴板。",
                    detailEn: "Automatically upgrades complex layouts, tables, or math to the local fine OCR model.",
                    bypassEffectZh: "只使用系统快速识别结果。", bypassEffectEn: "Uses only built-in Vision OCR output.",
                    systemImage: "sparkles.rectangle.stack",
                    category: .model,
                    modelRole: .fineOCR,
                    isOptional: true,
                    engineLabel: modelName(for: .fineOCR, modelID: settings.selectedVLMModel, lang: activeLang),
                    isReady: mlxReady,
                    isEnabled: settings.routingMode != .visionOnly,
                    currentSettings: [
                        PipelineSettingSummary(labelZh: "路由模式", labelEn: "Routing", value: settings.routingMode.localizedDisplayName(activeLang)),
                        PipelineSettingSummary(labelZh: "精细模型", labelEn: "Model", value: modelName(for: .fineOCR, modelID: settings.selectedVLMModel, lang: activeLang), isWarning: !mlxReady),
                    ],
                    unavailableReasonZh: mlxReady ? nil : L10n.t("本地 MLX 运行环境未就绪。", "Local MLX runtime is not ready.", .zhHans),
                    unavailableReasonEn: mlxReady ? nil : "Local MLX runtime is not ready.",
                    actionHint: .openSettings
                )
            )
        }

        nodes.append(
            PipelineNodeSpec(
                id: .shotTranslate,
                titleZh: "即时翻译", titleEn: "Translate",
                summaryZh: "在悬浮窗和弹窗显示译文", summaryEn: "Show translation in HUD & popover",
                detailZh: "识别完成后同步翻译为目标语言，可选将译文直接写入剪贴板。",
                detailEn: "Translates recognized text into your target language and optionally copies it.",
                bypassEffectZh: "识别后仅保留原文。", bypassEffectEn: "Keeps recognized source text only.",
                systemImage: "character.bubble",
                category: .model,
                modelRole: isLite ? nil : .translateLocal,
                isOptional: true,
                engineLabel: settings.translationEngine.localizedShortLabel(activeLang),
                isReady: true,
                isEnabled: settings.autoTranslateScreenshot,
                currentSettings: [
                    PipelineSettingSummary(labelZh: "自动翻译", labelEn: "Auto", value: settings.autoTranslateScreenshot ? L10n.t("开启", "On", activeLang) : L10n.t("关闭", "Off", activeLang)),
                    PipelineSettingSummary(labelZh: "引擎 / 目标", labelEn: "Engine", value: "\(settings.translationEngine.localizedShortLabel(activeLang)) · \(settings.translationTargetLang.displayName)"),
                    PipelineSettingSummary(labelZh: "剪贴板写译文", labelEn: "Copy tr", value: settings.copyTranslationToClipboard ? L10n.t("是", "Yes", activeLang) : L10n.t("否", "No", activeLang)),
                ],
                actionHint: .openSettings
            )
        )

        return PipelineBlueprint(
            kind: .screenshotOCR,
            titleZh: "截屏识别流水线",
            titleEn: "Screenshot OCR pipeline",
            input: PipelineEndpointDescriptor(
                titleZh: "屏幕 / 图片", titleEn: "Capture / Img",
                subtitleZh: "截屏或拖入图片", subtitleEn: "Capture or drop",
                systemImage: "viewfinder",
                acceptsFileDrop: true
            ),
            nodes: nodes,
            output: PipelineEndpointDescriptor(
                titleZh: "剪贴板", titleEn: "Clipboard",
                subtitleZh: "原文 / 译文", subtitleEn: "Text / Tr",
                systemImage: "doc.on.clipboard",
                acceptsFileDrop: false
            )
        )
    }

    // 6. Lexicon 6-Layer Architecture Pipeline
    public static func lexiconLayers(
        sessionTermCount: Int,
        learnedCount: Int,
        pinnedCount: Int,
        domainCount: Int,
        budgetUsed: Int,
        budgetLimit: Int,
        postCorrectEnabled: Bool,
        lang: AppLanguage
    ) -> PipelineBlueprint {
        let nodes: [PipelineNodeSpec] = [
            PipelineNodeSpec(
                id: .lexSessionTerms,
                titleZh: "这次用的词", titleEn: "Session Terms",
                summaryZh: "临时输入的人名与项目缩写", summaryEn: "Ad-hoc names & acronyms",
                detailZh: "当前任务专属词汇，拥有最高优先级，最先进入识别与翻译提示。",
                detailEn: "Highest-priority terms entered for this specific video, meeting, or document.",
                bypassEffectZh: "本层为空时自动跳过。", bypassEffectEn: "Skipped automatically when empty.",
                systemImage: "text.badge.star",
                category: .lexicon,
                isOptional: true,
                engineLabel: L10n.t("\(sessionTermCount) 词", "\(sessionTermCount) terms", lang),
                isReady: true,
                isEnabled: sessionTermCount > 0,
                actionHint: .jumpBelow,
                canDirectToggle: false
            ),
            PipelineNodeSpec(
                id: .lexLearned,
                titleZh: "个人纠错记忆", titleEn: "Learned Fixes",
                summaryZh: "记住你在校对里改过的词", summaryEn: "Past proofreading corrections",
                detailZh: "每次在字幕校对中修改过的错字都会记在本层，下次自动优先纠正。",
                detailEn: "Automatically records mistakes you corrected while proofreading.",
                bypassEffectZh: "不应用历史个人纠错记录。", bypassEffectEn: "Skips remembered personal edits.",
                systemImage: "brain.head.profile",
                category: .lexicon,
                isOptional: true,
                engineLabel: L10n.t("\(learnedCount) 条", "\(learnedCount) items", lang),
                isReady: true,
                isEnabled: learnedCount > 0,
                actionHint: .jumpBelow,
                canDirectToggle: false
            ),
            PipelineNodeSpec(
                id: .lexPinned,
                titleZh: "置顶常用词", titleEn: "Pinned Terms",
                summaryZh: "固定排在前排的核心专名", summaryEn: "Always-prioritized core names",
                detailZh: "被你置顶的高频词汇不受领域词挤占，长期稳居提示前排。",
                detailEn: "Pinned vocabulary stays near the front of every model prompt.",
                bypassEffectZh: "不保留额外置顶优先权。", bypassEffectEn: "No extra pinning priority.",
                systemImage: "pin",
                category: .lexicon,
                isOptional: true,
                engineLabel: L10n.t("\(pinnedCount) 词", "\(pinnedCount) terms", lang),
                isReady: true,
                isEnabled: pinnedCount > 0,
                actionHint: .jumpBelow,
                canDirectToggle: false
            ),
            PipelineNodeSpec(
                id: .lexDomainPacks,
                titleZh: "领域词库", titleEn: "Domain Packs",
                summaryZh: "已勾选的开源或自建词树", summaryEn: "Checked domain lexicon folders",
                detailZh: "按行业和子文件夹组织的术语集合，按相关度补足剩余提示名额。",
                detailEn: "Hierarchical industry glossaries that fill remaining prompt space.",
                bypassEffectZh: "仅使用个人词，不读取领域包。", bypassEffectEn: "Uses personal terms without domain packs.",
                systemImage: "books.vertical",
                category: .lexicon,
                isOptional: true,
                engineLabel: L10n.t("\(domainCount) 词", "\(domainCount) terms", lang),
                isReady: true,
                isEnabled: domainCount > 0,
                actionHint: .jumpBelow,
                canDirectToggle: false
            ),
            PipelineNodeSpec(
                id: .lexBudgetGate,
                titleZh: "提示名额闸门", titleEn: "Prompt Budget",
                summaryZh: "按上限分流前排与后纠错", summaryEn: "Split front prompt & post pool",
                detailZh: "模型提示长度有限：装得下的放前面引导识别，装不下的自动转入后置纠错池。",
                detailEn: "Fits the top-priority words inside the prompt limit and sends the rest to post-correction.",
                bypassEffectZh: "核心机制，无法跳过。", bypassEffectEn: "Core mechanism; cannot be skipped.",
                systemImage: "gauge.with.needle",
                category: .tool,
                isOptional: false,
                engineLabel: "\(budgetUsed) / \(budgetLimit)",
                isReady: true,
                isEnabled: true,
                currentSettings: [
                    PipelineSettingSummary(labelZh: "提示配额", labelEn: "Budget", value: "\(budgetUsed) / \(budgetLimit)"),
                ],
                actionHint: .readOnly,
                canDirectToggle: false
            ),
            PipelineNodeSpec(
                id: .lexPostCorrect,
                titleZh: "后置纠错池", titleEn: "Post Correct",
                summaryZh: "识别后再修正同音与形近词", summaryEn: "Fix look-alike & sound-alike errors",
                detailZh: "即使词量超过提示上限，也会在识别完成后兜底修正读音和字形相近的错写。",
                detailEn: "Catches overflow terms after recognition via phonetic and spelling similarity.",
                bypassEffectZh: "超出提示名额的词不再生效。", bypassEffectEn: "Overflow terms won't be corrected after recognition.",
                systemImage: "wand.and.stars",
                category: .lexicon,
                isOptional: true,
                engineLabel: L10n.t("音近 / 形近", "Phonetic / Edit", lang),
                isReady: true,
                isEnabled: postCorrectEnabled,
                currentSettings: [
                    PipelineSettingSummary(labelZh: "自动纠错", labelEn: "Status", value: postCorrectEnabled ? L10n.t("开启", "On", lang) : L10n.t("关闭", "Off", lang)),
                ],
                actionHint: .jumpBelow,
                canDirectToggle: true
            ),
        ]

        return PipelineBlueprint(
            kind: .lexiconLayers,
            titleZh: "领域词库六层管道",
            titleEn: "Lexicon 6-layer pipeline",
            input: PipelineEndpointDescriptor(
                titleZh: "词库来源", titleEn: "Sources",
                subtitleZh: "词包与手输", subtitleEn: "Packs & notes",
                systemImage: "tray.full",
                acceptsFileDrop: false
            ),
            nodes: nodes,
            output: PipelineEndpointDescriptor(
                titleZh: "各引擎共用", titleEn: "All Engines",
                subtitleZh: "字幕 / 识字 / 翻译", subtitleEn: "Sub / OCR / Tr",
                systemImage: "arrow.triangle.branch",
                acceptsFileDrop: false
            )
        )
    }
}
