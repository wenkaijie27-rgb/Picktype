import AppKit
import AVFoundation
import Foundation
import Observation

// MARK: - Output Container & Codec Models

public enum MediaOutputContainer: String, CaseIterable, Identifiable, Codable, Sendable {
    case mp4, mov, mkv, webm, gif, webp
    case m4a, mp3, flac, wav, opus, ogg

    public var id: String { rawValue }
    public var fileExtension: String { rawValue }

    public var isAudioOnly: Bool {
        switch self {
        case .m4a, .mp3, .flac, .wav, .opus, .ogg: true
        default: false
        }
    }

    public var isAnimatedImage: Bool {
        self == .gif || self == .webp
    }

    public var supportedVideoEncoders: [MediaVideoEncoder] {
        switch self {
        case .mp4: [.autoHardware, .hevcHardware, .cpuX264, .cpuX265, .cpuAV1, .streamCopy]
        case .mov: [.autoHardware, .hevcHardware, .proResHardware, .cpuX264, .cpuX265, .streamCopy]
        case .mkv: [.autoHardware, .hevcHardware, .cpuX264, .cpuX265, .cpuAV1, .vp9, .streamCopy]
        case .webm: [.vp9, .cpuAV1, .streamCopy]
        case .gif, .webp, .m4a, .mp3, .flac, .wav, .opus, .ogg: [.none]
        }
    }

    public var supportedAudioCodecs: [MediaAudioCodec] {
        switch self {
        case .mp4: [.aac, .mp3, .opus, .copy, .none]
        case .mov: [.aac, .pcm, .copy, .none]
        case .mkv: [.aac, .opus, .flac, .mp3, .vorbis, .pcm, .copy, .none]
        case .webm: [.opus, .vorbis, .copy, .none]
        case .m4a: [.aac, .copy]
        case .mp3: [.mp3]
        case .flac: [.flac]
        case .wav: [.pcm]
        case .opus: [.opus]
        case .ogg: [.vorbis, .opus]
        case .gif, .webp: [.none]
        }
    }

    public var supportsCoverArt: Bool {
        self == .mp3 || self == .m4a || self == .flac
    }

    public func localizedLabel(_ lang: AppLanguage) -> String {
        switch self {
        case .mp4: "MP4"
        case .mov: "MOV"
        case .mkv: "MKV"
        case .webm: "WebM"
        case .gif: L10n.t("GIF 动图", "Animated GIF", lang)
        case .webp: L10n.t("WebP 动图", "Animated WebP", lang)
        case .m4a: "M4A (AAC)"
        case .mp3: "MP3"
        case .flac: L10n.t("FLAC 无损", "FLAC Lossless", lang)
        case .wav: L10n.t("WAV 无损", "WAV Uncompressed", lang)
        case .opus: "Opus"
        case .ogg: "OGG Vorbis"
        }
    }
}

public enum MediaVideoEncoder: String, CaseIterable, Identifiable, Codable, Sendable {
    case autoHardware
    case hevcHardware
    case proResHardware
    case cpuX264
    case cpuX265
    case cpuAV1
    case vp9
    case streamCopy
    case none

    public var id: String { rawValue }

    public func localizedLabel(_ lang: AppLanguage) -> String {
        switch self {
        case .autoHardware: L10n.t("H.264 硬件加速", "H.264 Hardware", lang)
        case .hevcHardware: L10n.t("H.265 硬件加速", "HEVC Hardware", lang)
        case .proResHardware: L10n.t("Apple ProRes 422", "Apple ProRes 422", lang)
        case .cpuX264: L10n.t("H.264 软件编码", "H.264 Software (x264)", lang)
        case .cpuX265: L10n.t("H.265 软件编码", "HEVC Software (x265)", lang)
        case .cpuAV1: L10n.t("AV1 软件编码", "AV1 Software (SVT-AV1)", lang)
        case .vp9: L10n.t("VP9 (WebM)", "VP9 (WebM)", lang)
        case .streamCopy: L10n.t("直接复制（不重编码）", "Stream Copy (Remux)", lang)
        case .none: L10n.t("无视频", "No Video", lang)
        }
    }
}

public enum MediaQualityMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case crf
    case vbr
    case cbr
    case targetSize

    public var id: String { rawValue }

    public func localizedLabel(_ lang: AppLanguage) -> String {
        switch self {
        case .crf: L10n.t("恒定画质", "Constant Quality (CRF)", lang)
        case .vbr: L10n.t("动态码率 (VBR)", "Variable Bitrate (VBR)", lang)
        case .cbr: L10n.t("固定码率 (CBR)", "Constant Bitrate (CBR)", lang)
        case .targetSize: L10n.t("按目标体积", "Target Size", lang)
        }
    }
}

public enum MediaSubtitleStrategy: String, CaseIterable, Identifiable, Codable, Sendable {
    case preserve
    case strip

    public var id: String { rawValue }

    public func localizedLabel(_ lang: AppLanguage) -> String {
        switch self {
        case .preserve: L10n.t("保留兼容字幕", "Keep Compatible", lang)
        case .strip: L10n.t("移除字幕轨", "Strip Subtitles", lang)
        }
    }
}

public enum MediaVideoRotation: Int, CaseIterable, Identifiable, Codable, Sendable {
    case none = 0
    case cw90 = 90
    case r180 = 180
    case ccw90 = 270

    public var id: Int { rawValue }

    public var ffmpegFilter: String? {
        switch self {
        case .none: nil
        case .cw90: "transpose=1"
        case .r180: "transpose=2,transpose=2"
        case .ccw90: "transpose=2"
        }
    }

    public func localizedLabel(_ lang: AppLanguage) -> String {
        switch self {
        case .none: L10n.t("不旋转", "None", lang)
        case .cw90: L10n.t("顺时针 90°", "90° CW", lang)
        case .r180: "180°"
        case .ccw90: L10n.t("逆时针 90°", "90° CCW", lang)
        }
    }
}

public enum MediaResolutionPreset: String, CaseIterable, Identifiable, Codable, Sendable {
    case original, p2160, p1080, p720, p480, custom

    public var id: String { rawValue }

    public var maxHeight: Int? {
        switch self {
        case .original, .custom: nil
        case .p2160: 2160
        case .p1080: 1080
        case .p720: 720
        case .p480: 480
        }
    }

    public func localizedLabel(_ lang: AppLanguage) -> String {
        switch self {
        case .original: L10n.t("保持原分辨率", "Original", lang)
        case .p2160: "4K (2160p)"
        case .p1080: "1080p"
        case .p720: "720p"
        case .p480: "480p"
        case .custom: L10n.t("自定义尺寸", "Custom", lang)
        }
    }
}

public enum MediaFrameRatePreset: String, CaseIterable, Identifiable, Codable, Sendable {
    case original, fps60, fps30, fps24, fps15

    public var id: String { rawValue }

    public var numericFPS: Int? {
        switch self {
        case .original: nil
        case .fps60: 60
        case .fps30: 30
        case .fps24: 24
        case .fps15: 15
        }
    }

    public func localizedLabel(_ lang: AppLanguage) -> String {
        switch self {
        case .original: L10n.t("保持原帧率", "Original", lang)
        case .fps60: "60 fps"
        case .fps30: "30 fps"
        case .fps24: "24 fps"
        case .fps15: "15 fps"
        }
    }
}

public enum MediaAudioCodec: String, CaseIterable, Identifiable, Codable, Sendable {
    case aac, mp3, flac, opus, vorbis, pcm, copy, none

    public var id: String { rawValue }

    public func localizedLabel(_ lang: AppLanguage) -> String {
        switch self {
        case .aac: "AAC"
        case .mp3: "MP3"
        case .flac: L10n.t("FLAC 无损", "FLAC", lang)
        case .opus: "Opus"
        case .vorbis: "Vorbis (OGG)"
        case .pcm: "PCM (WAV)"
        case .copy: L10n.t("直接复制音轨", "Copy Audio", lang)
        case .none: L10n.t("静音（去音轨）", "Mute / Strip Audio", lang)
        }
    }
}

public struct MediaConversionOptions: Codable, Equatable, Sendable {
    public var container: MediaOutputContainer = .mp4
    public var videoEncoder: MediaVideoEncoder = .autoHardware
    public var qualityMode: MediaQualityMode = .crf
    public var crfValue: Int = 23
    public var videoBitrateMbps: Double = 6.0
    public var targetSizeMB: Double = 25.0
    public var resolution: MediaResolutionPreset = .original
    public var customWidth: Int = 1920
    public var customHeight: Int = 1080
    public var avoidUpscaling: Bool = true
    public var videoRotation: MediaVideoRotation = .none
    public var flipHorizontal: Bool = false
    public var frameRate: MediaFrameRatePreset = .original
    public var hdrToSDR: Bool = false
    public var stripAudio: Bool = false
    public var preserveAllAudioTracks: Bool = true
    public var preserveChapters: Bool = true
    public var preserveCoverArt: Bool = true
    public var subtitleStrategy: MediaSubtitleStrategy = .preserve
    public var trimStartSeconds: Double? = nil
    public var trimEndSeconds: Double? = nil
    public var audioCodec: MediaAudioCodec = .aac
    public var audioBitrateKbps: Int = 192
    public var audioSampleRate: Int = 0
    public var audioChannels: Int = 0
    public var loudnessNormalize: Bool = false
    public var loudnessTwoPass: Bool = false
    public var voiceDenoise: Bool = false
    public var gifColors: Int = 256
    public var gifLoopCount: Int = 0
    public var webpQuality: Int = 75
    public var maxConcurrency: Int = 1
    public var outputDirectory: String = ""
    public var sendToSubtitlesAfterConvert: Bool = false

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case container, videoEncoder, qualityMode, crfValue, videoBitrateMbps, targetSizeMB
        case resolution, customWidth, customHeight, avoidUpscaling, videoRotation, flipHorizontal
        case frameRate, hdrToSDR, stripAudio, preserveAllAudioTracks, preserveChapters, preserveCoverArt
        case subtitleStrategy, trimStartSeconds, trimEndSeconds, audioCodec, audioBitrateKbps
        case audioSampleRate, audioChannels, loudnessNormalize, loudnessTwoPass, voiceDenoise
        case gifColors, gifLoopCount, webpQuality, maxConcurrency, outputDirectory, sendToSubtitlesAfterConvert
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        container = try c.decodeIfPresent(MediaOutputContainer.self, forKey: .container) ?? .mp4
        videoEncoder = try c.decodeIfPresent(MediaVideoEncoder.self, forKey: .videoEncoder) ?? .autoHardware
        qualityMode = try c.decodeIfPresent(MediaQualityMode.self, forKey: .qualityMode) ?? .crf
        crfValue = try c.decodeIfPresent(Int.self, forKey: .crfValue) ?? 23
        videoBitrateMbps = try c.decodeIfPresent(Double.self, forKey: .videoBitrateMbps) ?? 6.0
        targetSizeMB = try c.decodeIfPresent(Double.self, forKey: .targetSizeMB) ?? 25.0
        resolution = try c.decodeIfPresent(MediaResolutionPreset.self, forKey: .resolution) ?? .original
        customWidth = try c.decodeIfPresent(Int.self, forKey: .customWidth) ?? 1920
        customHeight = try c.decodeIfPresent(Int.self, forKey: .customHeight) ?? 1080
        avoidUpscaling = try c.decodeIfPresent(Bool.self, forKey: .avoidUpscaling) ?? true
        videoRotation = try c.decodeIfPresent(MediaVideoRotation.self, forKey: .videoRotation) ?? .none
        flipHorizontal = try c.decodeIfPresent(Bool.self, forKey: .flipHorizontal) ?? false
        frameRate = try c.decodeIfPresent(MediaFrameRatePreset.self, forKey: .frameRate) ?? .original
        hdrToSDR = try c.decodeIfPresent(Bool.self, forKey: .hdrToSDR) ?? false
        stripAudio = try c.decodeIfPresent(Bool.self, forKey: .stripAudio) ?? false
        preserveAllAudioTracks = try c.decodeIfPresent(Bool.self, forKey: .preserveAllAudioTracks) ?? true
        preserveChapters = try c.decodeIfPresent(Bool.self, forKey: .preserveChapters) ?? true
        preserveCoverArt = try c.decodeIfPresent(Bool.self, forKey: .preserveCoverArt) ?? true
        subtitleStrategy = try c.decodeIfPresent(MediaSubtitleStrategy.self, forKey: .subtitleStrategy) ?? .preserve
        trimStartSeconds = try c.decodeIfPresent(Double.self, forKey: .trimStartSeconds)
        trimEndSeconds = try c.decodeIfPresent(Double.self, forKey: .trimEndSeconds)
        audioCodec = try c.decodeIfPresent(MediaAudioCodec.self, forKey: .audioCodec) ?? .aac
        audioBitrateKbps = try c.decodeIfPresent(Int.self, forKey: .audioBitrateKbps) ?? 192
        audioSampleRate = try c.decodeIfPresent(Int.self, forKey: .audioSampleRate) ?? 0
        audioChannels = try c.decodeIfPresent(Int.self, forKey: .audioChannels) ?? 0
        loudnessNormalize = try c.decodeIfPresent(Bool.self, forKey: .loudnessNormalize) ?? false
        loudnessTwoPass = try c.decodeIfPresent(Bool.self, forKey: .loudnessTwoPass) ?? false
        voiceDenoise = try c.decodeIfPresent(Bool.self, forKey: .voiceDenoise) ?? false
        gifColors = try c.decodeIfPresent(Int.self, forKey: .gifColors) ?? 256
        gifLoopCount = try c.decodeIfPresent(Int.self, forKey: .gifLoopCount) ?? 0
        webpQuality = try c.decodeIfPresent(Int.self, forKey: .webpQuality) ?? 75
        maxConcurrency = try c.decodeIfPresent(Int.self, forKey: .maxConcurrency) ?? 1
        outputDirectory = try c.decodeIfPresent(String.self, forKey: .outputDirectory) ?? ""
        sendToSubtitlesAfterConvert = try c.decodeIfPresent(Bool.self, forKey: .sendToSubtitlesAfterConvert) ?? false
    }
}

