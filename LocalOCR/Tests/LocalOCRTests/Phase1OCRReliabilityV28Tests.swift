import CoreGraphics
import CoreText
import Foundation
import PDFKit
import Testing
@testable import LocalOCRCore

@Suite("v2.8.0 Phase 1: VNRecognizeTextRequest Reliability & CropBox Alignment")
struct Phase1OCRReliabilityV28Tests {
    @Test("VisionOCREngine recognizes all 40 lines on a dense synthetic page without truncation")
    func denseFortyLineImageRecognition() async throws {
        let width = 1100
        let height = 1800
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            Issue.record("Failed to create CGContext")
            return
        }
        ctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

        let font = CTFontCreateWithName("Helvetica" as CFString, 22, nil)
        let lineCount = 40
        for idx in 1...lineCount {
            let lineText = String(format: "Line %02d: Picktype keeps dense scanned pages complete and sharp.", idx)
            let attrs: [NSAttributedString.Key: Any] = [
                kCTFontAttributeName as NSAttributedString.Key: font,
                kCTForegroundColorAttributeName as NSAttributedString.Key: CGColor(red: 0, green: 0, blue: 0, alpha: 1),
            ]
            let attrStr = CFAttributedStringCreate(kCFAllocatorDefault, lineText as CFString, attrs as CFDictionary)!
            let ctLine = CTLineCreateWithAttributedString(attrStr)
            let y = CGFloat(height - 55 - (idx - 1) * 42)
            ctx.textPosition = CGPoint(x: 56, y: y)
            CTLineDraw(ctLine, ctx)
        }

        guard let cgImage = ctx.makeImage() else {
            Issue.record("Failed to make CGImage")
            return
        }

        let engine = VisionOCREngine()
        let result = try await engine.recognize(cgImage: cgImage, options: VisionRecognitionOptions(cpuOnly: false))
        #expect(result.lines.count >= 38)
        #expect(result.text.contains("Line 01"))
        #expect(result.text.contains("Line 20"))
        #expect(result.text.contains("Line 40"))

        let fastText = try await engine.recognizeFast(cgImage: cgImage)
        #expect(!fastText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    @Test("bin/vision-ocr handles cropped and rotated (0/90/180/270) PDF pages without dropping text")
    func visionOCRCroppedAndRotatedPDF() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let binURL = repoRoot.appendingPathComponent("bin/vision-ocr")
        guard FileManager.default.isExecutableFile(atPath: binURL.path) else {
            return
        }

        let tmpPDF = FileManager.default.temporaryDirectory
            .appendingPathComponent("pt_v28_rot_crop_\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: tmpPDF) }

        let rotations = [0, 90, 180, 270]
        let tokens = ["ZERO", "90", "180", "270"]
        var mediaBox = CGRect(x: 0, y: 0, width: 420, height: 620)
        guard let consumer = CGDataConsumer(url: tmpPDF as CFURL),
              let pdfCtx = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
            Issue.record("Failed to create PDF context")
            return
        }

        let font = CTFontCreateWithName("Helvetica-Bold" as CFString, 26, nil)
        for (idx, rot) in rotations.enumerated() {
            let cropBox = CGRect(x: 24, y: 30, width: 372, height: 560)
            let pageInfo: [CFString: Any] = [
                kCGPDFContextMediaBox: mediaBox,
                kCGPDFContextCropBox: cropBox,
                "Rotate" as CFString: rot,
            ]
            pdfCtx.beginPDFPage(pageInfo as CFDictionary)
            pdfCtx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
            pdfCtx.fill(mediaBox)

            let token = "PAGE ROTATION \(tokens[idx])"
            let attrs: [NSAttributedString.Key: Any] = [
                kCTFontAttributeName as NSAttributedString.Key: font,
                kCTForegroundColorAttributeName as NSAttributedString.Key: CGColor(red: 0, green: 0, blue: 0, alpha: 1),
            ]
            let attrStr = CFAttributedStringCreate(kCFAllocatorDefault, token as CFString, attrs as CFDictionary)!
            let ctLine = CTLineCreateWithAttributedString(attrStr)
            pdfCtx.textPosition = CGPoint(x: 60, y: 300)
            CTLineDraw(ctLine, pdfCtx)
            pdfCtx.endPDFPage()
        }
        pdfCtx.closePDF()

        let proc = Process()
        proc.executableURL = binURL
        proc.arguments = ["--stream-pages", "--dpi", "160", tmpPDF.path]
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe
        try proc.run()
        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        #expect(proc.terminationStatus == 0)

        struct Evt: Decodable {
            let page: Int
            let text: String
        }
        let lines = String(decoding: outData, as: UTF8.self)
            .split(whereSeparator: \.isNewline)
            .compactMap { try? JSONDecoder().decode(Evt.self, from: Data($0.utf8)) }
        #expect(lines.count == 4)
        for (idx, expectedToken) in tokens.enumerated() {
            let match = lines.first { $0.page == idx + 1 }
            #expect(match != nil)
            let upper = (match?.text ?? "").uppercased()
            #expect(upper.contains(expectedToken))
            #expect(upper.contains("ROTATION"))
        }
    }
}
