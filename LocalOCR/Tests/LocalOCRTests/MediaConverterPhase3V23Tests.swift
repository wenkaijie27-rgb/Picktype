import Foundation
import Testing
@testable import LocalOCRCore

@Suite("v2.3.0 Phase 3 · Media Converter Matrix, Multi-Track Maps, Scaling, Target Size & Filters")
struct MediaConverterPhase3V23Tests {
    @Test("Container-encoder compatibility matrix and sanitizeOptions reject illegal combos")
    func containerCompatibilityAndSanitize() {
        var opt = MediaConversionOptions()
        opt.container = .webm
        opt.videoEncoder = .hevcHardware
        opt.audioCodec = .aac
        let sanitizedWebM = MediaConverterService.sanitizeOptions(opt)
        #expect(sanitizedWebM.videoEncoder == .vp9)
        #expect(sanitizedWebM.audioCodec == .opus)
        #expect(!MediaOutputContainer.webm.supportedVideoEncoders.contains(.cpuX264))
        #expect(!MediaOutputContainer.webm.supportedAudioCodecs.contains(.aac))

        opt.container = .ogg
        opt.audioCodec = .aac
        let sanitizedOGG = MediaConverterService.sanitizeOptions(opt)
        #expect(sanitizedOGG.audioCodec == .vorbis)

        opt.container = .mp4
        opt.videoEncoder = .vp9
        opt.audioCodec = .flac
        let sanitizedMP4 = MediaConverterService.sanitizeOptions(opt)
        #expect(sanitizedMP4.videoEncoder == .autoHardware)
        #expect(sanitizedMP4.audioCodec == .aac)

        opt.container = .gif
        opt.stripAudio = false
        opt.audioCodec = .aac
        let sanitizedGIF = MediaConverterService.sanitizeOptions(opt)
        #expect(sanitizedGIF.stripAudio == true)
        #expect(sanitizedGIF.audioCodec == .none)
        #expect(sanitizedGIF.videoEncoder == .none)
    }

    @Test("parseProbeJSON parses 10-bit depth, multiple audio tracks, subtitles, chapters, and ignores attached_pic as video")
    func parseExtendedProbeJSON() throws {
        let mkvJSON = """
        {
          "format": {"format_name": "matroska,webm", "duration": "180.0", "size": "100000000"},
          "streams": [
            {"codec_type": "video", "codec_name": "hevc", "width": 1920, "height": 1080, "pix_fmt": "yuv420p10le", "avg_frame_rate": "24/1", "color_transfer": "smpte2084"},
            {"codec_type": "audio", "codec_name": "aac", "sample_rate": "48000", "channels": 2, "tags": {"language": "jpn"}},
            {"codec_type": "audio", "codec_name": "flac", "sample_rate": "48000", "channels": 6, "tags": {"language": "zho"}},
            {"codec_type": "subtitle", "codec_name": "ass"},
            {"codec_type": "subtitle", "codec_name": "subrip"}
          ],
          "chapters": [{"id": 1}, {"id": 2}, {"id": 3}]
        }
        """
        let mkvProbe = try #require(MediaConverterService.parseProbeJSON(Data(mkvJSON.utf8), fileSizeBytes: 1))
        #expect(mkvProbe.bitDepth == 10)
        #expect(mkvProbe.isHDR == true)
        #expect(mkvProbe.audioTrackCount == 2)
        #expect(mkvProbe.audioTrackSummaries.count == 2)
        #expect(mkvProbe.subtitleTrackCount == 2)
        #expect(mkvProbe.subtitleCodecs == ["ass", "subrip"])
        #expect(mkvProbe.chapterCount == 3)
        #expect(mkvProbe.hasVideo == true)
        #expect(mkvProbe.localizedSummary(.zhHans).contains("2 音轨"))
        #expect(mkvProbe.localizedSummary(.zhHans).contains("2 字幕"))

        // Audio file with embedded album art must NOT be treated as a video file.
        let mp3JSON = """
        {
          "format": {"format_name": "mp3", "duration": "210.0", "size": "8000000"},
          "streams": [
            {"codec_type": "audio", "codec_name": "mp3", "sample_rate": "44100", "channels": 2},
            {"codec_type": "video", "codec_name": "mjpeg", "width": 1000, "height": 1000, "disposition": {"attached_pic": 1}}
          ]
        }
        """
        let mp3Probe = try #require(MediaConverterService.parseProbeJSON(Data(mp3JSON.utf8), fileSizeBytes: 1))
        #expect(mp3Probe.hasVideo == false)
        #expect(mp3Probe.hasAttachedPic == true)
        #expect(mp3Probe.videoCodec == nil)
        #expect(mp3Probe.localizedSummary(.zhHans).contains("含封面"))
    }

