import AppKit
import LocalOCRCore
import SwiftUI

/// Dedicated Settings page for choosing which installed model each role actively uses.
/// Downloading, live discovery, and benchmark comparison live in `ModelLibrarySettingsPage`.
struct ModelSelectionSettingsPage: View {
    @Bindable var settings: AppSettings
    let uiState: UIInteractionState
    let noticeCenter: ModelNoticeCenter
    let onSelectionChanged: () -> Void
    let onModelsRootChanged: () -> Void

    private var lang: AppLanguage { settings.appLanguage }
    private func t(_ zh: String, _ en: String) -> String { L10n.t(zh, en, lang) }

    private static let pickerWidth: CGFloat = 290

    var body: some View {
        let offlineRoots = ModelStorageVault.offlineOrBrokenRoots(settings: settings)
        VStack(alignment: .leading, spacing: DS.Space.l) {
            if !offlineRoots.isEmpty {
                offlineStorageBanner(offlineRoots)
            }
            if !noticeCenter.notices.isEmpty {
                noticesCard
            }
            modelStorageVaultCard.searchTarget(t("模型存储库（支持外置硬盘）", "Model Storage Vault"))
            inUseCard.searchTarget(t("正在使用的模型", "Models in use"))
            installedOverviewCard.searchTarget(t("已安装模型概览", "Installed overview"))
        }
    }

    private var modelStorageVaultCard: some View {
        let primaryHealth = ModelStorageVault.inspectHealth(of: settings.modelsDirectoryURL)
        return SettingsCard(
            t("模型存储库（支持外置硬盘）", "Model Storage Vault"),
            subtitle: t("移动文件夹或插拔外置盘自动识别，不重下模型", "Tracks relocated folders and external drives")
        ) {
            VStack(alignment: .leading, spacing: DS.Space.m) {
                HStack(spacing: DS.Space.s) {
                    Text(t("主模型库", "Primary vault")).font(.callout).frame(width: 84, alignment: .leading)
                    Text(settings.modelsDirectoryURL.path)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                    Spacer(minLength: DS.Space.xs)
                    TagLabel(
                        primaryHealth.localizedSummary(lang),
                        color: primaryHealth.isAvailable ? .green : .orange
                    )
                }
                HStack(spacing: DS.Space.s) {
                    Button(t("更改位置…", "Move / Choose…")) {
                        chooseDirectory { path in
                            settings.setPrimaryModelsRoot(URL(fileURLWithPath: path, isDirectory: true))
                            onModelsRootChanged()
                        }
                    }
                    .controlSize(.small)
                    if !settings.primaryModelsRootPath.isEmpty {
                        Button(t("恢复默认", "Use Default")) {
                            settings.setPrimaryModelsRoot(nil)
                            onModelsRootChanged()
                        }
                        .controlSize(.small)
                    }
                    Button(t("添加额外目录…", "Add Extra Folder…")) {
                        chooseDirectory { path in
                            settings.addExtraModelRoot(URL(fileURLWithPath: path, isDirectory: true))
                            onModelsRootChanged()
                        }
                    }
                    .controlSize(.small)
                    Spacer()
                }
                if !settings.extraModelRootPaths.isEmpty {
                    GroupDivider()
                    ForEach(settings.extraModelRootPaths, id: \.self) { extraPath in
                        let health = ModelStorageVault.inspectHealth(of: URL(fileURLWithPath: (extraPath as NSString).expandingTildeInPath, isDirectory: true))
                        HStack(spacing: DS.Space.s) {
                            Text(extraPath)
                                .font(.caption.monospaced())
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer(minLength: DS.Space.xs)
                            TagLabel(health.localizedSummary(lang), color: health.isAvailable ? .green : .orange)
                            Button {
                                settings.removeExtraModelRoot(extraPath)
                                onModelsRootChanged()
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .help(t("移除此搜索目录（不删文件）", "Remove from search list"))
                        }
                    }
                }
            }
        }
    }

    private func chooseDirectory(onPick: (String) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url {
            onPick(url.path)
        }
    }

    private func offlineStorageBanner(_ offline: [ModelRootStatus]) -> some View {
        SettingsCard(t("模型存储库不可用", "Model storage unavailable")) {
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                ForEach(offline) { item in
                    StatusLine(
                        item.health.localizedSummary(lang) + t("（已暂停自动重下）", " (auto re-download paused)"),
                        kind: .warning
                    )
                }
            }
        }
    }

    // MARK: - Fallback notices

    private var noticesCard: some View {
        SettingsCard(t("有模型没能用上", "A model could not be used"), accessory: {
            Button(t("知道了", "Dismiss")) { noticeCenter.clearAll() }
                .controlSize(.small)
        }) {
            VStack(alignment: .leading, spacing: DS.Space.s) {
                ForEach(noticeCenter.notices) { notice in
                    StatusLine(notice.localizedText(lang), kind: .warning)
                }
            }
        }
    }

    // MARK: - Models in use

    private var inUseCard: some View {
        SettingsCard(t("正在使用的模型", "Models in use"), info: t(
            "每一项各管一件事，可以分别更换。换上的模型用不了时，会自动改用上一个版本，再不行就用系统自带的。",
            "Each row does one job and can be changed on its own. If a new model fails, the previous version is used, then the one built into macOS."
        ), accessory: {
            modelFoldersMenu
        }) {
            VStack(alignment: .leading, spacing: DS.Space.m) {
                ForEach(Array(ModelCapability.allCases.enumerated()), id: \.element) { index, capability in
                    if index > 0 { GroupDivider() }
                    Label(capability.localizedTitle(lang), systemImage: capability.systemImage)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    ForEach(capability.roles) { role in
                        roleSelectionRow(role)
                    }
                }
            }
        }
    }

