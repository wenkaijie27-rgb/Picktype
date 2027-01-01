import AppKit
import Foundation
import Observation

// MARK: - Zero-Homebrew Managed Binary Installer (FFmpeg, Pandoc, Typst)

public enum ManagedTool: String, CaseIterable, Identifiable, Sendable {
    case ffmpeg
    case pandoc
    case typst

    public var id: String { rawValue }

    public var binaryNames: [String] {
        switch self {
        case .ffmpeg: ["ffmpeg", "ffprobe"]
        case .pandoc: ["pandoc"]
        case .typst: ["typst"]
        }
    }

    public var primaryBinary: String {
        switch self {
        case .ffmpeg: "ffmpeg"
        case .pandoc: "pandoc"
        case .typst: "typst"
        }
    }

    public func displayName(_ lang: AppLanguage) -> String {
        switch self {
        case .ffmpeg: "FFmpeg"
        case .pandoc: "Pandoc"
        case .typst: "Typst"
        }
    }

    public var versionFlag: String {
        switch self {
        case .ffmpeg: "-version"
        case .pandoc, .typst: "--version"
        }
    }

    public var githubRepo: String? {
        switch self {
        case .ffmpeg: "vanloctech/ffmpeg-macos"
        case .pandoc: "jgm/pandoc"
        case .typst: "typst/typst"
        }
    }
}

public enum ToolArch: String, Sendable {
    case arm64
    case x86_64

    public static var current: ToolArch {
        #if arch(arm64)
        return .arm64
        #else
        return .x86_64
        #endif
    }
}

public enum ToolInstallState: Equatable, Sendable {
    case idle
    case downloading(progress: Double, stage: String)
    case installing(stage: String)
    case installed(version: String)
    case failed(message: String)

    public var isBusy: Bool {
        switch self {
        case .downloading, .installing: true
        default: false
        }
    }
}

private struct ArchiveDownloadSpec: Sendable {
    let url: URL
    let archiveKind: ArchiveKind
    let targetBinaries: [String]

    enum ArchiveKind: Sendable {
        case zip
        case tarGz
        case tarXz
    }
}

@MainActor
@Observable
public final class ToolBinaryInstaller {
    public static let shared = ToolBinaryInstaller()

    public var states: [ManagedTool: ToolInstallState] = [:]
    @ObservationIgnored private var activeTasks: [ManagedTool: Task<Void, Never>] = [:]

    public init() {}

    public func state(for tool: ManagedTool) -> ToolInstallState {
        states[tool] ?? .idle
    }

    public func isBusy(_ tool: ManagedTool) -> Bool {
        state(for: tool).isBusy
    }

    public func cancel(tool: ManagedTool) {
        activeTasks[tool]?.cancel()
        activeTasks[tool] = nil
        states[tool] = .idle
    }

    public func revealManagedBinDirectory() {
        let dir = LocalModelScanner.managedBinDirectoryURL
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        NSWorkspace.shared.open(dir)
    }

    /// Lets the user pick an existing binary anywhere on disk, verifies `--version`, and stores its path.
    @discardableResult
    public func locateExistingBinary(for tool: ManagedTool, lang: AppLanguage, onUpdated: (() -> Void)? = nil) -> Bool {
        let panel = NSOpenPanel()
        panel.title = L10n.t("选择 \(tool.displayName(lang)) 可执行文件", "Choose \(tool.displayName(lang)) executable", lang)
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        guard panel.runModal() == .OK, let url = panel.url else { return false }

        let binPath = url.path
        guard FileManager.default.isExecutableFile(atPath: binPath) else {
            states[tool] = .failed(message: L10n.t("所选文件没有可执行权限", "Selected file is not executable", lang))
            return false
        }
        guard let ver = Self.verifyBinaryVersion(at: binPath, flag: tool.versionFlag) else {
            states[tool] = .failed(message: L10n.t("所选文件无法通过版本校验", "Selected file failed version check", lang))
            return false
        }
        LocalModelScanner.setCustomToolPath(binPath, for: tool.primaryBinary)
        if tool == .ffmpeg {
            let siblingProbe = url.deletingLastPathComponent().appendingPathComponent("ffprobe").path
            if FileManager.default.isExecutableFile(atPath: siblingProbe) {
                LocalModelScanner.setCustomToolPath(siblingProbe, for: "ffprobe")
            }
        }
        states[tool] = .installed(version: ver)
        onUpdated?()
        return true
    }

