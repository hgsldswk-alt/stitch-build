import Foundation
import UIKit
import ImageIO
import Photos
import CryptoKit
import CoreTransferable
import UniformTypeIdentifiers

struct PickedImage: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { received in
            let url = try ProjectStore.uniqueInput()
            try FileManager.default.copyItem(at: received.file, to: url)
            return Self(url: url)
        }
    }
}

enum Screenshots {
    static func recent() -> [Source] {
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "(mediaSubtype & %d) != 0", PHAssetMediaSubtype.photoScreenshot.rawValue)
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.fetchLimit = 40
        let fetched = PHAsset.fetchAssets(with: .image, options: options)
        return (0..<fetched.count).map { source(fetched.object(at: $0)) }.sorted(by: ordered)
    }

    static func ordered(_ first: Source, _ second: Source) -> Bool {
        first.date == second.date ? first.id < second.id : first.date < second.date
    }

    static func source(_ asset: PHAsset) -> Source {
        let id = asset.localIdentifier
        return Source(id: id, fingerprint: id, date: asset.creationDate ?? .distantPast,
                      asset: id, width: asset.pixelWidth, height: asset.pixelHeight)
    }

    static func groups(_ photos: [Source]) -> [[Source]] {
        var result: [[Source]] = []
        for source in photos.sorted(by: ordered) {
            if let last = result.last?.last, last.width == source.width, last.height == source.height,
               source.date.timeIntervalSince(last.date) <= 90 {
                result[result.count - 1].append(source)
            } else {
                result.append([source])
            }
        }
        return Array(result.reversed())
    }

    static func image(_ source: Source, limit: Int? = nil) async throws -> CGImage {
        try Task.checkCancellation()
        if let frame = source.recordingFrame {
            let decoder = RecordingDecoder(url: ProjectStore.inputs.appendingPathComponent(frame.video), limit: limit)
            return try await decoder.frame(at: frame.tick).image
        }
        if let file = source.file {
            return try decode(ProjectStore.inputs.appendingPathComponent(file), limit: limit)
        }
        guard let id = source.asset,
              let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject else {
            throw StitchError.noSource
        }
        let options = PHImageRequestOptions()
        options.isSynchronous = true
        options.isNetworkAccessAllowed = false
        options.version = .current
        options.deliveryMode = .highQualityFormat
        if let limit {
            var result: CGImage?
            PHImageManager.default().requestImage(for: asset,
                targetSize: CGSize(width: limit, height: limit), contentMode: .aspectFit, options: options) { image, info in
                if info?[PHImageResultIsDegradedKey] as? Bool != true { result = image?.cgImage }
            }
            guard let result else { throw StitchError.noSource }
            return result
        }
        var result: CGImage?
        PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) { data, _, _, _ in
            if let data, let input = CGImageSourceCreateWithData(data as CFData, nil) {
                result = try? decode(input)
            }
        }
        guard let result else { throw StitchError.noSource }
        return result
    }

    static func decode(_ url: URL, limit: Int? = nil) throws -> CGImage {
        let options = limit.map { _ in [kCGImageSourceShouldCache: false] as CFDictionary }
        guard let input = CGImageSourceCreateWithURL(url as CFURL, options) else { throw StitchError.image }
        return try decode(input, limit: limit)
    }

    private static func decode(_ input: CGImageSource, limit: Int? = nil) throws -> CGImage {
        let maxPixels: Int
        if let limit {
            maxPixels = limit
        } else {
            let p = CGImageSourceCopyPropertiesAtIndex(input, 0, nil) as? [CFString: Any]
            let width = p?[kCGImagePropertyPixelWidth] as? Int ?? 0
            let height = p?[kCGImagePropertyPixelHeight] as? Int ?? 0
            guard width > 0, height > 0 else { throw StitchError.image }
            maxPixels = max(width, height)
        }
        var options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                       kCGImageSourceCreateThumbnailWithTransform: true,
                                       kCGImageSourceThumbnailMaxPixelSize: maxPixels]
        if limit != nil { options[kCGImageSourceShouldCacheImmediately] = true }
        guard let image = CGImageSourceCreateThumbnailAtIndex(input, 0, options as CFDictionary) else { throw StitchError.image }
        return image
    }

    static func imported(_ url: URL, date: Date? = nil, id: String? = nil) throws -> Source {
        guard let input = CGImageSourceCreateWithURL(url as CFURL, nil),
              let p = CGImageSourceCopyPropertiesAtIndex(input, 0, nil) as? [CFString: Any],
              let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int,
              w > 0, h > 0 else { throw StitchError.image }
        let exif = p[kCGImagePropertyExifDictionary] as? [CFString: Any]
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        let capture = (exif?[kCGImagePropertyExifDateTimeOriginal] as? String).flatMap { formatter.date(from: $0) }
        let rotated = (p[kCGImagePropertyOrientation] as? Int ?? 1) >= 5
        let fingerprint = try id ?? Self.fingerprint(of: url)
        return Source(id: id ?? url.lastPathComponent, fingerprint: fingerprint,
                      date: date ?? capture ?? .distantFuture,
                      file: url.lastPathComponent, asset: nil, width: rotated ? h : w, height: rotated ? w : h)
    }

    private static func fingerprint(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hash = SHA256()
        while try autoreleasepool(invoking: {
            try Task.checkCancellation()
            guard let data = try handle.read(upToCount: 256 * 1024), !data.isEmpty else { return false }
            hash.update(data: data)
            return true
        }) {}
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func save(_ url: URL) async throws {
        let authorization = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard authorization == .authorized || authorization == .limited else { throw StitchError.photos }
        try Task.checkCancellation()
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetCreationRequest.forAsset().addResource(with: .photo, fileURL: url, options: nil)
        }
    }
}

enum ProjectStore {
    static var root: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent(Launch.seed ? "StitchSeed" : "Stitch", isDirectory: true)
    }
    static var inputs: URL { root.appendingPathComponent("Inputs", isDirectory: true) }
    static var outputs: URL { root.appendingPathComponent("Exports", isDirectory: true) }
    static var work: URL { root.appendingPathComponent("Work", isDirectory: true) }

    static func setup() throws {
        for url in [inputs, outputs, work] { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
        var folder = root
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        try clear(work, keeping: [])
    }

    static func clear(_ folder: URL, keeping names: Set<String>) throws {
        for url in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            where !names.contains(url.lastPathComponent) {
            try FileManager.default.removeItem(at: url)
        }
    }

    static func uniqueInput() throws -> URL {
        try FileManager.default.createDirectory(at: inputs, withIntermediateDirectories: true)
        return inputs.appendingPathComponent(UUID().uuidString)
    }

    static func read<T: Decodable>(_ type: T.Type, _ name: String) -> T? {
        try? JSONDecoder().decode(type, from: Data(contentsOf: root.appendingPathComponent(name)))
    }

    static func write<T: Encodable>(_ value: T, _ name: String) throws {
        try JSONEncoder().encode(value).write(to: root.appendingPathComponent(name), options: .atomic)
    }
}