public struct MediaConversionPreset: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let nameZh: String
    public let nameEn: String
    public let icon: String
    public let options: MediaConversionOptions
    public let isBuiltIn: Bool

    public func localizedName(_ lang: AppLanguage) -> String {
        L10n.t(nameZh, nameEn, lang)
    }

    public static let builtIn: [MediaConversionPreset] = {
        func make(
            _ id: String, zh: String, en: String, _ icon: String,
            configure: (inout MediaConversionOptions) -> Void
        ) -> MediaConversionPreset {
            var opt = MediaConversionOptions()
            configure(&opt)
            return MediaConversionPreset(id: id, nameZh: zh, nameEn: en, icon: icon, options: opt, isBuiltIn: true)
        }
        return [
            make("mp4-hw", zh: "通用 MP4（硬件）", en: "MP4 (HW Fast)", "bolt.fill") {
                $0.container = .mp4
                $0.videoEncoder = .autoHardware
                $0.qualityMode = .vbr
                $0.videoBitrateMbps = 6.0
                $0.audioCodec = .aac
                $0.audioBitrateKbps = 192
            },
            make("hevc-compact", zh: "省空间 H.265", en: "HEVC Compact", "archivebox.fill") {
                $0.container = .mp4
                $0.videoEncoder = .hevcHardware
                $0.qualityMode = .vbr
                $0.videoBitrateMbps = 4.0
                $0.audioCodec = .aac
                $0.audioBitrateKbps = 160
            },
            make("remux-copy", zh: "无损换壳", en: "Remux (Copy)", "arrow.left.arrow.right") {
                $0.container = .mp4
                $0.videoEncoder = .streamCopy
                $0.audioCodec = .copy
            },
            make("audio-flac", zh: "提取 FLAC 无损", en: "Extract FLAC", "waveform") {
                $0.container = .flac
                $0.videoEncoder = .none
                $0.audioCodec = .flac
            },
            make("audio-m4a", zh: "提取 M4A", en: "Extract M4A", "music.note") {
                $0.container = .m4a
                $0.videoEncoder = .none
                $0.audioCodec = .aac
                $0.audioBitrateKbps = 192
            },
            make("audio-mp3", zh: "提取 MP3 320k", en: "Extract MP3 320k", "hifispeaker") {
                $0.container = .mp3
                $0.videoEncoder = .none
                $0.audioCodec = .mp3
                $0.audioBitrateKbps = 320
            },
            make("audio-opus", zh: "提取 Opus 小体积", en: "Extract Opus", "waveform.path") {
                $0.container = .opus
                $0.videoEncoder = .none
                $0.audioCodec = .opus
                $0.audioBitrateKbps = 96
            },
            make("animated-gif", zh: "动图 GIF", en: "Animated GIF", "photo.on.rectangle.angled") {
                $0.container = .gif
                $0.videoEncoder = .none
                $0.stripAudio = true
                $0.resolution = .p480
                $0.frameRate = .fps15
            },
            make("animated-webp", zh: "动图 WebP", en: "Animated WebP", "sparkles.rectangle.stack") {
                $0.container = .webp
                $0.videoEncoder = .none
                $0.stripAudio = true
                $0.resolution = .p720
                $0.frameRate = .fps15
            },
            make("wechat-25mb", zh: "轻享压缩 ≤25MB", en: "Compact ≤25MB", "paperplane.fill") {
                $0.container = .mp4
                $0.videoEncoder = .hevcHardware
                $0.qualityMode = .targetSize
                $0.targetSizeMB = 25.0
                $0.audioCodec = .aac
                $0.audioBitrateKbps = 128
            },
            make("prores-proxy", zh: "ProRes 剪辑代理", en: "ProRes 422", "film.stack") {
                $0.container = .mov
                $0.videoEncoder = .proResHardware
                $0.audioCodec = .pcm
            },
            make("voice-clean", zh: "人声降噪增强", en: "Voice Clean", "mic.badge.plus") {
                $0.container = .m4a
                $0.videoEncoder = .none
                $0.audioCodec = .aac
                $0.audioBitrateKbps = 96
                $0.audioChannels = 1
                $0.voiceDenoise = true
                $0.loudnessNormalize = true
            },
        ]
    }()
}

// MARK: - Probe & Queue Models

public struct MediaProbeInfo: Equatable, Sendable {
    public var durationSeconds: Double
    public var fileSizeBytes: Int64
    public var containerName: String
    public var videoCodec: String?
    public var width: Int?
    public var height: Int?
    public var fps: Double?
    public var rotationDegrees: Int = 0
    public var videoStreamIndex: Int? = nil
    public var attachedPicStreamIndex: Int? = nil
    public var isHDR: Bool
    public var bitDepth: Int = 8
    public var audioCodec: String?
    public var audioSampleRate: Int?
    public var audioChannels: Int?
    public var bitRate: Int64?
    public var audioTrackCount: Int = 0
    public var audioTrackSummaries: [String] = []
    public var subtitleTrackCount: Int = 0
    public var subtitleCodecs: [String] = []
    public var textSubtitleStreamIndices: [Int] = []
    public var hasAttachedPic: Bool = false
    public var chapterCount: Int = 0

    public init(
        durationSeconds: Double,
        fileSizeBytes: Int64,
        containerName: String,
        videoCodec: String? = nil,
        width: Int? = nil,
        height: Int? = nil,
        fps: Double? = nil,
        rotationDegrees: Int = 0,
        videoStreamIndex: Int? = nil,
        attachedPicStreamIndex: Int? = nil,
        isHDR: Bool = false,
        bitDepth: Int = 8,
        audioCodec: String? = nil,
        audioSampleRate: Int? = nil,
        audioChannels: Int? = nil,
        bitRate: Int64? = nil,
        audioTrackCount: Int = 0,
        audioTrackSummaries: [String] = [],
        subtitleTrackCount: Int = 0,
        subtitleCodecs: [String] = [],
        textSubtitleStreamIndices: [Int] = [],
        hasAttachedPic: Bool = false,
        chapterCount: Int = 0
    ) {
        self.durationSeconds = durationSeconds
        self.fileSizeBytes = fileSizeBytes
        self.containerName = containerName
        self.videoCodec = videoCodec
        self.width = width
        self.height = height
        self.fps = fps
        self.rotationDegrees = rotationDegrees
        self.videoStreamIndex = videoStreamIndex
        self.attachedPicStreamIndex = attachedPicStreamIndex
        self.isHDR = isHDR
        self.bitDepth = bitDepth
        self.audioCodec = audioCodec
        self.audioSampleRate = audioSampleRate
        self.audioChannels = audioChannels
        self.bitRate = bitRate
        self.audioTrackCount = audioTrackCount
        self.audioTrackSummaries = audioTrackSummaries
        self.subtitleTrackCount = subtitleTrackCount
        self.subtitleCodecs = subtitleCodecs
        self.textSubtitleStreamIndices = textSubtitleStreamIndices
        self.hasAttachedPic = hasAttachedPic
        self.chapterCount = chapterCount
    }

    public var hasVideo: Bool { videoCodec != nil && (width ?? 0) > 0 }

    public var formattedSummary: String {
        localizedSummary(.zhHans)
    }

    public func localizedSummary(_ lang: AppLanguage) -> String {
        var parts: [String] = []
        if let vc = videoCodec {
            var vPart = vc.uppercased()
            if let w = width, let h = height { vPart += " \(w)×\(h)" }
            if let f = fps, f > 0 { vPart += String(format: " %.0ffps", f) }
            if bitDepth >= 10 { vPart += " \(bitDepth)-bit" }
            if isHDR { vPart += " HDR" }
            parts.append(vPart)
        }
        if audioTrackCount > 1 {
            parts.append(L10n.t("\(audioTrackCount) 音轨", "\(audioTrackCount) audio", lang))
        } else if let ac = audioCodec {
            var aPart = ac.uppercased()
            if let sr = audioSampleRate, sr > 0 { aPart += " \(sr / 1000)kHz" }
            parts.append(aPart)
        }
        if subtitleTrackCount > 0 {
            parts.append(L10n.t("\(subtitleTrackCount) 字幕", "\(subtitleTrackCount) subs", lang))
        }
        if hasAttachedPic && !hasVideo {
            parts.append(L10n.t("含封面", "Cover", lang))
        }
        if chapterCount > 0 {
            parts.append(L10n.t("\(chapterCount) 章节", "\(chapterCount) ch", lang))
        }
        if durationSeconds > 0 {
            parts.append(Self.formatDuration(durationSeconds))
        }
        return parts.joined(separator: " · ")
    }

