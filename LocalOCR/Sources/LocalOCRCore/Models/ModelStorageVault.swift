import Foundation

public enum ModelStorageHealth: Equatable, Sendable {
    case available(resolvedPath: String, volumeName: String, isExternal: Bool)
    case volumeOffline(expectedPath: String, volumeName: String)
    case danglingSymlink(linkPath: String, targetPath: String)
    case missingDirectory(expectedPath: String)

    public var isAvailable: Bool {
        if case .available = self { return true }
        return false
    }

    public var isOfflineOrBroken: Bool {
        switch self {
        case .volumeOffline, .danglingSymlink:
            return true
        case .available, .missingDirectory:
            return false
        }
    }

    public var offlineVolumeName: String? {
        if case .volumeOffline(_, let name) = self { return name }
        return nil
    }

    public func localizedSummary(_ lang: AppLanguage) -> String {
        switch self {
        case .available(_, let volumeName, let isExternal):
            if isExternal {
                return L10n.t("外置盘「\(volumeName)」在线", "External “\(volumeName)” online", lang)
            }
            return L10n.t("本地磁盘「\(volumeName)」", "Internal “\(volumeName)”", lang)
        case .volumeOffline(_, let volumeName):
            return L10n.t("外置盘「\(volumeName)」未连接", "External “\(volumeName)” offline", lang)
        case .danglingSymlink(_, let targetPath):
            return L10n.t("软链接失效：\(targetPath)", "Broken symlink: \(targetPath)", lang)
        case .missingDirectory:
            return L10n.t("目录不存在", "Folder missing", lang)
        }
    }
}

public struct ModelRootStatus: Identifiable, Equatable, Sendable {
    public let id: String
    public let configuredPath: String
    public let isPrimary: Bool
    public let health: ModelStorageHealth

    public init(configuredPath: String, isPrimary: Bool, health: ModelStorageHealth) {
        self.id = configuredPath
        self.configuredPath = configuredPath
        self.isPrimary = isPrimary
        self.health = health
    }
}