    private func roleSelectionRow(_ role: ModelRole) -> some View {
        let currentID = settings.selectedModelID(for: role)
        let bench: ResolvedModelBenchmark? = currentID.isEmpty ? nil : ModelBenchmarkCatalog.benchmark(
            role: role,
            modelID: currentID,
            displayName: ModelCatalog.entry(id: currentID)?.displayName ?? "",
            in: ModelBenchmarkCatalog.document
        )
        return VStack(alignment: .leading, spacing: DS.Space.xs) {
            SettingsRow(role.localizedTitle(lang), help: usedInLine(role)) {
                if role.isComingSoon {
                    TagLabel(t("即将推出", "Coming soon"))
                } else {
                    HStack(spacing: DS.Space.s) {
                        Picker("", selection: selectionBinding(role)) {
                            ForEach(pickerChoices(for: role), id: \.id) { choice in
                                Text(choice.label).tag(choice.id)
                            }
                        }
                        .labelsHidden()
                        .frame(width: Self.pickerWidth, alignment: .trailing)

                        Button(t("下载…", "Browse…")) {
                            uiState.openModelLibrary(role: role)
                        }
                        .controlSize(.small)
                    }
                }
            }
            if let bench {
                HStack(spacing: DS.Space.s) {
                    TagLabel(bench.badgeText(lang), color: .cyan)
                    if bench.isQuantizedBaseReference {
                        Text(t("基于原版基准", "Base-weight score"))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func usedInLine(_ role: ModelRole) -> String {
        t("用在：", "Used in: ") + role.localizedUsedIn(lang)
    }

    private func selectionBinding(_ role: ModelRole) -> Binding<String> {
        Binding(
            get: { settings.selectedModelID(for: role) },
            set: { newID in
                settings.switchModel(newID, for: role)
                noticeCenter.clear(role: role)
                onSelectionChanged()
            }
        )
    }

    private func pickerChoices(for role: ModelRole) -> [(id: String, label: String)] {
        var rows: [(id: String, label: String)] = []
        var seen = Set<String>()
        func add(_ id: String, _ label: String) {
            let key = id.lowercased()
            guard !seen.contains(key) else { return }
            seen.insert(key)
            rows.append((id, label))
        }
        if let system = ModelCatalog.systemEntry(for: role) {
            add(system.id, system.localizedName(lang))
        }
        let installed = uiState.installedModels.models(for: role)
        for model in installed where model.location != .previousVersion {
            add(model.id, displayName(for: model))
        }
        for model in installed where model.location == .previousVersion {
            add(model.id, t("上一个版本：", "Previous: ") + model.displayName)
        }
        let current = settings.selectedModelID(for: role)
        if !current.isEmpty {
            let name = ModelCatalog.entry(id: current)?.localizedName(lang) ?? URL(fileURLWithPath: current).lastPathComponent
            add(current, name + t("（未安装）", " (not installed)"))
        }
        if role.isOptional {
            add("", role.localizedOffTitle(lang))
        }
        return rows
    }

    private func displayName(for model: DiscoveredModel) -> String {
        let name = ModelCatalog.entry(id: model.id)?.localizedName(lang) ?? model.displayName
        return model.sizeMB > 0 ? "\(name)（\(ModelLibrarySettingsPage.sizeText(model.sizeMB))）" : name
    }

    // MARK: - Installed overview

    private var installedOverviewCard: some View {
        let installed = uiState.installedModels.all
        let current = installed.filter { $0.location != .previousVersion }
        let previous = installed.filter { $0.location == .previousVersion }
        let totalMB = installed.reduce(0) { $0 + $1.sizeMB }

        return SettingsCard(t("已安装模型概览", "Installed overview"), accessory: {
            Button(t("前往模型下载", "Open Model Library")) {
                uiState.selectedSettingsTab = .modelLibrary
            }
            .controlSize(.small)
        }) {
            ReadoutPanel {
                ReadoutRow(t("模型文件夹", "Model folder"), value: settings.modelsDirectoryURL.path, monospaced: true, selectable: true)
                ReadoutRow(t("已占用", "Disk use"), value: previous.isEmpty
                    ? t("\(ModelLibrarySettingsPage.sizeText(totalMB)) · \(current.count) 个模型", "\(ModelLibrarySettingsPage.sizeText(totalMB)) · \(current.count) models")
                    : t("\(ModelLibrarySettingsPage.sizeText(totalMB)) · \(current.count) 个模型，\(previous.count) 个旧版本", "\(ModelLibrarySettingsPage.sizeText(totalMB)) · \(current.count) models, \(previous.count) previous versions"))
            }
        }
    }

    private var modelFoldersMenu: some View {
        Menu {
            Button(t("下载的模型", "Downloaded models")) { openFolder(settings.hubModelsDirectoryURL) }
            Button(t("自己放的模型", "My own models")) { openFolder(settings.customModelsDirectoryURL) }
            Button(t("语音模型", "Speech models")) { openFolder(settings.whisperModelsDirectoryURL) }
            Divider()
            Button(t("模型总文件夹", "All models")) { openFolder(settings.modelsDirectoryURL) }
        } label: {
            Label(t("模型文件夹", "Model folders"), systemImage: "folder")
        }
        .menuStyle(.borderedButton)
        .controlSize(.small)
        .fixedSize()
    }

    private func openFolder(_ url: URL) {
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        NSWorkspace.shared.open(url)
    }
}