    public static func formatDuration(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }

    public static func formatBytes(_ bytes: Int64) -> String {
        guard bytes > 0 else { return "0 KB" }
        let fmt = ByteCountFormatter()
        fmt.allowedUnits = [.useKB, .useMB, .useGB]
        fmt.countStyle = .file
        return fmt.string(fromByteCount: bytes)
    }
}

public enum MediaConversionItemStatus: Equatable, Sendable {
    case queued
    case probing
    case converting(progress: Double, speed: String, etaSeconds: Double?)
    case completed(outputURL: URL, outputSizeBytes: Int64, elapsedMs: Int)
    case failed(String)
    case cancelled

    public var isBusy: Bool {
        switch self {
        case .probing, .converting: true
        default: false
        }
    }

    public var isCompleted: Bool {
        if case .completed = self { return true }
        return false
    }
}

public struct MediaConversionItem: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let inputURL: URL
    public var probe: MediaProbeInfo?
    public var status: MediaConversionItemStatus
    public var outputURL: URL?
    public var thumbnailImageData: Data?

    public init(
        id: UUID = UUID(),
        inputURL: URL,
        probe: MediaProbeInfo? = nil,
        status: MediaConversionItemStatus = .queued,
        outputURL: URL? = nil,
        thumbnailImageData: Data? = nil
    ) {
        self.id = id
        self.inputURL = inputURL
        self.probe = probe
        self.status = status
        self.outputURL = outputURL
        self.thumbnailImageData = thumbnailImageData
    }
}

// MARK: - MediaConverterService

@MainActor
@Observable
public final class MediaConverterService {
    public nonisolated static let supportedInputExtensions: Set<String> = [
        "mp4", "mov", "mkv", "avi", "webm", "m4v", "flv", "ts", "m2ts", "wmv", "mpg", "mpeg",
        "mp3", "m4a", "wav", "flac", "aac", "ogg", "opus", "wma", "aiff", "caf"
    ]

    public nonisolated static let textSubtitleCodecs: Set<String> = [
        "subrip", "srt", "ass", "ssa", "webvtt", "mov_text", "text"
    ]

    private static let customPresetsDefaultsKey = "localocr.mediaCustomPresets"

    public private(set) var items: [MediaConversionItem] = []
    public private(set) var isRunning = false
    public private(set) var ffmpegPath: String?
    public private(set) var ffprobePath: String?
    public private(set) var availableEncoders: Set<String> = []
    public private(set) var availableFilters: Set<String> = []
    public private(set) var customPresets: [MediaConversionPreset] = []
    public var onCompletedItem: ((URL) -> Void)?
    public var telemetry: PipelineTelemetryStore?

