import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

enum GridExporter {
    static func thumbnail(_ source: Source, limit: Int, in directory: URL = ProjectStore.inputs) throws -> CGImage {
        guard let file = source.file else { throw StitchError.noSource }
        return try Screenshots.decode(directory.appendingPathComponent(file), limit: limit)
    }

    static func write(_ draft: GridDraft, to directory: URL,
                      decode: (Source, Int) throws -> CGImage = { try GridExporter.thumbnail($0, limit: $1) },
                      progress: (Double) async -> Void = { _ in }) async throws -> URL {
        guard (1...Entitlement.maxGridSelection).contains(draft.sources.count),
              ExportFormat.gridFormats.contains(draft.format) else { throw StitchError.project }
        let layout = GridLayout(draft)
        let required = Int64(layout.width) * Int64(layout.height) * 6 + 16_000_000
        let available = try directory.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity
        if let available, Int64(available) < required { throw StitchError.space }

        let bitmap = directory.appendingPathComponent("grid-bitmap")
        let url = directory.appendingPathComponent("Screenshot-Stitch-Grid.\(draft.format.rawValue)")
        try Data().write(to: bitmap)
        defer { try? FileManager.default.removeItem(at: bitmap) }
        let file = try FileHandle(forWritingTo: bitmap)
        defer { try? file.close() }
        for row in 0..<layout.rows {
            try Task.checkCancellation()
            try autoreleasepool {
                try writeRow(row, draft: draft, layout: layout, decode: decode, to: file)
            }
            await progress(0.85 * Double(row + 1) / Double(layout.rows))
        }
        try file.synchronize()
        try Task.checkCancellation()
        let success = autoreleasepool {
            bitmap.withUnsafeFileSystemRepresentation { bitmapPath in
                url.withUnsafeFileSystemRepresentation { targetPath in
                    guard let bitmapPath, let targetPath else { return false }
                    let width = Int32(layout.width)
                    let height = Int32(layout.height)
                    return draft.format == .heic
                        ? stitch_heic_write(bitmapPath, targetPath, width, height)
                        : stitch_jpeg_write(bitmapPath, targetPath, width, height)
                }
            }
        }
        try Task.checkCancellation()
        let type: UTType = draft.format == .heic ? .heic : .jpeg
        guard success, let result = CGImageSourceCreateWithURL(url as CFURL, nil),
              let identifier = CGImageSourceGetType(result), (identifier as String) == type.identifier,
              CGImageSourceGetCount(result) == 1,
              let properties = CGImageSourceCopyPropertiesAtIndex(result, 0, nil) as? [CFString: Any],
              properties[kCGImagePropertyPixelWidth] as? Int == layout.width,
              properties[kCGImagePropertyPixelHeight] as? Int == layout.height else { throw StitchError.write }
        await progress(1)
        return url
    }

    private static func writeRow(_ row: Int, draft: GridDraft, layout: GridLayout,
                                 decode: (Source, Int) throws -> CGImage, to file: FileHandle) throws {
        let gap = row + 1 == layout.rows ? 0 : layout.spacing
        let height = layout.tileHeight + gap
        let stride = layout.width * 4
        guard let color = CGColorSpace(name: CGColorSpace.sRGB),
              let band = CGContext(data: nil, width: layout.width, height: height, bitsPerComponent: 8,
                                   bytesPerRow: stride, space: color, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
              let pixels = band.data else { throw StitchError.write }
        band.setFillColor(CGColor(gray: 1, alpha: 1))
        band.fill(CGRect(x: 0, y: 0, width: layout.width, height: height))
        band.interpolationQuality = .high

        let start = row * layout.columns
        let end = min(start + layout.columns, draft.sources.count)
        for index in start..<end {
            try Task.checkCancellation()
            try autoreleasepool {
                let image = try decode(draft.sources[index], layout.decodeLimit)
                guard max(image.width, image.height) <= layout.decodeLimit else { throw StitchError.image }
                let cell = CGRect(x: (index - start) * (layout.tileWidth + layout.spacing), y: gap,
                                  width: layout.tileWidth, height: layout.tileHeight)
                let scale = layout.full
                    ? min(cell.width / CGFloat(image.width), cell.height / CGFloat(image.height))
                    : cell.width / CGFloat(min(image.width, image.height))
                let width = CGFloat(image.width) * scale
                let height = CGFloat(image.height) * scale
                band.saveGState()
                band.clip(to: cell)
                band.draw(image, in: CGRect(x: cell.midX - width / 2, y: cell.midY - height / 2,
                                            width: width, height: height))
                band.restoreGState()
            }
        }
        try withExtendedLifetime(band) {
            try file.write(contentsOf: Data(bytesNoCopy: pixels, count: stride * height, deallocator: .none))
        }
    }
}
