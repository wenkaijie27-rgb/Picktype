import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Collapsible, interactive factory-line strip rendered at the top of each workbench (Full & Lite shared).
/// Hover shows a read-only summary of live settings; click jumps to and highlights the real setting below
/// (or in Settings); toggling an unavailable/locked step always gives visible feedback with a fix action.
public struct InteractivePipelineView: View {
    public let blueprint: PipelineBlueprint
    public let snapshot: PipelineRunSnapshot
    @Bindable public var uiState: PipelineStripUIState
    public let lang: AppLanguage
    public let hoverStyle: ButtonHoverStyle
    public let onToggleNode: ((PipelineStageID, Bool) -> PipelineToggleResult)?
    public let onSelectNode: ((PipelineNodeSpec) -> Void)?
    public let onNoticeAction: ((String) -> Void)?
    public let onDropInputURLs: (([URL]) -> Void)?
    public let onPickInput: (() -> Void)?
    public let onRun: (() -> Void)?
    public let onStop: (() -> Void)?
    public let onOpenOutput: (() -> Void)?

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(
        blueprint: PipelineBlueprint,
        snapshot: PipelineRunSnapshot,
        uiState: PipelineStripUIState,
        lang: AppLanguage,
        hoverStyle: ButtonHoverStyle = .appleTVParallax,
        onToggleNode: ((PipelineStageID, Bool) -> PipelineToggleResult)? = nil,
        onSelectNode: ((PipelineNodeSpec) -> Void)? = nil,
        onNoticeAction: ((String) -> Void)? = nil,
        onDropInputURLs: (([URL]) -> Void)? = nil,
        onPickInput: (() -> Void)? = nil,
        onRun: (() -> Void)? = nil,
        onStop: (() -> Void)? = nil,
        onOpenOutput: (() -> Void)? = nil
    ) {
        self.blueprint = blueprint
        self.snapshot = snapshot
        self.uiState = uiState
        self.lang = lang
        self.hoverStyle = hoverStyle
        self.onToggleNode = onToggleNode
        self.onSelectNode = onSelectNode
        self.onNoticeAction = onNoticeAction
        self.onDropInputURLs = onDropInputURLs
        self.onPickInput = onPickInput
        self.onRun = onRun
        self.onStop = onStop
        self.onOpenOutput = onOpenOutput
    }

    private func t(_ zh: String, _ en: String) -> String { L10n.t(zh, en, lang) }

