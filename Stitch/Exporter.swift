import Foundation
import CoreGraphics
import CoreText
import ImageIO
import UniformTypeIdentifiers

struct ExportLayout {
    let draft: Draft
    let border: Int
    let footer: Int
    let fullWidth: Int
    let fullHeight: Int
    let scale: Double
    let width: Int
    let height: Int
    let starts: [Int]

    init(_ draft: Draft, watermark: Bool) {
        self.draft = draft
        border = draft.canvasWidth * draft.style.border / 100
        footer = watermark ? max(12, draft.canvasWidth * 25 / 1_000 + 8) : 0
        fullWidth = draft.canvasWidth + border * 2
        fullHeight = draft.contentHeight + border * 2 + footer
        if draft.format == .jpg {
            scale = min(1, 65_000 / Double(max(1, max(fullHeight, fullWidth))))
        } else if draft.format == .heic {
            let longest = Double(max(1, max(fullHeight, fullWidth)))
            let pixels = max(1, Double(fullWidth) * Double(fullHeight))
            scale = min(1, min(8_192 / longest, sqrt(20_000_000 / pixels)))
        } else {
            scale = 1
        }
        width = max(1, Int((Double(fullWidth) * scale).rounded(.down)))
        height = max(1, Int((Double(fullHeight) * scale).rounded(.down)))
        var cursor = border
        starts = draft.slices.indices.map { index in
            defer { cursor += draft.slices[index].visibleHeight - draft.removed(at: index) }
            return cursor
        }
    }
}

enum Exporter {
    static let bandHeight = 160

