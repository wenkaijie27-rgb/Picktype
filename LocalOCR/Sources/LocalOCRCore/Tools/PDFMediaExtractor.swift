import CoreGraphics
import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers

// MARK: - Extracted Figure Descriptor

public struct ExtractedPDFFigure: Equatable, Sendable {
    public let pageIndex: Int // 1-based
    public let yFromTop: CGFloat
    public let bottomYFromTop: CGFloat
    public let minX: CGFloat
    public let maxX: CGFloat
    public let relativePath: String
    public var caption: String
    public let isPhotoPlate: Bool

    public init(
        pageIndex: Int,
        yFromTop: CGFloat,
        bottomYFromTop: CGFloat,
        minX: CGFloat,
        maxX: CGFloat,
        relativePath: String,
        caption: String = "",
        isPhotoPlate: Bool = false
    ) {
        self.pageIndex = pageIndex
        self.yFromTop = yFromTop
        self.bottomYFromTop = bottomYFromTop
        self.minX = minX
        self.maxX = maxX
        self.relativePath = relativePath
        self.caption = caption
        self.isPhotoPlate = isPhotoPlate
    }
}

// MARK: - Pure-Swift PDF Media Extractor (Lite & Full Fallback)

public enum PDFMediaExtractor {
    private static let markdownImageRegex = try! NSRegularExpression(
        pattern: #"!\[([^\]]*)\]\([^)]+\)"#
    )

    private final class ScannerContext {
        var ctmStack: [CGAffineTransform] = [.identity]
        let xObjects: CGPDFDictionaryRef?
        let pageBounds: CGRect
        var placements: [(name: String, rect: CGRect, pixelWidth: Int, pixelHeight: Int, stream: CGPDFStreamRef)] = []

        init(xObjects: CGPDFDictionaryRef?, pageBounds: CGRect) {
            self.xObjects = xObjects
            self.pageBounds = pageBounds
        }

        var currentCTM: CGAffineTransform {
            ctmStack.last ?? .identity
        }
    }