    public func install(
        _ tool: ManagedTool,
        arch: ToolArch = .current,
        lang: AppLanguage = .zhHans,
        onInstalled: (@MainActor () -> Void)? = nil
    ) {
        guard !isBusy(tool) else { return }
        states[tool] = .downloading(progress: 0.02, stage: L10n.t("正在解析官方下载地址…", "Resolving download URL…", lang))

        let task = Task { [weak self] in
            guard let self else { return }
            do {
                let version = try await Self.downloadAndInstall(
                    tool: tool,
                    arch: arch,
                    lang: lang,
                    onProgress: { [weak self] progress, stage in
                        Task { @MainActor [weak self] in
                            guard let self, !Task.isCancelled else { return }
                            self.states[tool] = .downloading(progress: progress, stage: stage)
                        }
                    },
                    onInstalling: { [weak self] stage in
                        Task { @MainActor [weak self] in
                            guard let self, !Task.isCancelled else { return }
                            self.states[tool] = .installing(stage: stage)
                        }
                    }
                )
                guard !Task.isCancelled else { return }
                self.states[tool] = .installed(version: version)
                self.activeTasks[tool] = nil
                onInstalled?()
            } catch is CancellationError {
                self.states[tool] = .idle
                self.activeTasks[tool] = nil
            } catch {
                guard !Task.isCancelled else { return }
                self.states[tool] = .failed(message: error.localizedDescription)
                self.activeTasks[tool] = nil
            }
        }
        activeTasks[tool] = task
    }

    // MARK: - Pure Testable Helpers