    @Test("Portrait scaling, avoid-upscaling, rotation/flip, 10-bit HEVC, cover art, multi-audio, subtitles, and merged -af")
    func ffmpegArgsEnhancements() {
        let input = URL(fileURLWithPath: "/tmp/in.mkv")
        let output = URL(fileURLWithPath: "/tmp/out.mp4")
        let encs: Set<String> = ["h264_videotoolbox", "hevc_videotoolbox", "prores_videotoolbox", "libx265", "aac_at", "libvorbis"]

        // 1. Portrait 1080x1920 rotated 90° CW becomes 1920x1080 landscape -> 720p scales height (scale=-2:720).
        //    Unrotated portrait 1080x1920 -> 720p scales short edge width (scale=720:-2).
        let portraitProbe = MediaProbeInfo(durationSeconds: 30, fileSizeBytes: 10_000_000, containerName: "mp4", videoCodec: "h264", width: 1080, height: 1920, fps: 30)
        var pOpt = MediaConversionOptions()
        pOpt.resolution = .p720
        pOpt.avoidUpscaling = true
        pOpt.videoRotation = .cw90
        pOpt.flipHorizontal = true
        let pArgs = MediaConverterService.buildFFmpegArguments(inputURL: input, outputURL: output, options: pOpt, probe: portraitProbe, availableEncoders: encs)
        let pJoined = pArgs.joined(separator: " ")
        #expect(pJoined.contains("transpose=1,hflip,scale=-2:720"))

        var pNoRotOpt = pOpt
        pNoRotOpt.videoRotation = .none
        let pNoRotArgs = MediaConverterService.buildFFmpegArguments(inputURL: input, outputURL: output, options: pNoRotOpt, probe: portraitProbe, availableEncoders: encs)
        #expect(pNoRotArgs.joined(separator: " ").contains("scale=720:-2"))

        // 2. Low-res 854x480 -> 1080p with avoidUpscaling skips scale filter
        let lowProbe = MediaProbeInfo(durationSeconds: 30, fileSizeBytes: 5_000_000, containerName: "mp4", videoCodec: "h264", width: 854, height: 480, fps: 30)
        var upOpt = MediaConversionOptions()
        upOpt.resolution = .p1080
        upOpt.avoidUpscaling = true
        let upArgs = MediaConverterService.buildFFmpegArguments(inputURL: input, outputURL: output, options: upOpt, probe: lowProbe, availableEncoders: encs)
        #expect(!upArgs.joined(separator: " ").contains("scale="))

        // 3. 10-bit HEVC HW sets main10; multi-audio maps 0:a?; text subtitles map to mov_text
        let hdrProbe = MediaProbeInfo(
            durationSeconds: 60, fileSizeBytes: 50_000_000, containerName: "mkv",
            videoCodec: "hevc", width: 1920, height: 1080, fps: 24,
            isHDR: true, bitDepth: 10, audioCodec: "aac",
            audioTrackCount: 2, subtitleTrackCount: 1, subtitleCodecs: ["ass"], chapterCount: 2
        )
        var hdrOpt = MediaConversionOptions()
        hdrOpt.container = .mp4
        hdrOpt.videoEncoder = .hevcHardware
        hdrOpt.preserveAllAudioTracks = true
        hdrOpt.subtitleStrategy = .preserve
        hdrOpt.hdrToSDR = false
        let hdrArgs = MediaConverterService.buildFFmpegArguments(inputURL: input, outputURL: output, options: hdrOpt, probe: hdrProbe, availableEncoders: encs)
        #expect(hdrArgs.contains("main10"))
        #expect(hdrArgs.contains("0:a?"))
        #expect(hdrArgs.contains("mov_text"))
        #expect(hdrArgs.contains("-map_chapters"))

        // 4. Bitmap PGS subtitle skipped cleanly for MP4
        let pgsProbe = MediaProbeInfo(
            durationSeconds: 60, fileSizeBytes: 50_000_000, containerName: "mkv",
            videoCodec: "h264", width: 1920, height: 1080, fps: 24,
            subtitleTrackCount: 1, subtitleCodecs: ["hdmv_pgs_subtitle"]
        )
        let pgsArgs = MediaConverterService.buildFFmpegArguments(inputURL: input, outputURL: output, options: hdrOpt, probe: pgsProbe, availableEncoders: encs)
        #expect(!pgsArgs.contains("mov_text"))

        // 5. Audio cover art preservation
        let coverProbe = MediaProbeInfo(
            durationSeconds: 180, fileSizeBytes: 6_000_000, containerName: "mp3",
            audioCodec: "mp3", audioSampleRate: 44100, audioChannels: 2,
            audioTrackCount: 1, hasAttachedPic: true
        )
        var audioOpt = MediaConversionOptions()
        audioOpt.container = .flac
        audioOpt.audioCodec = .flac
        audioOpt.preserveCoverArt = true
        audioOpt.voiceDenoise = true
        audioOpt.loudnessNormalize = true
        let audioArgs = MediaConverterService.buildFFmpegArguments(
            inputURL: URL(fileURLWithPath: "/tmp/song.mp3"),
            outputURL: URL(fileURLWithPath: "/tmp/song.flac"),
            options: audioOpt,
            probe: coverProbe,
            availableEncoders: encs
        )
        #expect(audioArgs.contains("attached_pic"))
        #expect(!audioArgs.contains("-vn"))
        // Voice denoise + loudnorm merged into single -af flag
        let afCount = audioArgs.filter { $0 == "-af" }.count
        #expect(afCount == 1)
        if let afIdx = audioArgs.firstIndex(of: "-af"), afIdx + 1 < audioArgs.count {
            #expect(audioArgs[afIdx + 1].contains("afftdn"))
            #expect(audioArgs[afIdx + 1].contains("loudnorm="))
        }

        // 6. Target size bitrate math & GIF colors / WebP quality
        let kbps = MediaConverterService.computeTargetVideoBitrateKbps(targetSizeMB: 25, durationSeconds: 60, audioBitrateKbps: 128, stripAudio: false)
        #expect(kbps > 2500 && kbps < 3800)

        var gifOpt = MediaConversionOptions()
        gifOpt.container = .gif
        gifOpt.gifColors = 128
        gifOpt.gifLoopCount = 3
        let gifArgs = MediaConverterService.buildFFmpegArguments(inputURL: input, outputURL: URL(fileURLWithPath: "/tmp/a.gif"), options: gifOpt, probe: nil, availableEncoders: encs)
        #expect(gifArgs.joined(separator: " ").contains("max_colors=128"))
        #expect(gifArgs.contains("3"))
    }