    public var body: some View {
        let effectiveHover: ButtonHoverStyle = (reduceMotion && hoverStyle == .appleTVParallax) ? .glassHighlight : hoverStyle
        let metrics = PipelineTrackLayoutMetrics(nodes: blueprint.nodes, expanded: uiState.isExpandedDetail)

        VStack(alignment: .leading, spacing: 0) {
            headerRow
                .padding(.horizontal, DS.Space.m)
                .padding(.vertical, DS.Space.s)

            if !uiState.isCollapsed {
                Divider()
                    .opacity(0.28)

                ScrollView(.horizontal, showsIndicators: true) {
                    trackContent(metrics: metrics, hoverStyle: effectiveHover)
                }
                .macOSScrollGutter(leading: 12, trailing: 12, top: 4, bottom: 8, indicatorTrailing: 4, indicatorVertical: 4)

                if let noticeMsg = uiState.lockNoticeMessage {
                    noticeBanner(message: noticeMsg)
                        .padding(.horizontal, DS.Space.m)
                        .padding(.bottom, DS.Space.s)
                }

                if uiState.isExpandedDetail && !blueprint.bypassedNodes.isEmpty {
                    bypassedRecoveryBar
                        .padding(.horizontal, DS.Space.m)
                        .padding(.bottom, DS.Space.s)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface(cornerRadius: DS.Radius.large)
        .onAppear {
            uiState.parallaxStore.hoverStyle = effectiveHover
        }
        .onChange(of: effectiveHover) { _, newValue in
            uiState.parallaxStore.hoverStyle = newValue
        }
    }

    // MARK: - Notice Banner

    private func noticeBanner(message: String) -> some View {
        HStack(spacing: DS.Space.s) {
            StatusLine(message, kind: uiState.lockNoticeIsWarning ? .warning : .info)
            Spacer(minLength: DS.Space.s)
            if let actionLabel = uiState.lockNoticeActionLabel,
               let actionID = uiState.lockNoticeActionID,
               let onNoticeAction {
                Button(actionLabel) {
                    uiState.clearNotice()
                    onNoticeAction(actionID)
                }
                .controlSize(.small)
                .buttonStyle(.borderedProminent)
            }
            Button {
                uiState.clearNotice()
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help(t("关闭提示", "Dismiss"))
        }
        .padding(.horizontal, DS.Space.s)
        .padding(.vertical, DS.Space.xs)
        .background(
            (uiState.lockNoticeIsWarning ? Color.orange : Color.accentColor).opacity(0.09),
            in: RoundedRectangle(cornerRadius: DS.Radius.small, style: .continuous)
        )
    }

    // MARK: - Toggle Result Dispatch

    private func applyToggle(node: PipelineNodeSpec, enabled: Bool) {
        guard let onToggleNode else {
            uiState.triggerBlockedShake(
                node.id,
                message: t("此步骤暂不支持在此切换，请点击查看设置", "This step cannot be toggled here; click to inspect settings")
            )
            return
        }
        uiState.clearHover()
        let result = onToggleNode(node.id, enabled)
        switch result {
        case .applied(let notice):
            if let notice, !notice.isEmpty {
                uiState.showNotice(notice, isWarning: false, durationSeconds: 3.0)
            }
        case .blocked(let reason, let actionLabel, let actionID):
            uiState.triggerBlockedShake(node.id, message: reason, actionLabel: actionLabel, actionID: actionID)
        }
    }

    // MARK: - Header Row

    private var headerRow: some View {
        HStack(spacing: DS.Space.s) {
            Button {
                withAnimation(DS.Motion.resolve(DS.Motion.disclosure, reduceMotion: reduceMotion)) {
                    uiState.isCollapsed.toggle()
                }
            } label: {
                HStack(spacing: DS.Space.s) {
                    Image(systemName: uiState.isCollapsed ? "chevron.right" : "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 12)
                    Image(systemName: blueprint.kind.systemImage)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tint)
                    Text(blueprint.localizedTitle(lang))
                        .font(.callout.weight(.semibold))
                        .lineLimit(1)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            statusBadge

            if !blueprint.bypassedNodes.isEmpty {
                TagLabel(
                    t("已跳过 \(blueprint.bypassedNodes.count)", "\(blueprint.bypassedNodes.count) skipped"),
                    color: .secondary
                )
            }

            Spacer(minLength: DS.Space.s)

            if snapshot.isRunning, let onStop {
                Button {
                    onStop()
                } label: {
                    Label(t("停止", "Stop"), systemImage: "stop.fill")
                        .font(.caption.weight(.semibold))
                }
                .controlSize(.small)
                .buttonStyle(.bordered)
            } else if let onRun {
                Button {
                    onRun()
                } label: {
                    Label(t("运行", "Run"), systemImage: "play.fill")
                        .font(.caption.weight(.semibold))
                }
                .controlSize(.small)
                .buttonStyle(.borderedProminent)
            }

            if !uiState.isCollapsed {
                Button {
                    withAnimation(DS.Motion.resolve(DS.Motion.disclosure, reduceMotion: reduceMotion)) {
                        uiState.isExpandedDetail.toggle()
                    }
                } label: {
                    Image(systemName: uiState.isExpandedDetail ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: DS.Radius.small, style: .continuous))
                }
                .buttonStyle(.plain)
                .help(uiState.isExpandedDetail ? t("切回精简视图", "Compact view") : t("展开详情视图", "Expanded view"))
            }
        }
    }

    @ViewBuilder
    private var statusBadge: some View {
        if snapshot.isRunning {
            let pct = Int((min(1.0, max(0.0, snapshot.overallProgress)) * 100).rounded())
            HStack(spacing: DS.Space.xs) {
                Image(systemName: "circle.fill")
                    .font(.system(size: 6))
                    .foregroundStyle(Color.accentColor)
                    .symbolEffect(.pulse, isActive: !reduceMotion)
                Text(t("运行中 · \(pct)%", "Running · \(pct)%"))
                    .font(.caption2.weight(.semibold))
                    .numericMetricText()
            }
            .padding(.horizontal, DS.Space.s)
            .padding(.vertical, DS.Space.xs)
            .background(Color.accentColor.opacity(0.16), in: Capsule())
        } else if snapshot.outputCount > 0 && snapshot.overallProgress >= 1.0 {
            TagLabel(t("已完成", "Done"), color: .green)
        } else {
            let enabled = blueprint.activeNodes.count
            let total = blueprint.nodes.count
            Text(t("\(enabled)/\(total) 启用", "\(enabled)/\(total) active"))
                .font(.caption2.weight(.medium))
                .numericMetricText()
                .foregroundStyle(.secondary)
                .padding(.horizontal, DS.Space.s)
                .padding(.vertical, DS.Space.xs)
                .background(Color.primary.opacity(0.06), in: Capsule())
        }
    }

    // MARK: - Conveyor Track

    private func trackContent(metrics: PipelineTrackLayoutMetrics, hoverStyle: ButtonHoverStyle) -> some View {
        let dropZoneExtra: CGFloat = 20
        let totalHeight = metrics.trackHeight + dropZoneExtra

        return ZStack(alignment: .topLeading) {
            PipelineConveyorCanvas(
                blueprint: blueprint,
                snapshot: snapshot,
                metrics: metrics,
                reduceMotion: reduceMotion,
                isDark: colorScheme == .dark
            )
            .frame(width: metrics.totalWidth, height: metrics.trackHeight)
            .allowsHitTesting(false)

            // Input endpoint
            endpointCard(
                descriptor: blueprint.input,
                isInput: true,
                count: snapshot.inputCount,
                frame: metrics.inputFrame,
                metrics: metrics
            )
            .position(x: metrics.inputFrame.midX, y: metrics.railCenterY)

            // Station nodes & bypassed placeholders
            ForEach(Array(blueprint.nodes.enumerated()), id: \.element.id) { idx, node in
                let slot = metrics.nodeFrames[idx]
                if node.isEnabled {
                    PipelineModuleCard(
                        node: node,
                        status: snapshot.status(for: node),
                        slot: slot,
                        metrics: metrics,
                        expanded: uiState.isExpandedDetail,
                        uiState: uiState,
                        lang: lang,
                        hoverStyle: hoverStyle,
                        isPipelineRunning: snapshot.isRunning,
                        onToggle: { enabled in applyToggle(node: node, enabled: enabled) },
                        onSelect: {
                            uiState.clearHover()
                            onSelectNode?(node)
                        }
                    )
                    .position(x: slot.midX, y: metrics.railCenterY)
                    .transition(.scale(scale: 0.90).combined(with: .opacity))
                } else {
                    PipelineBypassedPlaceholder(
                        node: node,
                        status: snapshot.status(for: node),
                        slot: slot,
                        metrics: metrics,
                        uiState: uiState,
                        lang: lang,
                        isPipelineRunning: snapshot.isRunning,
                        onRestore: {
                            applyToggle(node: node, enabled: true)
                        },
                        onSelect: {
                            uiState.clearHover()
                            onSelectNode?(node)
                        }
                    )
                    .position(x: slot.midX, y: metrics.railCenterY + (metrics.cardHeight - metrics.bypassedCardHeight) * 0.25)
                    .transition(.scale(scale: 0.92).combined(with: .opacity))
                }
            }

            // Output endpoint
            endpointCard(
                descriptor: blueprint.output,
                isInput: false,
                count: snapshot.outputCount,
                frame: metrics.outputFrame,
                metrics: metrics
            )
            .position(x: metrics.outputFrame.midX, y: metrics.railCenterY)
        }
        .frame(width: metrics.totalWidth, height: totalHeight, alignment: .topLeading)
        .animation(DS.Motion.resolve(DS.Motion.disclosure, reduceMotion: reduceMotion), value: blueprint.nodes.map(\.isEnabled))
    }

    private func endpointCard(
        descriptor: PipelineEndpointDescriptor,
        isInput: Bool,
        count: Int,
        frame: PipelineTrackLayoutMetrics.SlotFrame,
        metrics: PipelineTrackLayoutMetrics
    ) -> some View {
        let isTargeted = isInput && uiState.isInputDropTargeted
        let isDoneOutput = !isInput && snapshot.outputCount > 0 && !snapshot.isRunning
        let shape = RoundedRectangle(cornerRadius: DS.Radius.medium, style: .continuous)

        let cardBody = VStack(spacing: DS.Space.xs) {
            HStack(spacing: DS.Space.xs) {
                Image(systemName: descriptor.systemImage)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(isDoneOutput ? Color.green : (isTargeted ? Color.accentColor : Color.secondary))
                if count > 0 {
                    Text("\(count)")
                        .font(.caption2.weight(.bold))
                        .numericMetricText()
                        .padding(.horizontal, 4)
                        .background((isDoneOutput ? Color.green : Color.accentColor).opacity(0.20), in: Capsule())
                }
            }
            Text(descriptor.localizedTitle(lang))
                .font(.caption.weight(.semibold))
                .lineLimit(1)
            Text(descriptor.localizedSubtitle(lang))
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, DS.Space.xs)
        .frame(width: frame.width, height: metrics.cardHeight)
        .background(
            isTargeted
                ? Color.accentColor.opacity(0.14)
                : (isDoneOutput ? Color.green.opacity(0.10) : Color.primary.opacity(0.045)),
            in: shape
        )
        .overlay {
            shape.strokeBorder(
                isTargeted
                    ? Color.accentColor
                    : (isDoneOutput ? Color.green.opacity(0.45) : Color.primary.opacity(0.10)),
                style: StrokeStyle(lineWidth: isTargeted ? 1.5 : 1, dash: isInput && descriptor.acceptsFileDrop && count == 0 ? [4, 3] : [])
            )
        }

        return Group {
            if isInput {
                Button {
                    onPickInput?()
                } label: {
                    cardBody
                }
                .buttonStyle(.plain)
                .onDrop(of: [.fileURL], isTargeted: Binding(
                    get: { uiState.isInputDropTargeted },
                    set: { uiState.isInputDropTargeted = $0 }
                )) { providers in
                    guard descriptor.acceptsFileDrop, let onDropInputURLs else { return false }
                    return handleFileDrop(providers: providers, callback: onDropInputURLs)
                }
                .help(descriptor.acceptsFileDrop ? t("点击选择或直接拖入文件", "Click to pick or drop files here") : descriptor.localizedSubtitle(lang))
            } else if let onOpenOutput, snapshot.outputCount > 0 {
                Button {
                    onOpenOutput()
                } label: {
                    cardBody
                }
                .buttonStyle(.plain)
                .help(t("打开输出结果", "Open output"))
            } else {
                cardBody
            }
        }
    }

    private var bypassedRecoveryBar: some View {
        WrappingFlowLayout(horizontalSpacing: DS.Space.s, verticalSpacing: DS.Space.xs) {
            ForEach(blueprint.bypassedNodes) { node in
                Button {
                    applyToggle(node: node, enabled: true)
                } label: {
                    HStack(spacing: DS.Space.xs) {
                        Image(systemName: node.isReady ? "plus.circle.fill" : "exclamationmark.circle.fill")
                            .font(.caption2)
                            .foregroundStyle(node.isReady ? Color.accentColor : Color.orange)
                        Text(t("启用：\(node.localizedTitle(lang))", "Enable: \(node.localizedTitle(lang))"))
                            .font(.caption2.weight(.medium))
                            .lineLimit(1)
                    }
                    .padding(.horizontal, DS.Space.s)
                    .padding(.vertical, DS.Space.xs)
                    .background(Color.primary.opacity(0.05), in: Capsule())
                    .overlay { Capsule().strokeBorder(node.isReady ? Color.primary.opacity(0.10) : Color.orange.opacity(0.45), lineWidth: 1) }
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func handleFileDrop(providers: [NSItemProvider], callback: @escaping ([URL]) -> Void) -> Bool {
        let matching = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !matching.isEmpty else { return false }
        let group = DispatchGroup()
        let collector = DroppedURLCollector()
        for provider in matching {
            group.enter()
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                defer { group.leave() }
                if let url = item as? URL {
                    collector.append(url)
                } else if let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) {
                    collector.append(url)
                }
            }
        }
        group.notify(queue: .main) {
            let urls = collector.allURLs()
            if !urls.isEmpty {
                callback(urls)
            }
        }
        return true
    }
}

private final class DroppedURLCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var urls: [URL] = []

    func append(_ url: URL) {
        lock.lock()
        urls.append(url)
        lock.unlock()
    }

    func allURLs() -> [URL] {
        lock.lock()
        let copy = urls
        lock.unlock()
        return copy
    }
}

// MARK: - 120Hz Conveyor Canvas (0% idle CPU via TimelineView paused)

private struct PipelineConveyorCanvas: View {
    let blueprint: PipelineBlueprint
    let snapshot: PipelineRunSnapshot
    let metrics: PipelineTrackLayoutMetrics
    let reduceMotion: Bool
    let isDark: Bool

    var body: some View {
        TimelineView(.animation(paused: !(snapshot.isRunning && !reduceMotion))) { timeline in
            let time = timeline.date.timeIntervalSinceReferenceDate
            Canvas { context, _ in
                let y = metrics.railCenterY
                let activeIdx = snapshot.activeStage.flatMap { id in
                    blueprint.nodes.firstIndex(where: { $0.id == id })
                }

                for (segIdx, seg) in metrics.segments.enumerated() {
                    var path = Path()
                    let start = CGPoint(x: seg.fromX, y: y)
                    let end = CGPoint(x: seg.toX, y: y)
                    let control = CGPoint(x: (seg.fromX + seg.toX) * 0.5, y: y - metrics.bypassArcLift)

                    path.move(to: start)
                    if seg.isBypassArc {
                        path.addQuadCurve(to: end, control: control)
                    } else {
                        path.addLine(to: end)
                    }

                    let targetIdx = seg.targetStageID.flatMap { id in
                        blueprint.nodes.firstIndex(where: { $0.id == id })
                    }
                    let isCompletedSeg: Bool = {
                        guard let activeIdx else {
                            return snapshot.overallProgress >= 1.0 && !snapshot.isRunning
                        }
                        if let tIdx = targetIdx { return tIdx < activeIdx }
                        return false
                    }()
                    let isActiveSeg: Bool = {
                        guard snapshot.isRunning, let activeIdx else { return false }
                        if let tIdx = targetIdx { return tIdx == activeIdx }
                        return segIdx == metrics.segments.count - 1 && activeIdx == blueprint.nodes.indices.last
                    }()

                    let baseColor: Color = isCompletedSeg
                        ? Color.green.opacity(0.65)
                        : (isActiveSeg ? Color.accentColor.opacity(0.90) : (isDark ? Color.white.opacity(0.22) : Color.black.opacity(0.18)))

                    let strokeStyle = StrokeStyle(
                        lineWidth: isActiveSeg ? 2.2 : 1.5,
                        lineCap: .round,
                        dash: seg.isBypassArc && !isActiveSeg ? [4, 4] : []
                    )
                    context.stroke(path, with: .color(baseColor), style: strokeStyle)

                    // Arrowhead at target edge
                    var arrow = Path()
                    let ax = end.x - 1
                    arrow.move(to: CGPoint(x: ax - 5, y: y - 3.5))
                    arrow.addLine(to: CGPoint(x: ax, y: y))
                    arrow.addLine(to: CGPoint(x: ax - 5, y: y + 3.5))
                    context.stroke(arrow, with: .color(baseColor), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))

                    // Traveling 120Hz pulses only while actively running
                    if snapshot.isRunning && !reduceMotion && (isActiveSeg || isCompletedSeg) {
                        let pulseColor = isActiveSeg ? Color.accentColor : Color.green
                        let speed = isActiveSeg ? 1.15 : 0.65
                        for k in 0..<2 {
                            let phase = (time * speed + Double(k) * 0.5 + Double(segIdx) * 0.13).truncatingRemainder(dividingBy: 1.0)
                            let tVal = CGFloat(phase < 0 ? phase + 1 : phase)
                            let pt = seg.isBypassArc
                                ? quadBezier(p0: start, p1: control, p2: end, t: tVal)
                                : CGPoint(x: start.x + (end.x - start.x) * tVal, y: y)
                            let r: CGFloat = isActiveSeg ? 3.2 : 2.3
                            let glowRect = CGRect(x: pt.x - r * 2, y: pt.y - r * 2, width: r * 4, height: r * 4)
                            context.fill(Path(ellipseIn: glowRect), with: .color(pulseColor.opacity(0.28)))
                            let coreRect = CGRect(x: pt.x - r, y: pt.y - r, width: r * 2, height: r * 2)
                            context.fill(Path(ellipseIn: coreRect), with: .color(pulseColor))
                        }
                    }
                }
            }
        }
    }

    private func quadBezier(p0: CGPoint, p1: CGPoint, p2: CGPoint, t: CGFloat) -> CGPoint {
        let u = 1 - t
        return CGPoint(
            x: u * u * p0.x + 2 * u * t * p1.x + t * t * p2.x,
            y: u * u * p0.y + 2 * u * t * p1.y + t * t * p2.y
        )
    }
}

// MARK: - Non-Transient Hover Popover Bridge (never swallows first clicks!)

private struct PipelineHoverPopoverAnchor<PopoverContent: View>: NSViewRepresentable {
    let isPresented: Bool
    let content: () -> PopoverContent

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        view.wantsLayer = false
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.update(anchor: nsView, isPresented: isPresented, content: content)
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.closeImmediately()
    }

    @MainActor
    final class Coordinator: NSObject {
        private var popover: NSPopover?
        private var hostingController: NSHostingController<PopoverContent>?

        func update(anchor: NSView, isPresented: Bool, content: () -> PopoverContent) {
            if isPresented {
                guard anchor.window != nil else { return }
                if let popover, popover.isShown {
                    hostingController?.rootView = content()
                    return
                }
                let pop = NSPopover()
                pop.behavior = .applicationDefined
                pop.animates = false
                let host = NSHostingController(rootView: content())
                pop.contentViewController = host
                self.popover = pop
                self.hostingController = host
                pop.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
            } else {
                closeImmediately()
            }
        }

        func closeImmediately() {
            guard let pop = popover else { return }
            self.popover = nil
            self.hostingController = nil
            if pop.isShown {
                pop.performClose(nil)
            }
        }
    }
}

// MARK: - Interactive Hover Summary Card (Shared by active & bypassed nodes)

private struct PipelineNodeHoverCard: View {
    let node: PipelineNodeSpec
    let status: PipelineNodeStatus
    let isBypassed: Bool
    let isPipelineRunning: Bool
    @Bindable var uiState: PipelineStripUIState
    let lang: AppLanguage
    let onSelect: (() -> Void)?
    let onToggle: ((Bool) -> Void)?

    private func t(_ zh: String, _ en: String) -> String { L10n.t(zh, en, lang) }

    private var badgeColor: Color {
        if isBypassed { return node.isReady ? .secondary : .orange }
        switch status {
        case .running: return .accentColor
        case .done: return .green
        case .fallback: return .orange
        case .failed: return .red
        default: return node.isReady ? .secondary : .orange
        }
    }

    private var primaryActionTitle: String {
        switch node.actionHint {
        case .jumpBelow: t("前往下方设置", "Jump to Settings")
        case .openSettings: t("前往设置…", "Open Settings…")
        case .pickInput: t("选择文件…", "Choose Files…")
        case .readOnly: ""
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            HStack(spacing: DS.Space.s) {
                Image(systemName: node.systemImage)
                    .foregroundStyle(node.isReady ? Color.accentColor : Color.orange)
                Text(node.localizedTitle(lang))
                    .font(.headline)
                Spacer(minLength: DS.Space.s)
                TagLabel(isBypassed ? t("已跳过", "Skipped") : status.localizedBadge(lang), color: badgeColor)
            }

            Text(node.localizedDetail(lang))
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)

            ReadoutPanel {
                ReadoutRow(
                    t("当前引擎", "Engine"),
                    value: node.engineLabel,
                    color: node.isReady ? .primary : .orange
                )
                if case .done(_, let summary) = status, let summary, !summary.isEmpty {
                    ReadoutRow(t("本次结果", "Last run"), value: summary, color: .green)
                }
                ForEach(Array(node.currentSettings.enumerated()), id: \.offset) { _, row in
                    ReadoutRow(
                        row.localizedLabel(lang),
                        value: row.value,
                        color: row.isWarning ? .orange : .primary
                    )
                }
                if let cost = node.costHint {
                    ReadoutRow(t("耗时说明", "Cost"), value: cost)
                }
            }

            if !node.isReady, let reason = node.localizedUnavailableReason(lang) {
                StatusLine(reason, kind: .warning)
            }

            if isBypassed && node.canDirectToggle {
                Text(
                    node.isReady
                        ? t("可在此直接启用，或点击查看相关设置。", "Enable directly here, or open settings.")
                        : t("当前条件未满足，可前往设置补全。", "Requirements not met; open settings to configure.")
                )
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            } else if !isBypassed && node.isOptional && node.canDirectToggle {
                Text(t("跳过后：", "If skipped: ") + node.localizedBypassEffect(lang))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if node.actionHint == .readOnly {
                Text(t("自动运行步骤，无需额外设置", "Runs automatically; no extra settings"))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }

            if node.actionHint != .readOnly || (node.canDirectToggle && !isPipelineRunning) {
                HStack(spacing: DS.Space.s) {
                    if node.actionHint != .readOnly, let onSelect {
                        Button(primaryActionTitle) {
                            uiState.clearHover()
                            onSelect()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                    if node.canDirectToggle && !isPipelineRunning, let onToggle {
                        Button(
                            isBypassed
                                ? (node.isReady ? t("启用此步骤", "Enable Step") : t("查看启用方式", "How to Enable"))
                                : t("跳过此步骤", "Skip Step")
                        ) {
                            uiState.clearHover()
                            onToggle(isBypassed)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.top, DS.Space.xs)
            }
        }
        .padding(DS.Space.m)
        .frame(width: 296, alignment: .leading)
        .onHover { inside in
            uiState.handlePopupHover(node.id, inside: inside)
        }
    }
}

// MARK: - Active Station Card

private struct PipelineModuleCard: View {
    let node: PipelineNodeSpec
    let status: PipelineNodeStatus
    let slot: PipelineTrackLayoutMetrics.SlotFrame
    let metrics: PipelineTrackLayoutMetrics
    let expanded: Bool
    @Bindable var uiState: PipelineStripUIState
    let lang: AppLanguage
    let hoverStyle: ButtonHoverStyle
    let isPipelineRunning: Bool
    let onToggle: (Bool) -> Void
    let onSelect: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private func t(_ zh: String, _ en: String) -> String { L10n.t(zh, en, lang) }

    private var isDraggingThis: Bool { uiState.draggingNodeID == node.id }
    private var currentDragY: CGFloat {
        guard isDraggingThis else { return 0 }
        if node.isOptional {
            return max(-8, uiState.dragOffsetY)
        }
        return min(10, max(-6, uiState.dragOffsetY * 0.18))
    }
    private var willDropOnRelease: Bool {
        isDraggingThis && PipelineStripUIState.shouldDropNode(offsetY: uiState.dragOffsetY, isOptional: node.isOptional)
    }

    private var borderTint: Color {
        if willDropOnRelease { return .orange }
        switch status {
        case .running: return .accentColor
        case .done: return .green
        case .fallback: return .orange
        case .failed: return .red
        default:
            return node.isReady ? Color.primary.opacity(0.12) : .orange.opacity(0.45)
        }
    }

    private var badgeColor: Color {
        switch status {
        case .running: .accentColor
        case .done: .green
        case .fallback: .orange
        case .failed: .red
        default: .secondary
        }
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: DS.Radius.medium, style: .continuous)
        let cardInner = VStack(alignment: .leading, spacing: DS.Space.xs) {
            HStack(spacing: DS.Space.xs) {
                statusLeadingIcon
                Text(node.localizedTitle(lang))
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .layoutPriority(1)
                Spacer(minLength: 18)
            }

            if expanded {
                if case .done(_, let summary) = status, let summary, !summary.isEmpty {
                    Text(summary)
                        .font(.caption2)
                        .foregroundStyle(.green)
                        .lineLimit(1)
                        .truncationMode(.tail)
                } else {
                    Text(node.engineLabel)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }

            HStack(spacing: DS.Space.xs) {
                if case .running(let progress, _) = status, let progress {
                    ProgressView(value: progress)
                        .progressViewStyle(.linear)
                        .tint(Color.accentColor)
                } else {
                    Text(status.localizedBadge(lang))
                        .font(.caption2.weight(.medium))
                        .numericMetricText()
                        .foregroundStyle(badgeColor)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                if !node.isReady {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(.orange)
                }
            }
        }
        .padding(.horizontal, DS.Space.s)
        .padding(.vertical, DS.Space.xs)
        .frame(width: slot.width, height: metrics.cardHeight, alignment: .center)
        .background(
            status.isRunning
                ? Color.accentColor.opacity(0.11)
                : (status.isDone ? Color.green.opacity(0.08) : Color.primary.opacity(0.05)),
            in: shape
        )
        .overlay {
            shape.strokeBorder(borderTint, lineWidth: status.isRunning || willDropOnRelease ? 1.5 : 1)
        }
        .contentShape(shape)

        let surfaceView = Group {
            if hoverStyle != .none && !isDraggingThis {
                AppleTVParallaxSurface(
                    id: "pipeline-node-\(node.id.rawValue)",
                    store: uiState.parallaxStore,
                    maxTiltDegrees: 5.0,
                    maxOffset: 3.5,
                    cornerRadius: DS.Radius.medium,
                    accentGlow: status.isRunning ? .accentColor : borderTint,
                    isEnabled: true
                ) { _, _ in
                    cardInner
                }
                .frame(width: slot.width, height: metrics.cardHeight)
            } else {
                cardInner
            }
        }

        let allowShake = !reduceMotion
        return surfaceView
            .contentShape(shape)
            .onTapGesture {
                if node.actionHint != .readOnly {
                    onSelect()
                }
            }
            // Pin corner action outside the 120Hz parallax surface with a comfortable 22x22pt target.
            .overlay(alignment: .topTrailing) {
                if node.canDirectToggle {
                    Button {
                        if isPipelineRunning {
                            uiState.triggerBlockedShake(
                                node.id,
                                message: t("任务运行中，请先停止后再调整步骤", "Stop the running job before toggling steps")
                            )
                        } else {
                            onToggle(false)
                        }
                    } label: {
                        Image(systemName: "minus.circle")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .frame(width: 22, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(t("跳过此步骤", "Skip this step"))
                } else if !node.isOptional {
                    Button {
                        uiState.triggerMandatoryShake(
                            node.id,
                            message: node.actionHint == .readOnly
                                ? t("自动核心步骤，不可跳过", "Automatic core step cannot be skipped")
                                : t("核心步骤不可跳过，点击卡片可跳转到对应设置", "Core step cannot be skipped; click card to jump to settings")
                        )
                    } label: {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 8))
                            .foregroundStyle(.tertiary)
                            .frame(width: 22, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(t("核心步骤不可跳过", "Core step cannot be skipped"))
                }
            }
            .overlay(alignment: .bottom) {
                if willDropOnRelease {
                    Text(t("松手跳过", "Release to skip"))
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, DS.Space.s)
                        .padding(.vertical, DS.Space.xs)
                        .background(Color.orange, in: Capsule())
                        .foregroundStyle(.black)
                        .offset(y: 20)
                }
            }
            .offset(y: currentDragY)
            .opacity(willDropOnRelease ? 0.55 : 1.0)
            .keyframeAnimator(
                initialValue: 0.0,
                trigger: uiState.shakingNodeID == node.id ? uiState.shakePhase : 0
            ) { view, offsetX in
                view.offset(x: allowShake ? offsetX : 0)
            } keyframes: { _ in
                SpringKeyframe(-6, duration: 0.06)
                SpringKeyframe(6, duration: 0.07)
                SpringKeyframe(-4, duration: 0.06)
                SpringKeyframe(0, duration: 0.08)
            }
            .onHover { inside in
                uiState.handleHover(node.id, inside: inside)
            }
            .gesture(
                DragGesture(minimumDistance: 14)
                    .onChanged { value in
                        guard !isPipelineRunning else { return }
                        if uiState.draggingNodeID == nil {
                            guard node.canDirectToggle || !node.isOptional else { return }
                            guard value.translation.height > 6,
                                  abs(value.translation.height) > abs(value.translation.width) * 1.15 else {
                                return
                            }
                            uiState.clearHover()
                            uiState.draggingNodeID = node.id
                        }
                        if uiState.draggingNodeID == node.id {
                            uiState.dragOffsetY = value.translation.height
                        }
                    }
                    .onEnded { value in
                        guard uiState.draggingNodeID == node.id else { return }
                        let dropY = value.translation.height
                        uiState.draggingNodeID = nil
                        withAnimation(DS.Motion.resolve(DS.Motion.disclosure, reduceMotion: reduceMotion)) {
                            uiState.dragOffsetY = 0
                        }
                        if node.canDirectToggle {
                            if PipelineStripUIState.shouldDropNode(offsetY: dropY, isOptional: true) {
                                onToggle(false)
                            }
                        } else if !node.isOptional && dropY >= 18 {
                            uiState.triggerMandatoryShake(
                                node.id,
                                message: node.actionHint == .readOnly
                                    ? t("自动核心步骤，不可跳过", "Automatic core step cannot be skipped")
                                    : t("核心步骤不可跳过，点击卡片可跳转到对应设置", "Core step cannot be skipped; click card to jump to settings")
                            )
                        }
                    }
            )
            .background {
                PipelineHoverPopoverAnchor(isPresented: uiState.hoveredNodeID == node.id) {
                    PipelineNodeHoverCard(
                        node: node,
                        status: status,
                        isBypassed: false,
                        isPipelineRunning: isPipelineRunning,
                        uiState: uiState,
                        lang: lang,
                        onSelect: node.actionHint == .readOnly ? nil : onSelect,
                        onToggle: node.canDirectToggle ? onToggle : nil
                    )
                }
            }
    }

    @ViewBuilder
    private var statusLeadingIcon: some View {
        switch status {
        case .running:
            Image(systemName: node.systemImage)
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.accentColor)
                .symbolEffect(.pulse, isActive: !reduceMotion)
        case .done:
            Image(systemName: "checkmark.circle.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.green)
        case .fallback:
            Image(systemName: "arrow.uturn.down.circle.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.orange)
        case .failed:
            Image(systemName: "xmark.octagon.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.red)
        default:
            Image(systemName: node.systemImage)
                .font(.caption.weight(.semibold))
                .foregroundStyle(node.isReady ? Color.primary.opacity(0.8) : Color.orange)
        }
    }
}

// MARK: - Bypassed Module Placeholder

private struct PipelineBypassedPlaceholder: View {
    let node: PipelineNodeSpec
    let status: PipelineNodeStatus
    let slot: PipelineTrackLayoutMetrics.SlotFrame
    let metrics: PipelineTrackLayoutMetrics
    @Bindable var uiState: PipelineStripUIState
    let lang: AppLanguage
    let isPipelineRunning: Bool
    let onRestore: () -> Void
    let onSelect: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private func t(_ zh: String, _ en: String) -> String { L10n.t(zh, en, lang) }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: DS.Radius.medium, style: .continuous)
        let allowShake = !reduceMotion

        return Button {
            if !node.canDirectToggle {
                uiState.clearHover()
                onSelect()
            } else if isPipelineRunning {
                uiState.triggerBlockedShake(
                    node.id,
                    message: t("任务运行中，请先停止后再启用此步骤", "Stop the running job before enabling this step")
                )
            } else {
                onRestore()
            }
        } label: {
            VStack(spacing: 0) {
                HStack(spacing: DS.Space.xs) {
                    Image(systemName: node.isReady ? "plus" : "exclamationmark.triangle.fill")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(node.isReady ? Color.secondary : Color.orange)
                }
                Text(node.localizedTitle(lang))
                    .font(.caption2)
                    .foregroundStyle(node.isReady ? Color.secondary : Color.orange)
                    .lineLimit(1)
            }
            .padding(.horizontal, DS.Space.xs)
            .frame(width: slot.width, height: metrics.bypassedCardHeight)
            .background((node.isReady ? Color.primary : Color.orange).opacity(node.isReady ? 0.025 : 0.06), in: shape)
            .overlay {
                shape.strokeBorder(
                    node.isReady ? Color.primary.opacity(0.16) : Color.orange.opacity(0.45),
                    style: StrokeStyle(lineWidth: 1, dash: [3, 3])
                )
            }
        }
        .buttonStyle(.plain)
        .keyframeAnimator(
            initialValue: 0.0,
            trigger: uiState.shakingNodeID == node.id ? uiState.shakePhase : 0
        ) { view, offsetX in
            view.offset(x: allowShake ? offsetX : 0)
        } keyframes: { _ in
            SpringKeyframe(-5, duration: 0.06)
            SpringKeyframe(5, duration: 0.07)
            SpringKeyframe(-3, duration: 0.06)
            SpringKeyframe(0, duration: 0.08)
        }
        .onHover { inside in
            uiState.handleHover(node.id, inside: inside)
        }
        .background {
            PipelineHoverPopoverAnchor(isPresented: uiState.hoveredNodeID == node.id) {
                PipelineNodeHoverCard(
                    node: node,
                    status: status,
                    isBypassed: true,
                    isPipelineRunning: isPipelineRunning,
                    uiState: uiState,
                    lang: lang,
                    onSelect: node.actionHint == .readOnly ? nil : onSelect,
                    onToggle: node.canDirectToggle ? { _ in onRestore() } : nil
                )
            }
        }
    }
}