    /// Extracts native embedded PDF images via `CGPDFScanner` (zero Python), filtering tiny icons,
    /// repeated watermarks/logos (3+ pages), and full-page scan backgrounds on text-layer pages.
    public static func extractEmbeddedImages(
        at pdfURL: URL,
        mediaDir: URL,
        mediaPrefix: String = "media",
        maxEdge: Int = 1600,
        embedPhotoPlates: Bool = false,
        photoPlatePages: Set<Int> = []
    ) -> [Int: [ExtractedPDFFigure]] {
        guard let cgDoc = CGPDFDocument(pdfURL as CFURL) else { return [:] }
        let pdfKitDoc = embedPhotoPlates ? PDFDocument(url: pdfURL) : nil
        let totalPages = cgDoc.numberOfPages
        guard totalPages > 0 else { return [:] }

        try? FileManager.default.createDirectory(at: mediaDir, withIntermediateDirectories: true)

        // First pass: scan placements across all pages & count repeated image object IDs (watermarks/logos)
        struct RawHit {
            let page1: Int
            let rect: CGRect
            let pixelWidth: Int
            let pixelHeight: Int
            let stream: CGPDFStreamRef
            let sig: String
            let coverage: CGFloat
        }

        var allHitsByPage: [Int: [RawHit]] = [:]
        var sigPageSets: [String: Set<Int>] = [:]
        var hasTextLayerPages = 0

        let table = makeOperatorTable()
        for page1 in 1...totalPages {
            if embedPhotoPlates && photoPlatePages.contains(page1) {
                continue
            }
            guard let page = cgDoc.page(at: page1) else { continue }
            let box = page.getBoxRect(.mediaBox)
            let pageArea = max(1.0, box.width * box.height)

            if let dict = page.dictionary {
                var resDict: CGPDFDictionaryRef? = nil
                if CGPDFDictionaryGetDictionary(dict, "Resources", &resDict),
                   let res = resDict {
                    var xObjDict: CGPDFDictionaryRef? = nil
                    if CGPDFDictionaryGetDictionary(res, "XObject", &xObjDict), let xObjs = xObjDict {
                        let ctx = ScannerContext(xObjects: xObjs, pageBounds: box)
                        let stream = CGPDFContentStreamCreateWithPage(page)
                        let unmanaged = Unmanaged.passUnretained(ctx).toOpaque()
                        let scanner = CGPDFScannerCreate(stream, table, unmanaged)
                        CGPDFScannerScan(scanner)
                        CGPDFScannerRelease(scanner)
                        CGPDFContentStreamRelease(stream)

                        var hits: [RawHit] = []
                        for p in ctx.placements {
                            guard p.pixelWidth >= 96 && p.pixelHeight >= 96 else { continue }
                            let inter = p.rect.intersection(box)
                            guard !inter.isNull && !inter.isEmpty else { continue }
                            let cov = (inter.width * inter.height) / pageArea
                            guard cov >= 0.015 else { continue }
                            let sig = Self.streamSignature(p.stream, width: p.pixelWidth, height: p.pixelHeight, rect: inter)
                            sigPageSets[sig, default: []].insert(page1)
                            hits.append(RawHit(
                                page1: page1,
                                rect: inter,
                                pixelWidth: p.pixelWidth,
                                pixelHeight: p.pixelHeight,
                                stream: p.stream,
                                sig: sig,
                                coverage: cov
                            ))
                        }
                        if !hits.isEmpty {
                            allHitsByPage[page1] = hits
                            if hits.allSatisfy({ $0.coverage < 0.85 }) {
                                hasTextLayerPages += 1
                            }
                        }
                    }
                }
            }
        }
        CGPDFOperatorTableRelease(table)

        let assumeTextLayer = hasTextLayerPages > 0 || (pdfKitDoc?.pageCount ?? 0) > 0
        var results: [Int: [ExtractedPDFFigure]] = [:]
        let cleanPrefix = mediaPrefix.trimmingCharacters(in: CharacterSet(charactersIn: "/"))

        for page1 in 1...totalPages {
            // Optional full-page HD photo plate embedding
            if embedPhotoPlates && photoPlatePages.contains(page1),
               let pkPage = pdfKitDoc?.page(at: page1 - 1),
               let plateImage = renderPageCGImage(pkPage, dpi: 180) {
                let fname = String(format: "p%04d_plate.jpg", page1)
                let dst = mediaDir.appendingPathComponent(fname)
                if writeResizedJPEG(plateImage, to: dst, maxEdge: maxEdge, quality: 0.88) {
                    let rel = cleanPrefix.isEmpty ? fname : "\(cleanPrefix)/\(fname)"
                    let b = pkPage.bounds(for: .mediaBox)
                    results[page1, default: []].append(ExtractedPDFFigure(
                        pageIndex: page1,
                        yFromTop: 0,
                        bottomYFromTop: b.height,
                        minX: b.minX,
                        maxX: b.maxX,
                        relativePath: rel,
                        caption: "",
                        isPhotoPlate: true
                    ))
                }
                continue
            }

            guard let hits = allHitsByPage[page1],
                  let cgPage = cgDoc.page(at: page1) else { continue }
            let box = cgPage.getBoxRect(.mediaBox)
            var seenRectKeys = Set<String>()
            var figIdx = 0

            for hit in hits {
                // Filter repeated logos/watermarks across 3+ pages
                if totalPages >= 3 && (sigPageSets[hit.sig]?.count ?? 0) >= 3 {
                    continue
                }
                // Filter full-page scan backgrounds on pages with text
                if assumeTextLayer && hit.coverage >= 0.85 {
                    continue
                }
                let rKey = String(format: "%.0f_%.0f_%.0f_%.0f", hit.rect.minX, hit.rect.minY, hit.rect.maxX, hit.rect.maxY)
                if !seenRectKeys.insert(rKey).inserted { continue }

                guard let cgImage = decodeImageStream(hit.stream) else { continue }
                figIdx += 1
                let fname = String(format: "p%04d_img%02d.jpg", page1, figIdx)
                let dst = mediaDir.appendingPathComponent(fname)
                if writeResizedJPEG(cgImage, to: dst, maxEdge: maxEdge, quality: 0.88) {
                    let rel = cleanPrefix.isEmpty ? fname : "\(cleanPrefix)/\(fname)"
                    let yFromTop = max(0, box.maxY - hit.rect.maxY)
                    let bottomFromTop = max(yFromTop, box.maxY - hit.rect.minY)
                    results[page1, default: []].append(ExtractedPDFFigure(
                        pageIndex: page1,
                        yFromTop: yFromTop,
                        bottomYFromTop: bottomFromTop,
                        minX: hit.rect.minX,
                        maxX: hit.rect.maxX,
                        relativePath: rel
                    ))
                }
            }
            if let list = results[page1] {
                results[page1] = list.sorted { $0.yFromTop < $1.yFromTop }
            }
        }
        return results
    }