    @Test("friendlyErrorMessage and preflightWarnings return clear localized guidance")
    func errorsAndWarnings() {
        let corrupt = MediaConverterService.friendlyErrorMessage(stderrTail: "[in#0 @ 0x7ff123] moov atom not found", exitCode: 1, lang: .zhHans)
        #expect(corrupt.contains("损坏"))
        #expect(!corrupt.contains("0x7ff123"))

        var opt = MediaConversionOptions()
        opt.container = .mp4
        opt.videoEncoder = .streamCopy
        opt.trimStartSeconds = 5
        opt.subtitleStrategy = .preserve
        let probe = MediaProbeInfo(durationSeconds: 30, fileSizeBytes: 5_000_000, containerName: "mkv", videoCodec: "h264", width: 640, height: 360, subtitleTrackCount: 1, subtitleCodecs: ["hdmv_pgs_subtitle"])
        let item = MediaConversionItem(inputURL: URL(fileURLWithPath: "/tmp/a.mkv"), probe: probe)
        let warnings = MediaConverterService.preflightWarnings(items: [item], options: opt, lang: .zhHans)
        #expect(warnings.contains { $0.contains("关键帧") })
        #expect(warnings.contains { $0.contains("位图字幕") })
    }

    @Test("Real FFmpeg end-to-end: portrait scaling, GIF palettegen, and target-size MP4 transcode")
    func realFFmpegEndToEnd() throws {
        guard let ffmpeg = LocalModelScanner.findExecutable("ffmpeg"),
              let ffprobe = LocalModelScanner.findExecutable("ffprobe") else { return }

        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("picktype_media_p3_\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }

        // Generate a 2-second 360x640 portrait test video with audio using lavfi
        let srcURL = dir.appendingPathComponent("portrait_src.mp4")
        try runSync(ffmpeg, [
            "-hide_banner", "-y",
            "-f", "lavfi", "-i", "testsrc2=size=360x640:rate=24:duration=2",
            "-f", "lavfi", "-i", "sine=frequency=440:duration=2",
            "-c:v", "libx264", "-pix_fmt", "yuv420p", "-c:a", "aac", "-shortest",
            srcURL.path
        ])

        let probeData = try runCapture(ffprobe, ["-v", "quiet", "-print_format", "json", "-show_format", "-show_streams", "-show_chapters", srcURL.path])
        let srcSize = (try fm.attributesOfItem(atPath: srcURL.path)[.size] as? Int64) ?? 0
        let probe = try #require(MediaConverterService.parseProbeJSON(probeData, fileSizeBytes: srcSize))
        #expect(probe.width == 360 && probe.height == 640)

        // 1. GIF output with 128 colors
        var gifOpt = MediaConversionOptions()
        gifOpt.container = .gif
        gifOpt.resolution = .p480
        gifOpt.avoidUpscaling = true
        gifOpt.frameRate = .fps15
        gifOpt.gifColors = 128
        let gifOut = dir.appendingPathComponent("out.gif")
        let gifArgs = MediaConverterService.buildFFmpegArguments(inputURL: srcURL, outputURL: gifOut, options: gifOpt, probe: probe, availableEncoders: ["libx264", "aac"])
        try runSync(ffmpeg, gifArgs)
        #expect((try fm.attributesOfItem(atPath: gifOut.path)[.size] as? Int ?? 0) > 1000)

        // 2. Target-size MP4 output + voice denoise + loudnorm
        var mp4Opt = MediaConversionOptions()
        mp4Opt.container = .mp4
        mp4Opt.videoEncoder = .cpuX264
        mp4Opt.qualityMode = .targetSize
        mp4Opt.targetSizeMB = 2.0
        mp4Opt.audioCodec = .aac
        mp4Opt.voiceDenoise = true
        mp4Opt.loudnessNormalize = true
        let mp4Out = dir.appendingPathComponent("out_target.mp4")
        let mp4Args = MediaConverterService.buildFFmpegArguments(inputURL: srcURL, outputURL: mp4Out, options: mp4Opt, probe: probe, availableEncoders: ["libx264", "aac"])
        try runSync(ffmpeg, mp4Args)
        #expect((try fm.attributesOfItem(atPath: mp4Out.path)[.size] as? Int ?? 0) > 5000)
    }

    private func runSync(_ exe: String, _ args: [String]) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        let err = Pipe()
        p.standardOutput = Pipe()
        p.standardError = err
        try p.run()
        p.waitUntilExit()
        if p.terminationStatus != 0 {
            let msg = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            Issue.record("Command failed (\(p.terminationStatus)): \(msg.suffix(300))")
            throw NSError(domain: "ffmpeg", code: Int(p.terminationStatus))
        }
    }

    private func runCapture(_ exe: String, _ args: [String]) throws -> Data {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        let out = Pipe()
        p.standardOutput = out
        p.standardError = Pipe()
        try p.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return data
    }
}