    public nonisolated static func parseEvermeetReleaseZipURL(from data: Data) -> (version: String, url: URL)? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let version = obj["version"] as? String,
              let download = obj["download"] as? [String: Any],
              let zip = download["zip"] as? [String: Any],
              let urlString = zip["url"] as? String,
              let url = URL(string: urlString) else {
            return nil
        }
        return (version, url)
    }

    public nonisolated static func selectGitHubAssetURL(assets: [[String: Any]], tool: ManagedTool, arch: ToolArch) -> URL? {
        for asset in assets {
            guard let name = asset["name"] as? String,
                  let dl = asset["browser_download_url"] as? String,
                  let url = URL(string: dl) else {
                continue
            }
            let lower = name.lowercased()
            switch tool {
            case .ffmpeg:
                let archToken = arch == .arm64 ? "arm64" : "x64"
                if lower == "ffmpeg-macos-\(archToken).tar.gz" {
                    return url
                }
            case .pandoc:
                let archToken = arch == .arm64 ? "arm64" : "x86_64"
                if lower.hasPrefix("pandoc-") && lower.hasSuffix("-\(archToken)-macos.zip") {
                    return url
                }
            case .typst:
                let archToken = arch == .arm64 ? "aarch64" : "x86_64"
                if lower == "typst-\(archToken)-apple-darwin.tar.xz" {
                    return url
                }
            }
        }
        return nil
    }

    public nonisolated static func fallbackDirectURL(for tool: ManagedTool, arch: ToolArch, tag: String) -> URL? {
        let cleanTag = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTag.isEmpty else { return nil }
        switch tool {
        case .ffmpeg:
            let archToken = arch == .arm64 ? "arm64" : "x64"
            return URL(string: "https://github.com/vanloctech/ffmpeg-macos/releases/download/\(cleanTag)/ffmpeg-macos-\(archToken).tar.gz")
        case .pandoc:
            let ver = cleanTag.hasPrefix("v") ? String(cleanTag.dropFirst()) : cleanTag
            let archToken = arch == .arm64 ? "arm64" : "x86_64"
            return URL(string: "https://github.com/jgm/pandoc/releases/download/\(cleanTag)/pandoc-\(ver)-\(archToken)-macOS.zip")
        case .typst:
            let archToken = arch == .arm64 ? "aarch64" : "x86_64"
            return URL(string: "https://github.com/typst/typst/releases/download/\(cleanTag)/typst-\(archToken)-apple-darwin.tar.xz")
        }
    }

    // MARK: - Download & Extraction Pipeline

    private static func downloadAndInstall(
        tool: ManagedTool,
        arch: ToolArch,
        lang: AppLanguage,
        onProgress: @escaping @Sendable (Double, String) -> Void,
        onInstalling: @escaping @Sendable (String) -> Void
    ) async throws -> String {
        let plans = try await resolvePlans(for: tool, arch: arch)
        var lastError: Error?

        for (planIndex, specs) in plans.enumerated() {
            do {
                let version = try await executePlan(
                    specs: specs,
                    tool: tool,
                    lang: lang,
                    onProgress: onProgress,
                    onInstalling: onInstalling
                )
                return version
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                lastError = error
                if planIndex + 1 < plans.count {
                    onProgress(0.05, L10n.t("主源暂不可用，切换备用源…", "Switching to mirror source…", lang))
                }
            }
        }
        throw lastError ?? NSError(
            domain: "ToolBinaryInstaller",
            code: -1,
            userInfo: [NSLocalizedDescriptionKey: L10n.t("下载失败，请检查网络连接", "Download failed; check your network connection", lang)]
        )
    }

    private static func resolvePlans(for tool: ManagedTool, arch: ToolArch) async throws -> [[ArchiveDownloadSpec]] {
        switch tool {
        case .ffmpeg:
            var plans: [[ArchiveDownloadSpec]] = []
            if arch == .x86_64 {
                if let ff = await fetchEvermeetSpec(binary: "ffmpeg"),
                   let fp = await fetchEvermeetSpec(binary: "ffprobe") {
                    plans.append([ff, fp])
                }
            } else {
                if let ffURL = URL(string: "https://ffmpeg.martin-riedl.de/redirect/latest/macos/arm64/snapshot/ffmpeg.zip"),
                   let fpURL = URL(string: "https://ffmpeg.martin-riedl.de/redirect/latest/macos/arm64/snapshot/ffprobe.zip") {
                    plans.append([
                        ArchiveDownloadSpec(url: ffURL, archiveKind: .zip, targetBinaries: ["ffmpeg"]),
                        ArchiveDownloadSpec(url: fpURL, archiveKind: .zip, targetBinaries: ["ffprobe"]),
                    ])
                }
            }
            if let fallback = URL(string: "https://github.com/vanloctech/ffmpeg-macos/releases/latest/download/ffmpeg-macos-\(arch == .arm64 ? "arm64" : "x64").tar.gz") {
                plans.append([ArchiveDownloadSpec(url: fallback, archiveKind: .tarGz, targetBinaries: ["ffmpeg", "ffprobe"])])
            }
            return plans

        case .pandoc:
            if let url = await resolveGitHubAsset(repo: "jgm/pandoc", tool: .pandoc, arch: arch) {
                return [[ArchiveDownloadSpec(url: url, archiveKind: .zip, targetBinaries: ["pandoc"])]]
            }
            throw NSError(domain: "ToolBinaryInstaller", code: -2, userInfo: [NSLocalizedDescriptionKey: "Could not resolve Pandoc download URL"])

        case .typst:
            if let url = await resolveGitHubAsset(repo: "typst/typst", tool: .typst, arch: arch) {
                return [[ArchiveDownloadSpec(url: url, archiveKind: .tarXz, targetBinaries: ["typst"])]]
            }
            throw NSError(domain: "ToolBinaryInstaller", code: -3, userInfo: [NSLocalizedDescriptionKey: "Could not resolve Typst download URL"])
        }
    }

    private static func fetchEvermeetSpec(binary: String) async -> ArchiveDownloadSpec? {
        guard let apiURL = URL(string: "https://evermeet.cx/ffmpeg/info/\(binary)/release") else { return nil }
        var req = URLRequest(url: apiURL)
        req.timeoutInterval = 12
        req.setValue("Picktype/2.4", forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let parsed = parseEvermeetReleaseZipURL(from: data) else {
            return nil
        }
        return ArchiveDownloadSpec(url: parsed.url, archiveKind: .zip, targetBinaries: [binary])
    }

    private static func resolveGitHubAsset(repo: String, tool: ManagedTool, arch: ToolArch) async -> URL? {
        if let apiURL = URL(string: "https://api.github.com/repos/\(repo)/releases/latest") {
            var req = URLRequest(url: apiURL)
            req.timeoutInterval = 12
            req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            req.setValue("Picktype/2.4", forHTTPHeaderField: "User-Agent")
            if let (data, resp) = try? await URLSession.shared.data(for: req),
               (resp as? HTTPURLResponse)?.statusCode == 200,
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let assets = json["assets"] as? [[String: Any]],
               let url = selectGitHubAssetURL(assets: assets, tool: tool, arch: arch) {
                return url
            }
        }
        // 302 redirect fallback to bypass anonymous GitHub API 403 rate limits
        if let latestURL = URL(string: "https://github.com/\(repo)/releases/latest") {
            let delegate = NoRedirectDelegate()
            let session = URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: nil)
            defer { session.invalidateAndCancel() }
            var req = URLRequest(url: latestURL)
            req.httpMethod = "HEAD"
            req.timeoutInterval = 12
            req.setValue("Picktype/2.4", forHTTPHeaderField: "User-Agent")
            _ = try? await session.data(for: req)
            if let loc = delegate.redirectURL,
               let tag = loc.path.split(separator: "/").last.map(String.init),
               let url = fallbackDirectURL(for: tool, arch: arch, tag: tag) {
                return url
            }
        }
        return nil
    }

    private static func executePlan(
        specs: [ArchiveDownloadSpec],
        tool: ManagedTool,
        lang: AppLanguage,
        onProgress: @escaping @Sendable (Double, String) -> Void,
        onInstalling: @escaping @Sendable (String) -> Void
    ) async throws -> String {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("picktype-tool-\(tool.rawValue)-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let binDir = LocalModelScanner.managedBinDirectoryURL
        try fm.createDirectory(at: binDir, withIntermediateDirectories: true)

        var stagedBins: [String: URL] = [:]
        let weight = 0.85 / Double(max(1, specs.count))

        for (idx, spec) in specs.enumerated() {
            try Task.checkCancellation()
            let base = 0.05 + Double(idx) * weight
            let label = spec.targetBinaries.joined(separator: " + ")
            onProgress(base, L10n.t("正在下载 \(label)…", "Downloading \(label)…", lang))

            let localArchive = tempRoot.appendingPathComponent("archive-\(idx)")
            try await downloadFile(from: spec.url, to: localArchive) { frac in
                onProgress(base + frac * weight, L10n.t("正在下载 \(label) \(Int((frac * 100).rounded()))%", "Downloading \(label) \(Int((frac * 100).rounded()))%", lang))
            }

            try Task.checkCancellation()
            onInstalling(L10n.t("正在解压并校验 \(label)…", "Extracting & verifying \(label)…", lang))

            let extractDir = tempRoot.appendingPathComponent("extract-\(idx)", isDirectory: true)
            try fm.createDirectory(at: extractDir, withIntermediateDirectories: true)
            try extractArchive(at: localArchive, kind: spec.archiveKind, to: extractDir)

            for binName in spec.targetBinaries {
                if let found = findExtractedBinary(named: binName, inside: extractDir) {
                    stagedBins[binName] = found
                }
            }
        }

        guard stagedBins[tool.primaryBinary] != nil else {
            throw NSError(domain: "ToolBinaryInstaller", code: -4, userInfo: [NSLocalizedDescriptionKey: "Binary \(tool.primaryBinary) not found in archive"])
        }
        let expectsProbe = specs.contains { $0.targetBinaries.contains("ffprobe") }
        if tool == .ffmpeg && expectsProbe && stagedBins["ffprobe"] == nil {
            throw NSError(domain: "ToolBinaryInstaller", code: -6, userInfo: [NSLocalizedDescriptionKey: "ffprobe not found in FFmpeg archive"])
        }

        var detectedVersion = ""
        for (binName, stagedURL) in stagedBins {
            postProcessBinary(at: stagedURL)
            guard let ver = verifyBinaryVersion(at: stagedURL.path, flag: tool.versionFlag) else {
                throw NSError(domain: "ToolBinaryInstaller", code: -5, userInfo: [NSLocalizedDescriptionKey: L10n.t("\(binName) 安装校验失败", "\(binName) failed verification", lang)])
            }
            if binName == tool.primaryBinary {
                detectedVersion = ver
            }
        }

        for (binName, stagedURL) in stagedBins {
            let dest = binDir.appendingPathComponent(binName)
            let tmpDest = binDir.appendingPathComponent(".\(binName).tmp-\(UUID().uuidString)")
            if fm.fileExists(atPath: tmpDest.path) { try? fm.removeItem(at: tmpDest) }
            try fm.copyItem(at: stagedURL, to: tmpDest)
            postProcessBinary(at: tmpDest)
            if fm.fileExists(atPath: dest.path) {
                _ = try fm.replaceItemAt(dest, withItemAt: tmpDest)
            } else {
                try fm.moveItem(at: tmpDest, to: dest)
            }
            // Clear stale custom path if user previously pointed to a broken binary
            LocalModelScanner.setCustomToolPath(nil, for: binName)
        }

        return detectedVersion.isEmpty ? "OK" : detectedVersion
    }

    private static func downloadFile(
        from url: URL,
        to destination: URL,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws {
        let tracker = DownloadProgressTracker(onProgress: onProgress)
        let session = URLSession(configuration: .ephemeral, delegate: tracker, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var req = URLRequest(url: url)
        req.timeoutInterval = 180
        req.setValue("Picktype/2.4", forHTTPHeaderField: "User-Agent")
        let (tmpURL, response) = try await session.download(for: req)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw NSError(domain: "ToolBinaryInstaller", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "HTTP \(http.statusCode) from \(url.host ?? "")"])
        }
        let fm = FileManager.default
        if fm.fileExists(atPath: destination.path) { try fm.removeItem(at: destination) }
        try fm.moveItem(at: tmpURL, to: destination)
    }

    private static func extractArchive(at archive: URL, kind: ArchiveDownloadSpec.ArchiveKind, to directory: URL) throws {
        let proc = Process()
        switch kind {
        case .zip:
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            proc.arguments = ["-xk", archive.path, directory.path]
        case .tarGz:
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
            proc.arguments = ["-xzf", archive.path, "-C", directory.path]
        case .tarXz:
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
            proc.arguments = ["-xf", archive.path, "-C", directory.path]
        }
        let errPipe = Pipe()
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = errPipe
        try proc.run()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        if proc.terminationStatus != 0 {
            let errText = String(data: errData, encoding: .utf8) ?? ""
            throw NSError(domain: "ToolBinaryInstaller", code: Int(proc.terminationStatus), userInfo: [NSLocalizedDescriptionKey: "Archive extract failed: \(errText.prefix(180))"])
        }
    }

    private static func findExtractedBinary(named name: String, inside root: URL) -> URL? {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) else {
            return nil
        }
        for case let url as URL in enumerator {
            guard url.lastPathComponent == name else { continue }
            let values = try? url.resourceValues(forKeys: [.isRegularFileKey])
            if values?.isRegularFile == true {
                return url
            }
        }
        return nil
    }

    private static func postProcessBinary(at url: URL) {
        try? FileManager.default.setAttributes([.posixPermissions: NSNumber(value: Int16(0o755))], ofItemAtPath: url.path)

        let xattr = Process()
        xattr.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
        xattr.arguments = ["-dr", "com.apple.quarantine", url.path]
        xattr.standardOutput = FileHandle.nullDevice
        xattr.standardError = FileHandle.nullDevice
        try? xattr.run()
        xattr.waitUntilExit()

        let verify = Process()
        verify.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        verify.arguments = ["--verify", "--strict", url.path]
        verify.standardOutput = FileHandle.nullDevice
        verify.standardError = FileHandle.nullDevice
        try? verify.run()
        verify.waitUntilExit()

        if verify.terminationStatus != 0 {
            let sign = Process()
            sign.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
            sign.arguments = ["--force", "--sign", "-", url.path]
            sign.standardOutput = FileHandle.nullDevice
            sign.standardError = FileHandle.nullDevice
            try? sign.run()
            sign.waitUntilExit()
        }
    }

    public nonisolated static func verifyBinaryVersion(at path: String, flag: String) -> String? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: path)
        proc.arguments = [flag]
        let out = Pipe()
        proc.standardOutput = out
        proc.standardError = FileHandle.nullDevice
        let data: Data
        do {
            try proc.run()
            data = out.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
        } catch {
            return nil
        }
        guard proc.terminationStatus == 0 else { return nil }
        let firstLine = String(data: data, encoding: .utf8)?
            .split(whereSeparator: \.isNewline)
            .first
            .map(String.init)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return firstLine.isEmpty ? "OK" : String(firstLine.prefix(64))
    }
}

private final class NoRedirectDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    var redirectURL: URL?

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        redirectURL = request.url
        completionHandler(nil)
    }
}

private final class DownloadProgressTracker: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    let onProgress: @Sendable (Double) -> Void

    init(onProgress: @escaping @Sendable (Double) -> Void) {
        self.onProgress = onProgress
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        onProgress(1.0)
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard totalBytesExpectedToWrite > 0 else { return }
        let frac = min(1.0, max(0.0, Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)))
        onProgress(frac)
    }
}