    static func write(_ layout: ExportLayout, to directory: URL,
                      image: (Source) async throws -> CGImage = { try await Screenshots.image($0) },
                      progress: (Double) async -> Void = { _ in }) async throws -> URL {
        guard layout.width <= 24_000, layout.height <= 2_000_000, !layout.draft.needsReview else {
            throw StitchError.dimensions
        }
        let pixels = Int64(layout.width) * Int64(layout.height)
        let available = try directory.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity
        let stagedBitmap = layout.draft.format == .jpg || layout.draft.format == .heic
        let required = pixels * (stagedBitmap ? 6 : 5) + 16_000_000
        if let available, Int64(available) < required { throw StitchError.space }

        let url = directory.appendingPathComponent("Screenshot-Stitch.\(layout.draft.format.rawValue)")
        let raw = directory.appendingPathComponent("bitmap")
        let color = CGColorSpace(name: CGColorSpace.sRGB)!
        var png: UnsafeMutableRawPointer?
        var file: FileHandle?
        var pdf: CGContext?
        let pageRows = max(bandHeight, Int(Double(layout.width) * 1.42))
        let points = min(1, 612 / Double(layout.width))
        let outer = CGRect(x: layout.border, y: layout.border + layout.footer,
                           width: layout.draft.canvasWidth, height: layout.draft.contentHeight)
        let masks = MosaicRenderer.regions(layout.draft.masks, content: outer)
        switch layout.draft.format {
        case .png:
            png = url.withUnsafeFileSystemRepresentation { stitch_png_open($0, Int32(layout.width), Int32(layout.height)) }
            guard png != nil else { throw StitchError.write }
        case .jpg, .heic:
            try Data().write(to: raw)
            file = try FileHandle(forWritingTo: raw)
        case .pdf:
            var media = CGRect(x: 0, y: 0, width: Double(layout.width) * points, height: Double(pageRows) * points)
            pdf = CGContext(url as CFURL, mediaBox: &media, nil)
            guard pdf != nil else { throw StitchError.write }
        }
        defer {
            if let png { stitch_png_close(png) }
            try? file?.close()
            try? FileManager.default.removeItem(at: raw)
        }

        var index = 0
        var cached: (image: CGImage, effects: [MosaicRenderer.Effect])?
        var y = 0
        while y < layout.height {
            try Task.checkCancellation()
            let pageStart = y / pageRows * pageRows
            let pageHeight = min(pageRows, layout.height - pageStart)
            let rows = min(bandHeight, pageStart + pageHeight - y)
            guard let band = CGContext(data: nil, width: layout.width, height: rows, bitsPerComponent: 8,
                                       bytesPerRow: layout.width * 4, space: color,
                                       bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
                  let data = band.data else { throw StitchError.write }
            band.setFillColor(layout.draft.style.palette.color)
            band.fill(CGRect(x: 0, y: 0, width: layout.width, height: rows))
            band.saveGState()
            band.translateBy(x: 0, y: CGFloat(y + rows) - CGFloat(layout.fullHeight) * layout.scale)
            band.scaleBy(x: layout.scale, y: layout.scale)
            let viewport = CGRect(x: 0, y: CGFloat(layout.fullHeight) - CGFloat(y + rows) / layout.scale,
                                  width: CGFloat(layout.fullWidth), height: CGFloat(rows) / layout.scale)
            let radius = min(Double(outer.width), Double(outer.height)) * Double(layout.draft.style.radius) / 100
            if radius > 0 {
                band.addPath(CGPath(roundedRect: outer, cornerWidth: radius, cornerHeight: radius, transform: nil))
                band.clip()
            }
            band.setFillColor(CGColor(gray: 1, alpha: 1))
            band.fill(outer)

            while index < layout.draft.slices.count {
                let slice = layout.draft.slices[index]
                let removed = layout.draft.removed(at: index)
                let start = layout.starts[index]
                let end = start + slice.visibleHeight - removed
                guard Double(start) * layout.scale < Double(y + rows) else { break }
                if Double(end) * layout.scale > Double(y) {
                    let x = layout.border + (layout.draft.canvasWidth - slice.width) / 2
                    let visible = CGRect(x: x, y: layout.fullHeight - end, width: slice.width, height: end - start)
                    let bottom = layout.fullHeight - start + slice.top + removed - slice.height
                    let imageRect = CGRect(x: x, y: bottom, width: slice.width, height: slice.height)
                    if cached == nil {
                        let original = try await image(slice.source)
                        let effects = MosaicRenderer.prepareEffects(masks.filter { $0.rect.intersects(visible) },
                                                                    image: original, imageRect: imageRect,
                                                                    rasterScale: layout.scale)
                        cached = (original, effects)
                    }
                    guard let cached else { throw StitchError.image }
                    band.saveGState()
                    band.clip(to: visible)
                    band.interpolationQuality = .high
                    band.draw(cached.image, in: imageRect)
                    MosaicRenderer.drawEffects(cached.effects, visible: visible.intersection(viewport), in: band)
                    band.restoreGState()
                }
                guard Double(end) * layout.scale <= Double(y + rows) else { break }
                cached = nil
                index += 1
            }
            MosaicRenderer.drawCovers(masks, visible: viewport, in: band)
            band.restoreGState()
            if layout.footer > 0, Double(layout.fullHeight - layout.border - layout.footer) * layout.scale < Double(y + rows) {
                watermark(band, layout: layout, offset: y + rows)
            }
            let bytes = data.assumingMemoryBound(to: UInt8.self)
            for i in 0..<(layout.width * rows) { bytes[4 * i + 3] = 255 }
            if let png, !stitch_png_rows(png, bytes, Int32(rows)) { throw StitchError.write }
            if let file { try file.write(contentsOf: Data(bytes: bytes, count: layout.width * rows * 4)) }
            if let pdf {
                if y == pageStart {
                    var rect = CGRect(x: 0, y: 0, width: Double(layout.width) * points, height: Double(pageHeight) * points)
                    let box = Data(bytes: &rect, count: MemoryLayout<CGRect>.size)
                    pdf.beginPDFPage([kCGPDFContextMediaBox: box] as CFDictionary)
                }
                guard let tile = band.makeImage() else { throw StitchError.write }
                pdf.draw(tile, in: CGRect(x: 0, y: Double(pageStart + pageHeight - y - rows) * points,
                                          width: Double(layout.width) * points, height: Double(rows) * points))
                if y + rows == pageStart + pageHeight { pdf.endPDFPage() }
            }
            y += rows
            await progress(0.83 * Double(y) / Double(layout.height))
        }
        try Task.checkCancellation()
        if let png, !stitch_png_finish(png) { throw StitchError.write }
        if let file {
            try file.synchronize()
            try file.close()
            if layout.draft.format == .heic {
                try writeHEIC(layout, raw: raw, url: url, color: color)
            } else {
                let ok = raw.withUnsafeFileSystemRepresentation { source in
                    url.withUnsafeFileSystemRepresentation { target in
                        stitch_jpeg_write(source, target, Int32(layout.width), Int32(layout.height))
                    }
                }
                guard ok else { throw StitchError.write }
            }
        }
        pdf?.closePDF()
        try Task.checkCancellation()
        if layout.draft.format == .pdf {
            let pages = (layout.height + pageRows - 1) / pageRows
            guard CGPDFDocument(url as CFURL)?.numberOfPages == pages else { throw StitchError.write }
        } else {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  props[kCGImagePropertyPixelWidth] as? Int == layout.width,
                  props[kCGImagePropertyPixelHeight] as? Int == layout.height,
                  CGImageSourceGetCount(source) == 1 else { throw StitchError.write }
        }
        await progress(1)
        return url
    }

    private static func writeHEIC(_ layout: ExportLayout, raw: URL, url: URL, color: CGColorSpace) throws {
        guard let provider = CGDataProvider(url: raw as CFURL),
              let image = CGImage(width: layout.width, height: layout.height, bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: layout.width * 4, space: color,
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent),
              let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.heic.identifier as CFString, 1, nil)
        else { throw StitchError.write }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw StitchError.write }
    }

    private static func watermark(_ context: CGContext, layout: ExportLayout, offset: Int) {
        let size = max(0.1, Double(layout.width) * 0.013)
        let text = L.t("app.name")
        let font = CTFontCreateWithName("Helvetica" as CFString, size, nil)
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0.3, alpha: 1)
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
        let span = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        let baseline = Double(offset) - Double(layout.fullHeight - layout.border - 5) * layout.scale
        context.setFillColor(CGColor(gray: 0.97, alpha: 1))
        let top = Double(offset) - Double(layout.fullHeight - layout.border - layout.footer) * layout.scale
        context.fill(CGRect(x: 0, y: top - Double(layout.footer) * layout.scale,
                            width: Double(layout.width), height: Double(layout.footer) * layout.scale))
        context.textPosition = CGPoint(x: max(1, Double(layout.width) - span - 12 * layout.scale), y: baseline)
        CTLineDraw(line, context)
    }

}