    // MARK: - CGPDF Operator Callbacks (Swift 6 safe @convention(c))

    private static func makeOperatorTable() -> CGPDFOperatorTableRef {
        let table = CGPDFOperatorTableCreate()!
        CGPDFOperatorTableSetCallback(table, "q") { _, info in
            guard let info else { return }
            let ctx = Unmanaged<ScannerContext>.fromOpaque(info).takeUnretainedValue()
            ctx.ctmStack.append(ctx.currentCTM)
        }
        CGPDFOperatorTableSetCallback(table, "Q") { _, info in
            guard let info else { return }
            let ctx = Unmanaged<ScannerContext>.fromOpaque(info).takeUnretainedValue()
            if ctx.ctmStack.count > 1 { ctx.ctmStack.removeLast() }
        }
        CGPDFOperatorTableSetCallback(table, "cm") { scanner, info in
            guard let info else { return }
            let ctx = Unmanaged<ScannerContext>.fromOpaque(info).takeUnretainedValue()
            var f: CGPDFReal = 0, e: CGPDFReal = 0, d: CGPDFReal = 0
            var c: CGPDFReal = 0, b: CGPDFReal = 0, a: CGPDFReal = 0
            guard CGPDFScannerPopNumber(scanner, &f),
                  CGPDFScannerPopNumber(scanner, &e),
                  CGPDFScannerPopNumber(scanner, &d),
                  CGPDFScannerPopNumber(scanner, &c),
                  CGPDFScannerPopNumber(scanner, &b),
                  CGPDFScannerPopNumber(scanner, &a) else { return }
            let t = CGAffineTransform(a: a, b: b, c: c, d: d, tx: e, ty: f)
            let updated = t.concatenating(ctx.currentCTM)
            ctx.ctmStack[ctx.ctmStack.count - 1] = updated
        }
        CGPDFOperatorTableSetCallback(table, "Do") { scanner, info in
            guard let info else { return }
            let ctx = Unmanaged<ScannerContext>.fromOpaque(info).takeUnretainedValue()
            var rawName: UnsafePointer<CChar>? = nil
            guard CGPDFScannerPopName(scanner, &rawName),
                  let cName = rawName,
                  let xObjs = ctx.xObjects else { return }
            var streamRef: CGPDFStreamRef? = nil
            guard CGPDFDictionaryGetStream(xObjs, cName, &streamRef),
                  let stream = streamRef,
                  let sDict = CGPDFStreamGetDictionary(stream) else { return }
            var subtype: UnsafePointer<CChar>? = nil
            guard CGPDFDictionaryGetName(sDict, "Subtype", &subtype),
                  let sub = subtype,
                  String(cString: sub) == "Image" else { return }
            var width: CGPDFInteger = 0
            var height: CGPDFInteger = 0
            CGPDFDictionaryGetInteger(sDict, "Width", &width)
            CGPDFDictionaryGetInteger(sDict, "Height", &height)
            let unitRect = CGRect(x: 0, y: 0, width: 1, height: 1)
            let placed = unitRect.applying(ctx.currentCTM)
            ctx.placements.append((
                name: String(cString: cName),
                rect: placed.standardized,
                pixelWidth: Int(width),
                pixelHeight: Int(height),
                stream: stream
            ))
        }
        return table
    }