    private var runTask: Task<Void, Never>?
    private var activeProcesses: [UUID: Process] = [:]
    private var cancelledItemIDs: Set<UUID> = []
    private var reservedOutputPaths: Set<String> = []
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.customPresets = loadCustomPresets()
        refreshToolAvailability()
    }

    public var isFFmpegAvailable: Bool {
        ffmpegPath != nil
    }

    public func refreshToolAvailability() {
        let ff = LocalModelScanner.findExecutable("ffmpeg")
        let fp = LocalModelScanner.findExecutable("ffprobe")
        self.ffmpegPath = ff
        self.ffprobePath = fp
        if let ff {
            Task.detached(priority: .utility) {
                let encs = Self.detectAvailableEncoders(ffmpegPath: ff)
                let flts = Self.detectAvailableFilters(ffmpegPath: ff)
                await MainActor.run { [weak self] in
                    self?.availableEncoders = encs
                    self?.availableFilters = flts
                }
            }
        } else {
            self.availableEncoders = []
            self.availableFilters = []
        }
    }

    public nonisolated static func sanitizeOptions(_ options: MediaConversionOptions) -> MediaConversionOptions {
        var opt = options
        let validEncoders = opt.container.supportedVideoEncoders
        if !validEncoders.contains(opt.videoEncoder) {
            opt.videoEncoder = validEncoders.first ?? .none
        }
        let validAudio = opt.container.supportedAudioCodecs
        if !validAudio.contains(opt.audioCodec) {
            opt.audioCodec = validAudio.first ?? .none
        }
        if opt.container.isAnimatedImage {
            opt.stripAudio = true
            opt.audioCodec = .none
        }
        if opt.container.isAudioOnly {
            opt.stripAudio = false
        }
        opt.maxConcurrency = max(1, min(2, opt.maxConcurrency))
        opt.gifColors = [64, 128, 256].contains(opt.gifColors) ? opt.gifColors : 256
        opt.webpQuality = max(50, min(95, opt.webpQuality))
        return opt
    }

    public nonisolated static func computeTargetVideoBitrateKbps(
        targetSizeMB: Double,
        durationSeconds: Double,
        audioBitrateKbps: Int,
        stripAudio: Bool,
        audioTrackCount: Int = 1
    ) -> Int {
        let safeDur = max(1.0, durationSeconds)
        let safeMB = max(0.5, targetSizeMB)
        let totalBits = safeMB * 0.93 * 8.0 * 1024.0 * 1024.0
        let tracks = max(1, audioTrackCount)
        let audioBits = stripAudio ? 0.0 : Double(max(32, audioBitrateKbps)) * 1000.0 * safeDur * Double(tracks)
        let videoBitsPerSec = (totalBits - audioBits) / safeDur
        let kbps = Int((videoBitsPerSec / 1000.0).rounded())
        return max(250, min(80_000, kbps))
    }

    public nonisolated static func friendlyErrorMessage(
        stderrTail: String,
        exitCode: Int32,
        lang: AppLanguage
    ) -> String {
        let low = stderrTail.lowercased()
        if low.contains("moov atom not found") || low.contains("invalid data found") {
            return L10n.t("无法读取媒体文件：文件可能已损坏或不完整", "Cannot read media: file may be corrupted or incomplete", lang)
        }
        if low.contains("unknown encoder") || low.contains("encoder") && low.contains("not found") {
            return L10n.t("当前系统 FFmpeg 缺少所需编码器，请尝试更换编码格式", "Installed FFmpeg lacks the selected encoder; try another codec", lang)
        }
        if low.contains("subtitle encoding") || low.contains("could not find tag for codec") {
            return L10n.t("字幕或流格式与目标容器不兼容，可改为「移除字幕轨」后重试", "Subtitle or stream format incompatible with container; try stripping subtitles", lang)
        }
        if low.contains("no space left") || low.contains("not enough space") {
            return L10n.t("磁盘空间不足，请清理空间或更换输出目录", "Not enough disk space for output file", lang)
        }
        if low.contains("permission denied") {
            return L10n.t("没有写入权限，请选择其他输出目录", "Permission denied; choose another output folder", lang)
        }
        if low.contains("no such file") {
            return L10n.t("找不到源文件，可能已被移动或删除", "Source file not found; it may have been moved or deleted", lang)
        }
        let cleaned = stderrTail.replacingOccurrences(of: #"0x[0-9a-fA-F]+"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.isEmpty {
            return L10n.t("转码失败（退出码 \(exitCode)）", "Conversion failed (exit \(exitCode))", lang)
        }
        return String(cleaned.prefix(160))
    }

    public nonisolated static func preflightWarnings(
        items: [MediaConversionItem],
        options: MediaConversionOptions,
        lang: AppLanguage,
        availableEncoders: Set<String> = []
    ) -> [String] {
        var warnings: [String] = []
        let opts = sanitizeOptions(options)

        if let s = opts.trimStartSeconds, let e = opts.trimEndSeconds, e <= s {
            warnings.append(L10n.t(
                "裁切结束时间必须大于开始时间，请修正区间后再转换",
                "Trim end time must be greater than start time",
                lang
            ))
        }
        if opts.container == .webp && !availableEncoders.isEmpty
            && !availableEncoders.contains("libwebp") && !availableEncoders.contains("libwebp_anim") {
            warnings.append(L10n.t(
                "当前 FFmpeg 未编译 WebP 编码器，建议改用 GIF 或安装 Picktype 托管版 FFmpeg",
                "Installed FFmpeg lacks WebP encoding; use GIF or install Picktype's managed FFmpeg",
                lang
            ))
        }
        if opts.videoEncoder == .streamCopy && (opts.trimStartSeconds != nil || opts.trimEndSeconds != nil) {
            warnings.append(L10n.t(
                "无损换壳裁剪会对齐关键帧，起止时间可能偏移 1–2 秒",
                "Stream-copy trim snaps to keyframes and may shift by 1–2s",
                lang
            ))
        }
        if let targetH = opts.resolution.maxHeight, opts.avoidUpscaling,
           items.contains(where: { guard let p = $0.probe, let eff = effectiveDisplaySize(probe: p, extraRotation: opts.videoRotation) else { return false }; return min(eff.w, eff.h) < targetH }) {
            warnings.append(L10n.t(
                "部分视频低于目标分辨率，将自动保持原尺寸避免模糊",
                "Some clips are smaller than target resolution and won't be upscaled",
                lang
            ))
        }
        if opts.subtitleStrategy == .preserve && (opts.container == .mp4 || opts.container == .mov) {
            let hasBitmapSubs = items.contains { item in
                (item.probe?.subtitleCodecs ?? []).contains { !textSubtitleCodecs.contains($0.lowercased()) }
            }
            if hasBitmapSubs {
                warnings.append(L10n.t(
                    "部分 MKV 位图字幕无法封入 MP4/MOV，将自动跳过",
                    "Bitmap subtitles cannot be muxed into MP4/MOV and will be skipped",
                    lang
                ))
            }
        }
        if opts.container.isAnimatedImage && items.contains(where: { $0.probe != nil && $0.probe?.hasVideo == false }) {
            warnings.append(L10n.t(
                "纯音频文件无法转为动图，请选择 M4A / MP3 / FLAC 等音频格式",
                "Audio-only files cannot be converted to GIF/WebP; select an audio format",
                lang
            ))
        } else if !opts.container.isAudioOnly && !opts.container.isAnimatedImage && !items.isEmpty && items.allSatisfy({ $0.probe != nil && $0.probe?.hasVideo == false }) {
            warnings.append(L10n.t(
                "队列中仅含纯音频文件，建议切换为 M4A / FLAC / MP3",
                "Queue contains audio-only files; consider M4A / FLAC / MP3",
                lang
            ))
        }
        return warnings
    }

    public nonisolated static func effectiveDisplaySize(probe: MediaProbeInfo?, extraRotation: MediaVideoRotation = .none) -> (w: Int, h: Int)? {
        guard let w = probe?.width, let h = probe?.height, w > 0, h > 0 else { return nil }
        var effW = w
        var effH = h
        if let rot = probe?.rotationDegrees, abs(rot) % 180 == 90 {
            swap(&effW, &effH)
        }
        if extraRotation == .cw90 || extraRotation == .ccw90 {
            swap(&effW, &effH)
        }
        return (effW, effH)
    }

    // MARK: - Pure Helpers (Unit-Testable)

    public nonisolated static func collectSupportedInputs(from urls: [URL]) -> [URL] {
        let fm = FileManager.default
        var found: [URL] = []
        var seen: Set<String> = []

        func appendIfValid(_ fileURL: URL) {
            let ext = fileURL.pathExtension.lowercased()
            guard supportedInputExtensions.contains(ext) else { return }
            let path = fileURL.standardizedFileURL.path
            guard seen.insert(path).inserted else { return }
            found.append(fileURL)
        }

        for url in urls {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                if let enumerator = fm.enumerator(
                    at: url,
                    includingPropertiesForKeys: [.isRegularFileKey],
                    options: [.skipsHiddenFiles]
                ) {
                    for case let child as URL in enumerator {
                        appendIfValid(child)
                    }
                }
            } else {
                appendIfValid(url)
            }
        }
        return found.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    public nonisolated static func parseFPS(_ raw: String?) -> Double? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty, raw != "0/0" else {
            return nil
        }
        if raw.contains("/") {
            let parts = raw.split(separator: "/")
            guard parts.count == 2, let num = Double(parts[0]), let den = Double(parts[1]), den > 0 else {
                return nil
            }
            let val = num / den
            return val > 0 ? val : nil
        }
        if let val = Double(raw), val > 0 { return val }
        return nil
    }

    public nonisolated static func parseProbeJSON(_ data: Data, fileSizeBytes: Int64) -> MediaProbeInfo? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let format = root["format"] as? [String: Any] ?? [:]
        let streams = root["streams"] as? [[String: Any]] ?? []
        let chapters = root["chapters"] as? [[String: Any]] ?? []

        let duration = (format["duration"] as? String).flatMap(Double.init)
            ?? (format["duration"] as? Double)
            ?? 0
        let containerName = (format["format_name"] as? String) ?? ""
        let bitRate = (format["bit_rate"] as? String).flatMap(Int64.init)
        let sizeFromFormat = (format["size"] as? String).flatMap(Int64.init) ?? fileSizeBytes

        var videoCodec: String?
        var width: Int?
        var height: Int?
        var fps: Double?
        var rotationDegrees = 0
        var videoStreamIndex: Int? = nil
        var attachedPicStreamIndex: Int? = nil
        var videoOrdinal = 0
        var isHDR = false
        var bitDepth = 8
        var hasAttachedPic = false

        var audioCodec: String?
        var audioSampleRate: Int?
        var audioChannels: Int?
        var audioTrackCount = 0
        var audioTrackSummaries: [String] = []

        var subtitleTrackCount = 0
        var subtitleCodecs: [String] = []
        var textSubtitleStreamIndices: [Int] = []

        for stream in streams {
            let type = (stream["codec_type"] as? String) ?? ""
            let disposition = stream["disposition"] as? [String: Any] ?? [:]
            let isCover = (disposition["attached_pic"] as? Int) == 1
            if type == "video" {
                let currentVideoIdx = videoOrdinal
                videoOrdinal += 1
                if isCover {
                    hasAttachedPic = true
                    if attachedPicStreamIndex == nil {
                        attachedPicStreamIndex = currentVideoIdx
                    }
                    continue
                }
                if videoCodec == nil {
                    videoStreamIndex = currentVideoIdx
                    videoCodec = stream["codec_name"] as? String
                    width = stream["width"] as? Int
                    height = stream["height"] as? Int
                    fps = parseFPS(stream["avg_frame_rate"] as? String) ?? parseFPS(stream["r_frame_rate"] as? String)
                    if let tags = stream["tags"] as? [String: Any],
                       let rotStr = tags["rotate"] as? String,
                       let rotVal = Int(rotStr.trimmingCharacters(in: .whitespacesAndNewlines)) {
                        rotationDegrees = rotVal
                    }
                    if let sideData = stream["side_data_list"] as? [[String: Any]] {
                        for item in sideData {
                            if let rotNum = item["rotation"] as? Int {
                                rotationDegrees = rotNum
                                break
                            } else if let rotDbl = item["rotation"] as? Double {
                                rotationDegrees = Int(rotDbl.rounded())
                                break
                            } else if let rotStr = item["rotation"] as? String, let r = Double(rotStr) {
                                rotationDegrees = Int(r.rounded())
                                break
                            }
                        }
                    }
                    let transfer = ((stream["color_transfer"] as? String) ?? "").lowercased()
                    let primaries = ((stream["color_primaries"] as? String) ?? "").lowercased()
                    if transfer.contains("smpte2084") || transfer.contains("arib-std-b67") || primaries.contains("bt2020") {
                        isHDR = true
                    }
                    let pixFmt = ((stream["pix_fmt"] as? String) ?? "").lowercased()
                    let bitsRaw = (stream["bits_per_raw_sample"] as? String).flatMap(Int.init)
                        ?? (stream["bits_per_raw_sample"] as? Int)
                        ?? 0
                    if bitsRaw >= 10 || pixFmt.contains("10le") || pixFmt.contains("10be") || pixFmt.contains("p010") {
                        bitDepth = 10
                    } else if bitsRaw >= 12 || pixFmt.contains("12le") {
                        bitDepth = 12
                    }
                }
            } else if type == "audio" {
                audioTrackCount += 1
                let codec = (stream["codec_name"] as? String) ?? "audio"
                let ch = (stream["channels"] as? Int) ?? 0
                let tags = stream["tags"] as? [String: Any] ?? [:]
                let langTag = (tags["language"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                var summary = codec.uppercased()
                if ch > 0 { summary += " \(ch)ch" }
                if !langTag.isEmpty && langTag != "und" { summary += " (\(langTag))" }
                audioTrackSummaries.append(summary)

                if audioCodec == nil {
                    audioCodec = stream["codec_name"] as? String
                    audioSampleRate = (stream["sample_rate"] as? String).flatMap(Int.init) ?? (stream["sample_rate"] as? Int)
                    audioChannels = stream["channels"] as? Int
                }
            } else if type == "subtitle" {
                let subIdx = subtitleTrackCount
                subtitleTrackCount += 1
                if let subCodec = stream["codec_name"] as? String, !subCodec.isEmpty {
                    let lower = subCodec.lowercased()
                    subtitleCodecs.append(lower)
                    if textSubtitleCodecs.contains(lower) {
                        textSubtitleStreamIndices.append(subIdx)
                    }
                }
            }
        }

        return MediaProbeInfo(
            durationSeconds: max(0, duration),
            fileSizeBytes: max(0, sizeFromFormat),
            containerName: containerName,
            videoCodec: videoCodec,
            width: width,
            height: height,
            fps: fps,
            rotationDegrees: rotationDegrees,
            videoStreamIndex: videoStreamIndex,
            attachedPicStreamIndex: attachedPicStreamIndex,
            isHDR: isHDR,
            bitDepth: bitDepth,
            audioCodec: audioCodec,
            audioSampleRate: audioSampleRate,
            audioChannels: audioChannels,
            bitRate: bitRate,
            audioTrackCount: audioTrackCount,
            audioTrackSummaries: audioTrackSummaries,
            subtitleTrackCount: subtitleTrackCount,
            subtitleCodecs: subtitleCodecs,
            textSubtitleStreamIndices: textSubtitleStreamIndices,
            hasAttachedPic: hasAttachedPic,
            chapterCount: chapters.count
        )
    }

    public nonisolated static func parseProgressChunk(
        _ text: String,
        totalDurationSeconds: Double
    ) -> (progress: Double, speed: String, etaSeconds: Double?)? {
        let lines = text.components(separatedBy: .newlines)
        var outTimeUs: Double?
        var speedStr: String?
        var speedMultiplier: Double?
        var isEnd = false

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasPrefix("out_time_us=") {
                let raw = String(trimmed.dropFirst("out_time_us=".count))
                if let val = Double(raw), val >= 0 { outTimeUs = val }
            } else if trimmed.hasPrefix("out_time_ms=") && outTimeUs == nil {
                let raw = String(trimmed.dropFirst("out_time_ms=".count))
                if let val = Double(raw), val >= 0 { outTimeUs = val }
            } else if trimmed.hasPrefix("speed=") {
                let raw = String(trimmed.dropFirst("speed=".count)).trimmingCharacters(in: .whitespaces)
                if !raw.isEmpty && raw != "N/A" {
                    speedStr = raw
                    let cleaned = raw.replacingOccurrences(of: "x", with: "")
                    speedMultiplier = Double(cleaned)
                }
            } else if trimmed == "progress=end" {
                isEnd = true
            }
        }

        if isEnd {
            return (1.0, speedStr ?? "—", 0)
        }
        guard let outTimeUs else { return nil }
        let outSec = outTimeUs / 1_000_000.0
        guard totalDurationSeconds > 0 else {
            return (0, speedStr ?? "—", nil)
        }
        let prog = min(0.999, max(0.0, outSec / totalDurationSeconds))
        let eta: Double? = {
            guard let m = speedMultiplier, m > 0.01 else { return nil }
            let remaining = max(0, totalDurationSeconds - outSec)
            return remaining / m
        }()
        return (prog, speedStr ?? "—", eta)
    }

    public nonisolated static func estimateOutputBytes(probe: MediaProbeInfo?, options: MediaConversionOptions) -> Int64? {
        guard let probe, probe.durationSeconds > 0 else { return nil }
        let start = max(0, options.trimStartSeconds ?? 0)
        let end = options.trimEndSeconds.map { min(probe.durationSeconds, $0) } ?? probe.durationSeconds
        let effectiveDuration = max(0.5, end - start)

        if options.videoEncoder == .streamCopy && options.audioCodec == .copy {
            let ratio = min(1.0, effectiveDuration / max(0.5, probe.durationSeconds))
            return Int64(Double(probe.fileSizeBytes) * ratio)
        }

        var bitsPerSecond: Double = 0
        if !options.container.isAudioOnly && !options.container.isAnimatedImage && options.videoEncoder != .none {
            switch options.qualityMode {
            case .vbr, .cbr:
                bitsPerSecond += max(0.2, options.videoBitrateMbps) * 1_000_000.0
            case .targetSize:
                let kbps = computeTargetVideoBitrateKbps(
                    targetSizeMB: options.targetSizeMB,
                    durationSeconds: effectiveDuration,
                    audioBitrateKbps: options.audioBitrateKbps,
                    stripAudio: options.stripAudio || options.audioCodec == .none
                )
                bitsPerSecond += Double(kbps) * 1_000.0
            case .crf:
                let baseMbps: Double = switch options.resolution {
                case .p2160: 14.0
                case .p1080: 5.5
                case .p720: 3.0
                case .p480: 1.5
                case .original, .custom:
                    (probe.height ?? 1080) >= 1800 ? 12.0 : ((probe.height ?? 1080) >= 900 ? 5.0 : 2.5)
                }
                let qFactor = pow(0.89, Double(options.crfValue - 23))
                let codecFactor: Double = (options.videoEncoder == .hevcHardware || options.videoEncoder == .cpuX265) ? 0.68
                    : (options.videoEncoder == .cpuAV1 ? 0.55 : (options.videoEncoder == .proResHardware ? 4.5 : 1.0))
                bitsPerSecond += baseMbps * qFactor * codecFactor * 1_000_000.0
            }
        } else if options.container == .gif {
            bitsPerSecond += 2_200_000.0
        } else if options.container == .webp {
            bitsPerSecond += 900_000.0
        }

        if !options.stripAudio && !options.container.isAnimatedImage && options.audioCodec != .none {
            switch options.audioCodec {
            case .flac: bitsPerSecond += 900_000.0
            case .pcm: bitsPerSecond += 1_411_000.0
            case .copy: bitsPerSecond += 192_000.0
            case .aac, .mp3, .opus, .vorbis, .none:
                bitsPerSecond += Double(max(32, options.audioBitrateKbps)) * 1_000.0
            }
        }

        let estimated = Int64((bitsPerSecond / 8.0) * effectiveDuration)
        return max(1024, estimated)
    }

    public nonisolated static func buildFFmpegArguments(
        inputURL: URL,
        outputURL: URL,
        options: MediaConversionOptions,
        probe: MediaProbeInfo?,
        availableEncoders: Set<String>,
        availableFilters: Set<String> = [],
        loudnormMeasuredFilter: String? = nil
    ) -> [String] {
        let opts = sanitizeOptions(options)
        var args: [String] = ["-hide_banner", "-y", "-nostats", "-progress", "pipe:1"]

        let startTrim = max(0, opts.trimStartSeconds ?? 0)
        // Trim before input for fast keyframe seek when start is provided
        if let start = opts.trimStartSeconds, start > 0 {
            args.append(contentsOf: ["-ss", String(format: "%.3f", start)])
        }
        args.append(contentsOf: ["-i", inputURL.path])
        if let end = opts.trimEndSeconds, end > 0, end > startTrim {
            args.append(contentsOf: ["-t", String(format: "%.3f", end - startTrim)])
        }

        let effectiveDuration: Double = {
            let srcDur = probe?.durationSeconds ?? 0
            if let end = opts.trimEndSeconds, end > startTrim {
                return max(1.0, end - startTrim)
            }
            if srcDur > startTrim {
                return max(1.0, srcDur - startTrim)
            }
            return max(1.0, srcDur)
        }()

        // Helper for post-rotation orientation-aware scaling without upscaling low-res sources
        var scaleApplied = false
        func appendScaleFilter(into filters: inout [String], flags: String? = nil) {
            let suffix = flags.map { ":flags=\($0)" } ?? ""
            if let targetH = opts.resolution.maxHeight {
                if let eff = effectiveDisplaySize(probe: probe, extraRotation: opts.videoRotation) {
                    let shortEdge = min(eff.w, eff.h)
                    if opts.avoidUpscaling && shortEdge <= targetH {
                        return
                    }
                    if eff.h > eff.w {
                        filters.append("scale=\(targetH):-2\(suffix)")
                    } else {
                        filters.append("scale=-2:\(targetH)\(suffix)")
                    }
                    scaleApplied = true
                } else {
                    filters.append("scale=-2:\(targetH)\(suffix)")
                    scaleApplied = true
                }
            } else if opts.resolution == .custom {
                let cw = max(64, (opts.customWidth / 2) * 2)
                let ch = max(64, (opts.customHeight / 2) * 2)
                filters.append("scale=\(cw):\(ch):force_original_aspect_ratio=decrease,pad=ceil(iw/2)*2:ceil(ih/2)*2")
                scaleApplied = true
            }
        }

        // Animated GIF / WebP
        if opts.container == .gif {
            var filters: [String] = []
            if let rot = opts.videoRotation.ffmpegFilter { filters.append(rot) }
            if opts.flipHorizontal { filters.append("hflip") }
            filters.append("fps=\(opts.frameRate.numericFPS ?? 15)")
            appendScaleFilter(into: &filters, flags: "lanczos")
            let prefix = filters.joined(separator: ",")
            args.append(contentsOf: [
                "-vf", "\(prefix),split[s0][s1];[s0]palettegen=max_colors=\(opts.gifColors):stats_mode=diff[p];[s1][p]paletteuse=dither=bayer:bayer_scale=3",
                "-loop", "\(max(0, opts.gifLoopCount))",
                "-an",
                outputURL.path
            ])
            return args
        }

        if opts.container == .webp {
            var filters: [String] = []
            if let rot = opts.videoRotation.ffmpegFilter { filters.append(rot) }
            if opts.flipHorizontal { filters.append("hflip") }
            if let fps = opts.frameRate.numericFPS { filters.append("fps=\(fps)") }
            appendScaleFilter(into: &filters, flags: "lanczos")
            if !filters.isEmpty { args.append(contentsOf: ["-vf", filters.joined(separator: ",")]) }
            let webpEncoder = availableEncoders.contains("libwebp_anim") ? "libwebp_anim" : "libwebp"
            args.append(contentsOf: ["-c:v", webpEncoder, "-lossless", "0", "-q:v", "\(opts.webpQuality)", "-loop", "\(max(0, opts.gifLoopCount))", "-an", outputURL.path])
            return args
        }

        let isKnownAudioOnlySource = (probe != nil && probe?.hasVideo == false)

        // Audio-only container or audio-only input handling (preserve album cover art when present & supported)
        if opts.container.isAudioOnly || opts.videoEncoder == .none || isKnownAudioOnlySource {
            let keepCover = (opts.container.isAudioOnly || opts.container.supportsCoverArt)
                && opts.preserveCoverArt
                && opts.container.supportsCoverArt
                && (probe?.hasAttachedPic == true)
            if keepCover {
                let picIdx = probe?.attachedPicStreamIndex ?? 0
                args.append(contentsOf: [
                    "-map", "0:a:0",
                    "-map", "0:v:\(picIdx)",
                    "-c:v", "copy",
                    "-disposition:v:0", "attached_pic",
                    "-map_metadata", "0",
                ])
            } else {
                args.append("-vn")
                if opts.preserveChapters {
                    args.append(contentsOf: ["-map_metadata", "0"])
                }
            }
        } else {
            // Explicit multi-track & metadata mapping for video outputs
            if let vIdx = probe?.videoStreamIndex {
                args.append(contentsOf: ["-map", "0:v:\(vIdx)"])
            } else {
                args.append(contentsOf: ["-map", "0:v:0?"])
            }
            if !(opts.stripAudio || opts.audioCodec == .none) {
                args.append(contentsOf: ["-map", opts.preserveAllAudioTracks ? "0:a?" : "0:a:0?"])
            }
            if opts.subtitleStrategy == .preserve, let probe, probe.subtitleTrackCount > 0 {
                if opts.container == .mkv {
                    args.append(contentsOf: ["-map", "0:s?", "-c:s", "copy"])
                } else if opts.container == .mp4 || opts.container == .mov {
                    let textIndices: [Int] = {
                        if !probe.textSubtitleStreamIndices.isEmpty {
                            return probe.textSubtitleStreamIndices
                        }
                        return probe.subtitleCodecs.enumerated().compactMap { idx, codec in
                            textSubtitleCodecs.contains(codec.lowercased()) ? idx : nil
                        }
                    }()
                    if !textIndices.isEmpty {
                        for idx in textIndices {
                            args.append(contentsOf: ["-map", "0:s:\(idx)"])
                        }
                        args.append(contentsOf: ["-c:s", "mov_text"])
                    }
                }
            }
            if opts.preserveChapters {
                args.append(contentsOf: ["-map_metadata", "0", "-map_chapters", "0"])
            }

            if opts.videoEncoder == .streamCopy {
                args.append(contentsOf: ["-c:v", "copy"])
            } else {
                var vFilters: [String] = []
                if let rot = opts.videoRotation.ffmpegFilter { vFilters.append(rot) }
                if opts.flipHorizontal { vFilters.append("hflip") }
                appendScaleFilter(into: &vFilters)
                if !scaleApplied {
                    if let w = probe?.width, let h = probe?.height, (w % 2 != 0 || h % 2 != 0) {
                        vFilters.append("scale=trunc(iw/2)*2:trunc(ih/2)*2")
                    }
                }
                if let fps = opts.frameRate.numericFPS {
                    vFilters.append("fps=\(fps)")
                }
                if opts.hdrToSDR && (probe?.isHDR ?? true) {
                    if availableFilters.contains("zscale") {
                        vFilters.append("zscale=t=linear:npl=100,format=gbrpf32le,zscale=p=bt709,tonemap=tonemap=hable:desat=0,zscale=t=bt709:m=bt709:r=tv,format=yuv420p")
                    } else if availableFilters.isEmpty || availableFilters.contains("colorspace") {
                        vFilters.append("colorspace=all=bt709:iall=bt2020:fast=1,format=yuv420p")
                    } else {
                        vFilters.append("format=yuv420p")
                    }
                }
                if !vFilters.isEmpty {
                    args.append(contentsOf: ["-vf", vFilters.joined(separator: ",")])
                }

                let resolvedCodec: String = {
                    switch opts.videoEncoder {
                    case .autoHardware:
                        if opts.container == .webm {
                            return availableEncoders.contains("libvpx-vp9") ? "libvpx-vp9" : "libx264"
                        }
                        return availableEncoders.contains("h264_videotoolbox") ? "h264_videotoolbox" : "libx264"
                    case .hevcHardware:
                        return availableEncoders.contains("hevc_videotoolbox") ? "hevc_videotoolbox" : "libx265"
                    case .proResHardware:
                        return availableEncoders.contains("prores_videotoolbox") ? "prores_videotoolbox" : "prores_ks"
                    case .vp9:
                        return "libvpx-vp9"
                    case .cpuX264:
                        return "libx264"
                    case .cpuX265:
                        return "libx265"
                    case .cpuAV1:
                        return availableEncoders.contains("libsvtav1") ? "libsvtav1" : "libx265"
                    case .streamCopy, .none:
                        return "copy"
                    }
                }()

                args.append(contentsOf: ["-c:v", resolvedCodec])
                let isHW = resolvedCodec.hasSuffix("_videotoolbox")
                let isProRes = resolvedCodec.hasPrefix("prores")
                let clampedMbps = max(0.5, min(80.0, opts.videoBitrateMbps))
                let effectiveAudioTracks = opts.preserveAllAudioTracks ? max(1, probe?.audioTrackCount ?? 1) : 1
                let targetKbps: Int = {
                    if opts.qualityMode == .targetSize {
                        return computeTargetVideoBitrateKbps(
                            targetSizeMB: opts.targetSizeMB,
                            durationSeconds: effectiveDuration,
                            audioBitrateKbps: opts.audioBitrateKbps,
                            stripAudio: opts.stripAudio || opts.audioCodec == .none,
                            audioTrackCount: effectiveAudioTracks
                        )
                    }
                    return Int((clampedMbps * 1000).rounded())
                }()

                if isProRes {
                    args.append(contentsOf: ["-profile:v", "2"])
                } else if isHW {
                    switch opts.qualityMode {
                    case .crf:
                        #if arch(x86_64)
                        // VideoToolbox -q:v is unsupported on many Intel Macs; map CRF to VBR bitrate.
                        let baseKbps = ((probe?.height ?? 1080) >= 1800 ? 12_000.0 : ((probe?.height ?? 1080) >= 900 ? 5_500.0 : 2_800.0))
                        let crfFactor = pow(0.89, Double(opts.crfValue - 23))
                        let vbrKbps = max(500, min(60_000, Int((baseKbps * crfFactor).rounded())))
                        args.append(contentsOf: ["-b:v", "\(vbrKbps)k", "-maxrate", "\(Int(Double(vbrKbps) * 1.4))k", "-bufsize", "\(vbrKbps * 2)k"])
                        #else
                        let q = max(35, min(92, 100 - (opts.crfValue - 14) * 3))
                        args.append(contentsOf: ["-q:v", "\(q)"])
                        #endif
                    case .vbr:
                        args.append(contentsOf: ["-b:v", "\(targetKbps)k", "-maxrate", "\(Int(Double(targetKbps) * 1.4))k", "-bufsize", "\(targetKbps * 2)k"])
                    case .targetSize:
                        args.append(contentsOf: ["-b:v", "\(targetKbps)k", "-maxrate", "\(Int(Double(targetKbps) * 1.2))k", "-bufsize", "\(targetKbps * 2)k"])
                    case .cbr:
                        args.append(contentsOf: ["-constant_bit_rate", "1", "-b:v", "\(targetKbps)k", "-minrate", "\(targetKbps)k", "-maxrate", "\(targetKbps)k", "-bufsize", "\(targetKbps)k"])
                    }
                    if resolvedCodec == "hevc_videotoolbox" {
                        if opts.container == .mp4 || opts.container == .mov {
                            args.append(contentsOf: ["-tag:v", "hvc1"])
                        }
                        if (probe?.bitDepth ?? 8) >= 10 && !opts.hdrToSDR {
                            args.append(contentsOf: ["-profile:v", "main10", "-pix_fmt", "p010le"])
                        }
                    } else if resolvedCodec == "h264_videotoolbox" && (probe?.bitDepth ?? 8) >= 10 && !opts.hdrToSDR {
                        args.append(contentsOf: ["-pix_fmt", "yuv420p"])
                    }
                } else {
                    switch opts.qualityMode {
                    case .crf:
                        args.append(contentsOf: ["-crf", "\(max(14, min(38, opts.crfValue)))"])
                        if resolvedCodec == "libvpx-vp9" { args.append(contentsOf: ["-b:v", "0"]) }
                    case .vbr:
                        args.append(contentsOf: ["-b:v", "\(targetKbps)k"])
                    case .targetSize:
                        args.append(contentsOf: ["-b:v", "\(targetKbps)k", "-maxrate", "\(Int(Double(targetKbps) * 1.2))k", "-bufsize", "\(targetKbps * 2)k"])
                    case .cbr:
                        args.append(contentsOf: ["-b:v", "\(targetKbps)k", "-minrate", "\(targetKbps)k", "-maxrate", "\(targetKbps)k", "-bufsize", "\(targetKbps)k"])
                    }
                    if resolvedCodec == "libx264" || resolvedCodec == "libx265" {
                        args.append(contentsOf: ["-preset", "medium"])
                    } else if resolvedCodec == "libsvtav1" {
                        args.append(contentsOf: ["-preset", "6"])
                    }
                }

                // Preserve 10-bit depth on x265 when source is 10-bit and not tone-mapping to SDR.
                if !opts.hdrToSDR {
                    if resolvedCodec == "libx265" && (probe?.bitDepth ?? 8) >= 10 {
                        args.append(contentsOf: ["-pix_fmt", "yuv420p10le"])
                    } else if resolvedCodec == "libx264" || resolvedCodec == "libx265" {
                        args.append(contentsOf: ["-pix_fmt", "yuv420p"])
                    }
                }
            }
        }

        // Audio handling
        if opts.stripAudio || opts.audioCodec == .none {
            args.append("-an")
        } else if opts.audioCodec == .copy {
            args.append(contentsOf: ["-c:a", "copy"])
        } else {
            let acName: String = switch opts.audioCodec {
            case .aac: availableEncoders.contains("aac_at") ? "aac_at" : "aac"
            case .mp3: "libmp3lame"
            case .flac: "flac"
            case .opus: "libopus"
            case .vorbis:
                (availableEncoders.isEmpty || availableEncoders.contains("libvorbis")) ? "libvorbis" : "libopus"
            case .pcm: "pcm_s16le"
            case .copy, .none: "copy"
            }
            args.append(contentsOf: ["-c:a", acName])
            if opts.audioCodec == .aac || opts.audioCodec == .mp3 || opts.audioCodec == .opus || opts.audioCodec == .vorbis {
                args.append(contentsOf: ["-b:a", "\(max(32, min(512, opts.audioBitrateKbps)))k"])
            }

            // Determine safe output sample rate (prevents loudnorm 192 kHz crash on aac_at/flac & libopus 44.1 kHz crash).
            var targetSR: Int? = opts.audioSampleRate > 0 ? opts.audioSampleRate : nil
            if opts.loudnessNormalize && targetSR == nil {
                let rawSR = probe?.audioSampleRate ?? 48_000
                switch acName {
                case "aac_at", "aac", "libmp3lame", "libopus":
                    targetSR = min(48_000, max(16_000, rawSR))
                case "flac":
                    targetSR = min(96_000, max(16_000, rawSR))
                default:
                    targetSR = rawSR
                }
            }
            if acName == "libopus" {
                let checkSR = targetSR ?? probe?.audioSampleRate ?? 48_000
                let validOpusRates = [8000, 12000, 16000, 24000, 48000]
                if !validOpusRates.contains(checkSR) {
                    if checkSR > 24000 { targetSR = 48000 }
                    else if checkSR > 16000 { targetSR = 24000 }
                    else if checkSR > 12000 { targetSR = 16000 }
                    else if checkSR > 8000 { targetSR = 12000 }
                    else { targetSR = 8000 }
                }
            }
            if let sr = targetSR {
                args.append(contentsOf: ["-ar", "\(sr)"])
            }
            if opts.audioChannels > 0 {
                args.append(contentsOf: ["-ac", "\(opts.audioChannels)"])
            }
            var aFilters: [String] = []
            if opts.voiceDenoise {
                aFilters.append("highpass=f=80,afftdn=nf=-25")
            }
            if opts.loudnessNormalize {
                if let measured = loudnormMeasuredFilter, !measured.isEmpty {
                    aFilters.append(measured)
                } else {
                    aFilters.append("loudnorm=I=-16:TP=-1.5:LRA=11")
                }
            }
            if !aFilters.isEmpty {
                args.append(contentsOf: ["-af", aFilters.joined(separator: ",")])
            }
        }

        if opts.container == .mp4 || opts.container == .mov {
            args.append(contentsOf: ["-movflags", "+faststart"])
        }

        args.append(outputURL.path)
        return args
    }

    public nonisolated static func resolveOutputURL(
        for inputURL: URL,
        options: MediaConversionOptions,
        reservedPaths: Set<String> = []
    ) -> URL {
        let fm = FileManager.default
        let dir: URL = {
            let raw = options.outputDirectory.trimmingCharacters(in: .whitespacesAndNewlines)
            if !raw.isEmpty {
                let expanded = (raw as NSString).expandingTildeInPath
                let custom = URL(fileURLWithPath: expanded, isDirectory: true)
                try? fm.createDirectory(at: custom, withIntermediateDirectories: true)
                return custom
            }
            return inputURL.deletingLastPathComponent()
        }()
        let stem = inputURL.deletingPathExtension().lastPathComponent
        let ext = options.container.fileExtension
        func isTaken(_ url: URL) -> Bool {
            let std = url.standardizedFileURL.path
            return std == inputURL.standardizedFileURL.path
                || fm.fileExists(atPath: url.path)
                || reservedPaths.contains(std)
        }
        var candidate = dir.appendingPathComponent("\(stem).\(ext)")
        if isTaken(candidate) {
            candidate = dir.appendingPathComponent("\(stem)_converted.\(ext)")
            var idx = 2
            while isTaken(candidate) {
                candidate = dir.appendingPathComponent("\(stem)_converted_\(idx).\(ext)")
                idx += 1
            }
        }
        return candidate
    }

    // MARK: - Queue Management

    public func addInputs(_ urls: [URL]) {
        let valid = Self.collectSupportedInputs(from: urls)
        appendCollectedInputs(valid)
    }

    public func addInputsAsync(_ urls: [URL], onComplete: (@MainActor () -> Void)? = nil) {
        guard !urls.isEmpty else {
            onComplete?()
            return
        }
        let hasDirectory = urls.contains { url in
            (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        }
        if !hasDirectory {
            addInputs(urls)
            onComplete?()
            return
        }
        Task.detached(priority: .userInitiated) {
            let valid = Self.collectSupportedInputs(from: urls)
            await MainActor.run { [weak self] in
                self?.appendCollectedInputs(valid)
                onComplete?()
            }
        }
    }

    private func appendCollectedInputs(_ valid: [URL]) {
        guard !valid.isEmpty else { return }
        let existingPaths = Set(items.map { $0.inputURL.standardizedFileURL.path })
        var addedIDs: [(UUID, URL)] = []
        for url in valid {
            let path = url.standardizedFileURL.path
            guard !existingPaths.contains(path) else { continue }
            let item = MediaConversionItem(inputURL: url, status: ffprobePath != nil ? .probing : .queued)
            items.append(item)
            addedIDs.append((item.id, url))
        }
        if let fp = ffprobePath {
            for (id, url) in addedIDs {
                Task.detached(priority: .utility) {
                    let probe = Self.runProbe(ffprobePath: fp, fileURL: url)
                    let thumbData: Data? = (probe?.hasVideo == true) ? await Self.generateVideoThumbnail(at: url) : nil
                    await MainActor.run { [weak self] in
                        guard let self, let idx = self.items.firstIndex(where: { $0.id == id }) else { return }
                        self.items[idx].probe = probe
                        self.items[idx].thumbnailImageData = thumbData
                        if case .probing = self.items[idx].status {
                            self.items[idx].status = .queued
                        }
                    }
                }
            }
        }
    }

    public func removeItem(id: UUID) {
        if let idx = items.firstIndex(where: { $0.id == id }), items[idx].status.isBusy {
            cancelItem(id: id)
        }
        items.removeAll { $0.id == id }
    }

    public func clearCompleted() {
        items.removeAll {
            switch $0.status {
            case .completed, .cancelled, .failed: true
            default: false
            }
        }
    }

    public func clearAll() {
        cancelAll()
        items.removeAll()
    }

    public func cancelItem(id: UUID) {
        cancelledItemIDs.insert(id)
        if let idx = items.firstIndex(where: { $0.id == id }) {
            if items[idx].status.isBusy {
                activeProcesses[id]?.terminate()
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
        runTask?.cancel()
        for proc in activeProcesses.values {
            proc.terminate()
        }
        activeProcesses.removeAll()
        isRunning = false
        for idx in items.indices {
            if case .converting = items[idx].status { items[idx].status = .cancelled }
            else if case .probing = items[idx].status { items[idx].status = .queued }
        }
    }

    public func shutdownSynchronously() {
        for proc in activeProcesses.values {
            proc.terminate()
        }
        activeProcesses.removeAll()
    }

    public func startConversion(options: MediaConversionOptions, playSound: Bool) {
        guard !isRunning else { return }
        if ffmpegPath == nil { refreshToolAvailability() }
        guard let ffmpeg = ffmpegPath else {
            DiagnosticSessionStore.shared.record(
                level: .error,
                domain: .meetingAndTools,
                source: "MediaConverterService",
                message: "FFmpeg not found; cannot start media conversion"
            )
            return
        }
        let targetIDs = items.compactMap { item -> UUID? in
            switch item.status {
            case .queued, .failed, .cancelled: return item.id
            default: return nil
            }
        }
        guard !targetIDs.isEmpty else { return }

        let safeOptions = Self.sanitizeOptions(options)
        let activeLang = L10n.currentLanguage
        cancelledItemIDs.removeAll()
        isRunning = true
        let encoders = availableEncoders
        let filters = availableFilters
        let blueprint = PipelineBlueprintFactory.mediaConvert(
            options: safeOptions,
            ffmpegReady: true,
            hwAccelReady: encoders.contains("h264_videotoolbox"),
            lang: activeLang
        )
        telemetry?.beginRun(.mediaConvert, blueprint: blueprint, inputCount: targetIDs.count)

        let maxWorkers = min(max(1, safeOptions.maxConcurrency), 2)

        runTask = Task { [weak self] in
            guard let self else { return }
            var completedCount = 0

            let processOne: @MainActor (UUID) async -> Bool = { itemID in
                if Task.isCancelled || self.cancelledItemIDs.contains(itemID) { return false }
                guard let idx = self.items.firstIndex(where: { $0.id == itemID }) else { return false }
                let inputURL = self.items[idx].inputURL
                let probe = self.items[idx].probe

                // Fail fast on invalid trim range, missing WebP encoder, or audio-only -> animated image.
                if let s = safeOptions.trimStartSeconds, let e = safeOptions.trimEndSeconds, e <= s {
                    self.items[idx].status = .failed(L10n.t("裁切结束时间必须大于开始时间", "Trim end time must be greater than start time", activeLang))
                    return false
                }
                if safeOptions.container == .webp && !encoders.isEmpty
                    && !encoders.contains("libwebp") && !encoders.contains("libwebp_anim") {
                    self.items[idx].status = .failed(L10n.t(
                        "当前 FFmpeg 缺少 WebP 编码器，请改用 GIF 或安装托管版 FFmpeg",
                        "Installed FFmpeg lacks WebP encoding; use GIF or Picktype's managed FFmpeg",
                        activeLang
                    ))
                    return false
                }
                if safeOptions.container.isAnimatedImage && probe != nil && probe?.hasVideo == false {
                    self.items[idx].status = .failed(L10n.t(
                        "纯音频文件无法转为动图，请选择 M4A / MP3 / FLAC 等音频格式",
                        "Audio-only files cannot be converted to GIF/WebP; choose an audio format",
                        activeLang
                    ))
                    return false
                }

                let outputURL = Self.resolveOutputURL(for: inputURL, options: safeOptions, reservedPaths: self.reservedOutputPaths)
                let reservedKey = outputURL.standardizedFileURL.path
                self.reservedOutputPaths.insert(reservedKey)
                defer { self.reservedOutputPaths.remove(reservedKey) }
                let startTime = CFAbsoluteTimeGetCurrent()

                self.items[idx].outputURL = outputURL
                self.items[idx].status = .converting(progress: 0, speed: "—", etaSeconds: nil)
                self.telemetry?.enterStage(.mediaConvert, stage: .mediaProbe, blueprint: blueprint, progress: 0.1, detail: inputURL.lastPathComponent)
                if safeOptions.trimStartSeconds != nil || safeOptions.trimEndSeconds != nil {
                    self.telemetry?.enterStage(.mediaConvert, stage: .mediaTrim, blueprint: blueprint, progress: 0.2, detail: inputURL.lastPathComponent)
                }

                // Optional two-pass broadcast loudness analysis (cancellable, trim & denoise aware)
                var measuredLoudnorm: String? = nil
                if safeOptions.loudnessNormalize && safeOptions.loudnessTwoPass && !safeOptions.stripAudio && safeOptions.audioCodec != .copy && safeOptions.audioCodec != .none {
                    self.items[idx].status = .converting(progress: 0.02, speed: L10n.t("响度分析…", "Analyzing…", activeLang), etaSeconds: nil)
                    measuredLoudnorm = await self.measureLoudnessStatsCancellable(
                        itemID: itemID,
                        ffmpegPath: ffmpeg,
                        inputURL: inputURL,
                        trimStart: safeOptions.trimStartSeconds,
                        trimEnd: safeOptions.trimEndSeconds,
                        voiceDenoise: safeOptions.voiceDenoise
                    )
                }

                if Task.isCancelled || self.cancelledItemIDs.contains(itemID) {
                    if let cur = self.items.firstIndex(where: { $0.id == itemID }) {
                        self.items[cur].status = .cancelled
                    }
                    return false
                }

                self.telemetry?.enterStage(.mediaConvert, stage: .mediaTranscode, blueprint: blueprint, progress: 0.05, detail: inputURL.lastPathComponent)
                let totalDuration = max(0, (safeOptions.trimEndSeconds ?? probe?.durationSeconds ?? 0) - max(0, safeOptions.trimStartSeconds ?? 0))
                let effectiveDuration = totalDuration > 0 ? totalDuration : (probe?.durationSeconds ?? 0)

                // Use 2-pass GIF palettegen for clips > 15s to prevent multi-GB RAM spikes in single-pass split.
                let result: (exitCode: Int32, stderrTail: String)
                if safeOptions.container == .gif && effectiveDuration > 15.0 {
                    result = await self.runTwoPassGIF(
                        itemID: itemID,
                        ffmpegPath: ffmpeg,
                        inputURL: inputURL,
                        outputURL: outputURL,
                        options: safeOptions,
                        probe: probe,
                        totalDurationSeconds: effectiveDuration
                    )
                } else {
                    let args = Self.buildFFmpegArguments(
                        inputURL: inputURL,
                        outputURL: outputURL,
                        options: safeOptions,
                        probe: probe,
                        availableEncoders: encoders,
                        availableFilters: filters,
                        loudnormMeasuredFilter: measuredLoudnorm
                    )
                    result = await self.runSingleFFmpeg(
                        itemID: itemID,
                        ffmpegPath: ffmpeg,
                        args: args,
                        totalDurationSeconds: effectiveDuration
                    )
                }

                guard let postIdx = self.items.firstIndex(where: { $0.id == itemID }) else { return false }
                let elapsedMs = Int(((CFAbsoluteTimeGetCurrent() - startTime) * 1000).rounded())

                if self.cancelledItemIDs.contains(itemID) || Task.isCancelled {
                    try? FileManager.default.removeItem(at: outputURL)
                    self.items[postIdx].status = .cancelled
                    return false
                } else if result.exitCode == 0 {
                    self.telemetry?.enterStage(.mediaConvert, stage: .mediaMux, blueprint: blueprint, progress: 0.95, detail: outputURL.lastPathComponent)
                    let outSize = (try? FileManager.default.attributesOfItem(atPath: outputURL.path)[.size] as? NSNumber)?.int64Value ?? 0
                    self.items[postIdx].status = .completed(outputURL: outputURL, outputSizeBytes: outSize, elapsedMs: elapsedMs)
                    DiagnosticSessionStore.shared.record(
                        level: .info,
                        domain: .meetingAndTools,
                        source: "MediaConverterService",
                        message: "Converted \(inputURL.lastPathComponent) → \(outputURL.lastPathComponent) in \(elapsedMs) ms"
                    )
                    if safeOptions.sendToSubtitlesAfterConvert {
                        self.onCompletedItem?(outputURL)
                    }
                    return true
                } else {
                    let friendly = Self.friendlyErrorMessage(stderrTail: result.stderrTail, exitCode: result.exitCode, lang: activeLang)
                    self.items[postIdx].status = .failed(friendly)
                    DiagnosticSessionStore.shared.record(
                        level: .error,
                        domain: .meetingAndTools,
                        source: "MediaConverterService",
                        message: "Conversion failed for \(inputURL.lastPathComponent)",
                        detail: result.stderrTail
                    )
                    return false
                }
            }

            if maxWorkers == 1 || targetIDs.count == 1 {
                for id in targetIDs {
                    if await processOne(id) { completedCount += 1 }
                }
            } else {
                var nextIdx = 0
                await withTaskGroup(of: Bool.self) { group in
                    for _ in 0..<min(maxWorkers, targetIDs.count) {
                        let id = targetIDs[nextIdx]
                        nextIdx += 1
                        group.addTask { await processOne(id) }
                    }
                    for await ok in group {
                        if ok { completedCount += 1 }
                        if nextIdx < targetIDs.count && !Task.isCancelled {
                            let id = targetIDs[nextIdx]
                            nextIdx += 1
                            group.addTask { await processOne(id) }
                        }
                    }
                }
            }

            self.isRunning = false
            self.activeProcesses.removeAll()
            if completedCount > 0 {
                self.telemetry?.finishRun(.mediaConvert, blueprint: blueprint, outputCount: completedCount)
                SoundFeedbackService.shared.play(.ocrComplete, enabled: playSound)
            } else if !self.cancelledItemIDs.isEmpty {
                self.telemetry?.reset(.mediaConvert)
            } else {
                self.telemetry?.failStage(.mediaConvert, stage: .mediaTranscode, message: L10n.now("转码失败", "Conversion failed"))
            }
        }
    }

    // MARK: - Custom Presets

    public func saveCustomPreset(name: String, options: MediaConversionOptions) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let preset = MediaConversionPreset(
            id: "custom-\(UUID().uuidString.prefix(8))",
            nameZh: trimmed,
            nameEn: trimmed,
            icon: "star.fill",
            options: options,
            isBuiltIn: false
        )
        customPresets.append(preset)
        persistCustomPresets()
    }

    public func deleteCustomPreset(id: String) {
        customPresets.removeAll { $0.id == id }
        persistCustomPresets()
    }

    private func loadCustomPresets() -> [MediaConversionPreset] {
        guard let data = defaults.data(forKey: Self.customPresetsDefaultsKey),
              let decoded = try? JSONDecoder().decode([MediaConversionPreset].self, from: data) else {
            return []
        }
        return decoded
    }

    private func persistCustomPresets() {
        if let data = try? JSONEncoder().encode(customPresets) {
            defaults.set(data, forKey: Self.customPresetsDefaultsKey)
        }
    }

    // MARK: - Subprocess Execution

    private func runSingleFFmpeg(
        itemID: UUID,
        ffmpegPath: String,
        args: [String],
        totalDurationSeconds: Double
    ) async -> (exitCode: Int32, stderrTail: String) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: ffmpegPath)
        proc.arguments = args
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe
        self.activeProcesses[itemID] = proc

        return await withCheckedContinuation { cont in
            final class StderrAccumulator: @unchecked Sendable {
                private let lock = NSLock()
                private var data = Data()
                func append(_ chunk: Data) {
                    lock.withLock {
                        data.append(chunk)
                        if data.count > 16_384 {
                            data.removeFirst(data.count - 8_192)
                        }
                    }
                }
                func tailString() -> String {
                    lock.withLock {
                        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                        let lines = text.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
                        return lines.suffix(3).joined(separator: " | ")
                    }
                }
            }

            let errAcc = StderrAccumulator()
            final class ProgressLineAccumulator: @unchecked Sendable {
                private let lock = NSLock()
                private var remainder = ""
                func push(_ chunk: Data) -> String? {
                    lock.withLock {
                        remainder += String(decoding: chunk, as: UTF8.self)
                        guard let lastNewline = remainder.lastIndex(of: "\n") else { return nil }
                        let complete = String(remainder[...lastNewline])
                        remainder = String(remainder[remainder.index(after: lastNewline)...])
                        return complete
                    }
                }
                func flush() -> String? {
                    lock.withLock {
                        guard !remainder.isEmpty else { return nil }
                        let tail = remainder
                        remainder = ""
                        return tail
                    }
                }
            }
            let progAcc = ProgressLineAccumulator()

            outPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
                let chunk = handle.availableData
                guard !chunk.isEmpty, let completeLines = progAcc.push(chunk) else { return }
                if let parsed = Self.parseProgressChunk(completeLines, totalDurationSeconds: totalDurationSeconds) {
                    Task { @MainActor in
                        guard let self,
                              let idx = self.items.firstIndex(where: { $0.id == itemID }),
                              case .converting = self.items[idx].status else { return }
                        self.items[idx].status = .converting(
                            progress: parsed.progress,
                            speed: parsed.speed,
                            etaSeconds: parsed.etaSeconds
                        )
                        self.telemetry?.updateStageProgress(.mediaConvert, stage: .mediaTranscode, progress: parsed.progress, detail: parsed.speed)
                    }
                }
            }
            errPipe.fileHandleForReading.readabilityHandler = { handle in
                let chunk = handle.availableData
                if !chunk.isEmpty { errAcc.append(chunk) }
            }

            proc.terminationHandler = { [weak self] process in
                outPipe.fileHandleForReading.readabilityHandler = nil
                errPipe.fileHandleForReading.readabilityHandler = nil
                let remainingOut = outPipe.fileHandleForReading.readDataToEndOfFile()
                if !remainingOut.isEmpty { _ = progAcc.push(remainingOut) }
                _ = progAcc.flush()
                let remainingErr = errPipe.fileHandleForReading.readDataToEndOfFile()
                if !remainingErr.isEmpty { errAcc.append(remainingErr) }
                Task { @MainActor [weak self] in
                    self?.activeProcesses.removeValue(forKey: itemID)
                }
                cont.resume(returning: (process.terminationStatus, errAcc.tailString()))
            }

            do {
                try proc.run()
            } catch {
                outPipe.fileHandleForReading.readabilityHandler = nil
                errPipe.fileHandleForReading.readabilityHandler = nil
                self.activeProcesses.removeValue(forKey: itemID)
                cont.resume(returning: (-1, error.localizedDescription))
            }
        }
    }

    private nonisolated static func detectAvailableEncoders(ffmpegPath: String) -> Set<String> {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: ffmpegPath)
        proc.arguments = ["-hide_banner", "-encoders"]
        let out = Pipe()
        proc.standardOutput = out
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            let data = out.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            let text = String(decoding: data, as: UTF8.self)
            var found: Set<String> = []
            for name in ["h264_videotoolbox", "hevc_videotoolbox", "prores_videotoolbox", "prores_ks", "libx264", "libx265", "libsvtav1", "libvpx-vp9", "libwebp", "libwebp_anim", "aac_at", "aac", "libmp3lame", "flac", "libopus", "libvorbis"] {
                if text.contains(" \(name) ") {
                    found.insert(name)
                }
            }
            return found
        } catch {
            return []
        }
    }

    private nonisolated static func detectAvailableFilters(ffmpegPath: String) -> Set<String> {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: ffmpegPath)
        proc.arguments = ["-hide_banner", "-filters"]
        let out = Pipe()
        proc.standardOutput = out
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            let data = out.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            let text = String(decoding: data, as: UTF8.self)
            var found: Set<String> = []
            for name in ["zscale", "tonemap", "colorspace", "afftdn", "loudnorm", "transpose", "hflip"] {
                if text.contains(" \(name) ") {
                    found.insert(name)
                }
            }
            return found
        } catch {
            return []
        }
    }

    private func runTwoPassGIF(
        itemID: UUID,
        ffmpegPath: String,
        inputURL: URL,
        outputURL: URL,
        options: MediaConversionOptions,
        probe: MediaProbeInfo?,
        totalDurationSeconds: Double
    ) async -> (exitCode: Int32, stderrTail: String) {
        let paletteURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("picktype_palette_\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: paletteURL) }

        var filters: [String] = []
        if let rot = options.videoRotation.ffmpegFilter { filters.append(rot) }
        if options.flipHorizontal { filters.append("hflip") }
        filters.append("fps=\(options.frameRate.numericFPS ?? 15)")
        if let targetH = options.resolution.maxHeight {
            if let eff = Self.effectiveDisplaySize(probe: probe, extraRotation: options.videoRotation) {
                if !(options.avoidUpscaling && min(eff.w, eff.h) <= targetH) {
                    filters.append(eff.h > eff.w ? "scale=\(targetH):-2:flags=lanczos" : "scale=-2:\(targetH):flags=lanczos")
                }
            } else {
                filters.append("scale=-2:\(targetH):flags=lanczos")
            }
        } else if options.resolution == .custom {
            let cw = max(64, (options.customWidth / 2) * 2)
            let ch = max(64, (options.customHeight / 2) * 2)
            filters.append("scale=\(cw):\(ch):force_original_aspect_ratio=decrease,pad=ceil(iw/2)*2:ceil(ih/2)*2")
        }
        let prefix = filters.joined(separator: ",")

        var trimArgs: [String] = []
        let startTrim = max(0, options.trimStartSeconds ?? 0)
        if let s = options.trimStartSeconds, s > 0 { trimArgs.append(contentsOf: ["-ss", String(format: "%.3f", s)]) }
        var durArgs: [String] = []
        if let e = options.trimEndSeconds, e > startTrim { durArgs.append(contentsOf: ["-t", String(format: "%.3f", e - startTrim)]) }

        var pass1 = ["-hide_banner", "-y", "-nostats", "-progress", "pipe:1"]
        pass1.append(contentsOf: trimArgs)
        pass1.append(contentsOf: ["-i", inputURL.path])
        pass1.append(contentsOf: durArgs)
        pass1.append(contentsOf: ["-vf", "\(prefix),palettegen=max_colors=\(options.gifColors):stats_mode=diff", "-an", paletteURL.path])
        let p1Res = await runSingleFFmpeg(itemID: itemID, ffmpegPath: ffmpegPath, args: pass1, totalDurationSeconds: totalDurationSeconds)
        if p1Res.exitCode != 0 || cancelledItemIDs.contains(itemID) || Task.isCancelled {
            return p1Res
        }

        var pass2 = ["-hide_banner", "-y", "-nostats", "-progress", "pipe:1"]
        pass2.append(contentsOf: trimArgs)
        pass2.append(contentsOf: ["-i", inputURL.path])
        pass2.append(contentsOf: durArgs)
        pass2.append(contentsOf: [
            "-i", paletteURL.path,
            "-lavfi", "\(prefix)[x];[x][1:v]paletteuse=dither=bayer:bayer_scale=3",
            "-loop", "\(max(0, options.gifLoopCount))",
            "-an", outputURL.path
        ])
        return await runSingleFFmpeg(itemID: itemID, ffmpegPath: ffmpegPath, args: pass2, totalDurationSeconds: totalDurationSeconds)
    }

    private func measureLoudnessStatsCancellable(
        itemID: UUID,
        ffmpegPath: String,
        inputURL: URL,
        trimStart: Double?,
        trimEnd: Double?,
        voiceDenoise: Bool
    ) async -> String? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: ffmpegPath)
        var args: [String] = ["-hide_banner"]
        let startVal = max(0, trimStart ?? 0)
        if let s = trimStart, s > 0 { args.append(contentsOf: ["-ss", String(format: "%.3f", s)]) }
        args.append(contentsOf: ["-i", inputURL.path])
        if let e = trimEnd, e > startVal { args.append(contentsOf: ["-t", String(format: "%.3f", e - startVal)]) }
        var afParts: [String] = []
        if voiceDenoise { afParts.append("highpass=f=80,afftdn=nf=-25") }
        afParts.append("loudnorm=I=-16:TP=-1.5:LRA=11:print_format=json")
        args.append(contentsOf: ["-vn", "-af", afParts.joined(separator: ","), "-f", "null", "-"])
        proc.arguments = args
        let err = Pipe()
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = err
        self.activeProcesses[itemID] = proc

        return await withCheckedContinuation { cont in
            final class Buf: @unchecked Sendable {
                private let lock = NSLock()
                private var data = Data()
                func append(_ chunk: Data) { lock.withLock { data.append(chunk) } }
                func string() -> String { lock.withLock { String(decoding: data, as: UTF8.self) } }
            }
            let buf = Buf()
            err.fileHandleForReading.readabilityHandler = { h in
                let d = h.availableData
                if !d.isEmpty { buf.append(d) }
            }
            proc.terminationHandler = { [weak self] p in
                err.fileHandleForReading.readabilityHandler = nil
                let tail = err.fileHandleForReading.readDataToEndOfFile()
                if !tail.isEmpty { buf.append(tail) }
                Task { @MainActor [weak self] in
                    self?.activeProcesses.removeValue(forKey: itemID)
                }
                guard p.terminationStatus == 0 else {
                    cont.resume(returning: nil)
                    return
                }
                let text = buf.string()
                guard let openBrace = text.range(of: "{", options: .backwards),
                      let closeBrace = text.range(of: "}", options: .backwards),
                      openBrace.lowerBound < closeBrace.lowerBound else {
                    cont.resume(returning: nil)
                    return
                }
                let jsonSlice = String(text[openBrace.lowerBound...closeBrace.upperBound])
                guard let jsonData = jsonSlice.data(using: .utf8),
                      let obj = (try? JSONSerialization.jsonObject(with: jsonData)) as? [String: Any],
                      let mi = obj["input_i"] as? String,
                      let mtp = obj["input_tp"] as? String,
                      let mlra = obj["input_lra"] as? String,
                      let mth = obj["input_thresh"] as? String,
                      let off = obj["target_offset"] as? String else {
                    cont.resume(returning: nil)
                    return
                }
                cont.resume(returning: "loudnorm=I=-16:TP=-1.5:LRA=11:measured_I=\(mi):measured_TP=\(mtp):measured_LRA=\(mlra):measured_thresh=\(mth):offset=\(off):linear=true")
            }
            do {
                try proc.run()
            } catch {
                err.fileHandleForReading.readabilityHandler = nil
                self.activeProcesses.removeValue(forKey: itemID)
                cont.resume(returning: nil)
            }
        }
    }

    private nonisolated static func generateVideoThumbnail(at url: URL) async -> Data? {
        let asset = AVURLAsset(url: url)
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 160, height: 100)
        do {
            let result = try await gen.image(at: .zero)
            let rep = NSBitmapImageRep(cgImage: result.image)
            return rep.representation(using: .jpeg, properties: [.compressionFactor: 0.72])
        } catch {
            return nil
        }
    }

    private nonisolated static func runProbe(ffprobePath: String, fileURL: URL) -> MediaProbeInfo? {
        let size = (try? FileManager.default.attributesOfItem(atPath: fileURL.path)[.size] as? NSNumber)?.int64Value ?? 0
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: ffprobePath)
        proc.arguments = ["-v", "quiet", "-print_format", "json", "-show_format", "-show_streams", "-show_chapters", fileURL.path]
        let out = Pipe()
        proc.standardOutput = out
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            let data = out.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            guard proc.terminationStatus == 0 else { return nil }
            return parseProbeJSON(data, fileSizeBytes: size)
        } catch {
            return nil
        }
    }
}