/// Manages relocatable primary and extra model storage roots across internal and external drives
/// using macOS bookmarks so moving/renaming folders on the same volume is tracked automatically
/// and detaching an external drive never triggers accidental Hugging Face re-downloads.
public enum ModelStorageVault {
    public static func createBookmark(for url: URL) -> Data? {
        let expanded = URL(fileURLWithPath: (url.path as NSString).expandingTildeInPath, isDirectory: true)
        guard FileManager.default.fileExists(atPath: expanded.path) else { return nil }
        return try? expanded.bookmarkData(
            options: [],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
    }

    public static func resolveBookmark(_ data: Data) -> (url: URL, isStale: Bool)? {
        var isStale = false
        guard let url = try? URL(
            resolvingBookmarkData: data,
            options: [.withoutUI, .withoutMounting],
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        ) else {
            return nil
        }
        return (url, isStale)
    }

    public static func extractVolumeName(from path: String) -> String? {
        let components = (path as NSString).pathComponents
        guard components.count >= 3, components[0] == "/", components[1] == "Volumes" else {
            return nil
        }
        let vol = components[2]
        return vol.isEmpty ? nil : vol
    }

    public static func inspectHealth(of url: URL) -> ModelStorageHealth {
        let fm = FileManager.default
        let expandedPath = (url.path as NSString).expandingTildeInPath
        let expandedURL = URL(fileURLWithPath: expandedPath, isDirectory: true)

        // Check symlink first so dangling symlinks to unmounted /Volumes/<disk> report volumeOffline cleanly.
        if let linkDest = try? fm.destinationOfSymbolicLink(atPath: expandedPath) {
            let absoluteDest: String
            if linkDest.hasPrefix("/") {
                absoluteDest = linkDest
            } else {
                absoluteDest = expandedURL.deletingLastPathComponent().appendingPathComponent(linkDest).standardizedFileURL.path
            }
            if !fm.fileExists(atPath: expandedPath) {
                if let vol = extractVolumeName(from: absoluteDest),
                   !fm.fileExists(atPath: "/Volumes/\(vol)") {
                    return .volumeOffline(expectedPath: absoluteDest, volumeName: vol)
                }
                return .danglingSymlink(linkPath: expandedPath, targetPath: absoluteDest)
            }
        }

        if !fm.fileExists(atPath: expandedPath) {
            if let vol = extractVolumeName(from: expandedPath),
               !fm.fileExists(atPath: "/Volumes/\(vol)") {
                return .volumeOffline(expectedPath: expandedPath, volumeName: vol)
            }
            return .missingDirectory(expectedPath: expandedPath)
        }

        let resolved = expandedURL.resolvingSymlinksInPath().standardizedFileURL
        let vals = try? resolved.resourceValues(forKeys: [.volumeNameKey, .volumeIsInternalKey])
        let volumeName = vals?.volumeName ?? extractVolumeName(from: resolved.path) ?? "Macintosh HD"
        let isInternal = vals?.volumeIsInternal ?? (extractVolumeName(from: resolved.path) == nil)
        return .available(resolvedPath: resolved.path, volumeName: volumeName, isExternal: !isInternal)
    }

    /// Resolves stored bookmarks; if the user renamed or moved a model folder on disk, updates stored paths
    /// and refreshes stale bookmarks automatically. Returns `true` if any stored path changed.
    @MainActor
    @discardableResult
    public static func refreshBookmarksIfNeeded(in settings: AppSettings) -> Bool {
        let fm = FileManager.default
        var changed = false

        let primaryTrimmed = settings.primaryModelsRootPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if !primaryTrimmed.isEmpty, let data = settings.primaryModelsRootBookmark,
           let (resolved, isStale) = resolveBookmark(data),
           fm.fileExists(atPath: resolved.path) {
            let expandedCurrent = (primaryTrimmed as NSString).expandingTildeInPath
            if resolved.standardizedFileURL.path != URL(fileURLWithPath: expandedCurrent).standardizedFileURL.path {
                settings.primaryModelsRootPath = resolved.standardizedFileURL.path
                changed = true
            }
            if isStale, let fresh = createBookmark(for: resolved) {
                settings.primaryModelsRootBookmark = fresh
            }
        }

        if !settings.extraModelRootPaths.isEmpty {
            var nextPaths: [String] = []
            var nextBookmarks: [String: Data] = [:]
            var seen = Set<String>()
            for rawPath in settings.extraModelRootPaths {
                var effectivePath = rawPath
                var bookmark = settings.extraModelRootBookmarks[rawPath]
                if let bookmarkData = bookmark,
                   let (resolved, isStale) = resolveBookmark(bookmarkData),
                   fm.fileExists(atPath: resolved.path) {
                    let resolvedPath = resolved.standardizedFileURL.path
                    if resolvedPath != URL(fileURLWithPath: (rawPath as NSString).expandingTildeInPath).standardizedFileURL.path {
                        effectivePath = resolvedPath
                        changed = true
                    }
                    if isStale, let fresh = createBookmark(for: resolved) {
                        bookmark = fresh
                    }
                }
                let key = URL(fileURLWithPath: (effectivePath as NSString).expandingTildeInPath).standardizedFileURL.path.lowercased()
                if seen.insert(key).inserted {
                    nextPaths.append(effectivePath)
                    if let bookmark {
                        nextBookmarks[effectivePath] = bookmark
                    }
                } else {
                    changed = true
                }
            }
            if nextPaths != settings.extraModelRootPaths {
                settings.extraModelRootPaths = nextPaths
            }
            if nextBookmarks != settings.extraModelRootBookmarks {
                settings.extraModelRootBookmarks = nextBookmarks
            }
        }

        return changed
    }

    @MainActor
    public static func allRootStatuses(settings: AppSettings) -> [ModelRootStatus] {
        var result: [ModelRootStatus] = []
        let primaryURL = settings.modelsDirectoryURL
        result.append(ModelRootStatus(
            configuredPath: primaryURL.path,
            isPrimary: true,
            health: inspectHealth(of: primaryURL)
        ))
        for raw in settings.extraModelRootPaths {
            let expanded = URL(fileURLWithPath: (raw as NSString).expandingTildeInPath, isDirectory: true)
            result.append(ModelRootStatus(
                configuredPath: expanded.path,
                isPrimary: false,
                health: inspectHealth(of: expanded)
            ))
        }
        return result
    }

    @MainActor
    public static func offlineOrBrokenRoots(settings: AppSettings) -> [ModelRootStatus] {
        allRootStatuses(settings: settings).filter { $0.health.isOfflineOrBroken }
    }

    @MainActor
    public static func hasOfflineRoot(settings: AppSettings) -> Bool {
        !offlineOrBrokenRoots(settings: settings).isEmpty
    }
}