    private static func streamSignature(_ stream: CGPDFStreamRef, width: Int, height: Int, rect: CGRect) -> String {
        var byteLen: CGPDFInteger = 0
        if let sDict = CGPDFStreamGetDictionary(stream) {
            CGPDFDictionaryGetInteger(sDict, "Length", &byteLen)
        }
        var format = CGPDFDataFormat.raw
        if let cfData = CGPDFStreamCopyData(stream, &format) {
            let data = cfData as Data
            var hash: UInt64 = 14695981039346656037
            let step = max(1, data.count / 256)
            data.withUnsafeBytes { raw in
                var i = 0
                while i < raw.count {
                    hash ^= UInt64(raw[i])
                    hash &*= 1099511628211
                    i += step
                }
            }
            return "\(width)x\(height)_\(data.count)_\(String(hash, radix: 16))"
        }
        return "\(width)x\(height)_\(byteLen)_\(Int(rect.minX.rounded()))_\(Int(rect.minY.rounded()))"
    }

    private static func decodeImageStream(_ stream: CGPDFStreamRef) -> CGImage? {
        var format = CGPDFDataFormat.raw
        guard let cfData = CGPDFStreamCopyData(stream, &format) else { return nil }
        let data = cfData as Data
        if format == .JPEG2000 || format == .jpegEncoded {
            guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
            return CGImageSourceCreateImageAtIndex(src, 0, nil)
        }
        guard let dict = CGPDFStreamGetDictionary(stream) else { return nil }
        var w: CGPDFInteger = 0, h: CGPDFInteger = 0, bpc: CGPDFInteger = 8
        guard CGPDFDictionaryGetInteger(dict, "Width", &w),
              CGPDFDictionaryGetInteger(dict, "Height", &h),
              w > 0, h > 0 else { return nil }
        CGPDFDictionaryGetInteger(dict, "BitsPerComponent", &bpc)
        let components = max(1, min(4, data.count / max(1, w * h * max(1, bpc / 8))))
        let space: CGColorSpace
        let bitmapInfo: CGBitmapInfo
        if components == 4 {
            space = CGColorSpaceCreateDeviceCMYK()
            bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue)
        } else if components == 3 {
            space = CGColorSpaceCreateDeviceRGB()
            bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue)
        } else {
            space = CGColorSpaceCreateDeviceGray()
            bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue)
        }
        let bitsPerPixel = components * bpc
        let bytesPerRow = (w * bitsPerPixel + 7) / 8
        guard data.count >= bytesPerRow * h,
              let provider = CGDataProvider(data: data as CFData) else {
            return nil
        }
        return CGImage(
            width: w,
            height: h,
            bitsPerComponent: bpc,
            bitsPerPixel: bitsPerPixel,
            bytesPerRow: bytesPerRow,
            space: space,
            bitmapInfo: bitmapInfo,
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        )
    }

    // MARK: - Media Resizing & Optimization

    @discardableResult
    public static func writeResizedJPEG(
        _ source: CGImage,
        to destinationURL: URL,
        maxEdge: Int = 1600,
        quality: CGFloat = 0.88
    ) -> Bool {
        let w = source.width
        let h = source.height
        guard w > 0 && h > 0 else { return false }
        let longest = max(w, h)
        let targetImage: CGImage
        if maxEdge > 0 && longest > maxEdge {
            let scale = CGFloat(maxEdge) / CGFloat(longest)
            let nw = max(1, Int((CGFloat(w) * scale).rounded()))
            let nh = max(1, Int((CGFloat(h) * scale).rounded()))
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let ctx = CGContext(
                    data: nil, width: nw, height: nh,
                    bitsPerComponent: 8, bytesPerRow: 0,
                    space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
                  ) else { return false }
            ctx.interpolationQuality = .high
            ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: nw, height: nh))
            ctx.draw(source, in: CGRect(x: 0, y: 0, width: nw, height: nh))
            guard let resized = ctx.makeImage() else { return false }
            targetImage = resized
        } else {
            targetImage = source
        }
        try? FileManager.default.createDirectory(at: destinationURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let dest = CGImageDestinationCreateWithURL(
            destinationURL as CFURL,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else { return false }
        let opts: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: quality]
        CGImageDestinationAddImage(dest, targetImage, opts as CFDictionary)
        return CGImageDestinationFinalize(dest)
    }

    /// Downscales oversized images inside a staged media directory in place so EPUB packages stay lean.
    @discardableResult
    public static func optimizeMediaDirectory(at dirURL: URL, maxEdge: Int = 1600, quality: CGFloat = 0.86) -> Int {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: dirURL,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return 0 }
        let supported: Set<String> = ["jpg", "jpeg", "png", "tif", "tiff", "webp", "bmp"]
        var optimized = 0
        for case let fileURL as URL in enumerator {
            guard supported.contains(fileURL.pathExtension.lowercased()) else { continue }
            guard let src = CGImageSourceCreateWithURL(fileURL as CFURL, nil),
                  let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
                  let pw = props[kCGImagePropertyPixelWidth] as? Int,
                  let ph = props[kCGImagePropertyPixelHeight] as? Int else { continue }
            guard max(pw, ph) > maxEdge,
                  let cgImage = CGImageSourceCreateImageAtIndex(src, 0, nil) else { continue }
            let ext = fileURL.pathExtension.lowercased()
            if ext == "png" {
                let scale = CGFloat(maxEdge) / CGFloat(max(pw, ph))
                let nw = max(1, Int((CGFloat(pw) * scale).rounded()))
                let nh = max(1, Int((CGFloat(ph) * scale).rounded()))
                guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                      let ctx = CGContext(
                        data: nil, width: nw, height: nh,
                        bitsPerComponent: 8, bytesPerRow: 0,
                        space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                      ) else { continue }
                ctx.interpolationQuality = .high
                ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: nw, height: nh))
                guard let resized = ctx.makeImage(),
                      let dest = CGImageDestinationCreateWithURL(fileURL as CFURL, UTType.png.identifier as CFString, 1, nil) else { continue }
                CGImageDestinationAddImage(dest, resized, nil)
                if CGImageDestinationFinalize(dest) { optimized += 1 }
            } else if writeResizedJPEG(cgImage, to: fileURL, maxEdge: maxEdge, quality: quality) {
                optimized += 1
            }
        }
        return optimized
    }

    // MARK: - Plain Text Fallback for Embedded Figures

    public static func convertMarkdownImagesToPlainTextPlaceholders(
        _ markdown: String,
        lang: AppLanguage
    ) -> String {
        let range = NSRange(markdown.startIndex..<markdown.endIndex, in: markdown)
        let matches = markdownImageRegex.matches(in: markdown, range: range)
        guard !matches.isEmpty else { return markdown }
        var result = markdown
        for m in matches.reversed() {
            guard let fullR = Range(m.range, in: result),
                  m.numberOfRanges >= 2,
                  let capR = Range(m.range(at: 1), in: result) else { continue }
            let caption = String(result[capR]).trimmingCharacters(in: .whitespacesAndNewlines)
            let placeholder: String
            if caption.isEmpty {
                placeholder = L10n.t("[插图]", "[Figure]", lang)
            } else {
                placeholder = L10n.t("[插图：\(caption)]", "[Figure: \(caption)]", lang)
            }
            result.replaceSubrange(fullR, with: placeholder)
        }
        return result
    }

    private static func renderPageCGImage(_ page: PDFPage, dpi: CGFloat) -> CGImage? {
        let bounds = page.bounds(for: .mediaBox)
        let scale = dpi / 72.0
        let w = max(1, Int((bounds.width * scale).rounded()))
        let h = max(1, Int((bounds.height * scale).rounded()))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                data: nil, width: w, height: h,
                bitsPerComponent: 8, bytesPerRow: 0,
                space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
              ) else { return nil }
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.scaleBy(x: scale, y: scale)
        page.draw(with: .mediaBox, to: ctx)
        return ctx.makeImage()
    }
}
