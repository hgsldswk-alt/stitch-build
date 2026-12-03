import CoreGraphics
import Foundation
import Vision

struct PreparedDraft {
    var draft: Draft
    let thumbnails: [CGImage]
}

enum Preparation {
    static let recordingThumbnailWidth = 132
    static let recordingThumbnailHeight = 300

    static func suggestion(_ groups: [[Source]]) async -> [Source] {
        guard let group = groups.first, group.count >= 2 else { return groups.first ?? [] }
        var chosen = Array(group.suffix(2))
        for source in group.dropLast(2).reversed() {
            guard !Task.isCancelled, let next = chosen.first,
                  let a = try? await Screenshots.image(source, limit: 360),
                  let b = try? await Screenshots.image(next, limit: 360),
                  let first = try? hashes(a, height: a.height),
                  let second = try? hashes(b, height: b.height) else { break }
            let chrome = Alignment.chrome([first, second])
            let match = Alignment.match(cropped(first, top: chrome.top, bottom: chrome.bottom),
                                        cropped(second, top: chrome.top, bottom: chrome.bottom))
            guard !match.uncertain || match.alternate != nil else { break }
            chosen.insert(source, at: 0)
        }
        return chosen
    }

    static func make(_ sources: [Source], mode: WidthMode, progress: (Double) async -> Void) async throws -> PreparedDraft {
        guard sources.count >= 2, let narrow = sources.map(\.width).min(),
              let wide = sources.map(\.width).max(), narrow > 0 else { throw StitchError.project }
        let width = mode == .fit ? narrow : wide
        var slices: [Slice] = []
        var rows: [[RowHash]] = []
        var thumbnails: [CGImage] = []
        for (index, source) in sources.enumerated() {
            try Task.checkCancellation()
            let image = try await Screenshots.image(source)
            let sw = mode == .fit ? width : image.width
            let sh = max(1, Int((Double(image.height) * Double(sw) / Double(image.width)).rounded()))
            slices.append(Slice(source: source, width: sw, height: sh, top: 0, bottom: 0))
            rows.append(try hashes(image, height: sh))
            thumbnails.append(try thumbnail(image, maxWidth: sources.count >= 20 ? 264 : 420))
            await progress(0.6 * Double(index + 1) / Double(sources.count))
        }

        let chrome = narrow == wide ? Alignment.chrome(rows) : (top: 0, bottom: 0)
        for index in slices.indices {
            slices[index].top = index == 0 ? 0 : chrome.top
            slices[index].bottom = index == slices.count - 1 ? 0 : chrome.bottom
            rows[index] = cropped(rows[index], top: chrome.top, bottom: chrome.bottom)
        }
        var seams: [Seam] = []
        var prior: [Int] = []
        for index in 1..<slices.count {
            try Task.checkCancellation()
            let preceding = rows[index - 1]
            let following = rows[index]
            let similarScale = mode == .fit || slices[index - 1].width == slices[index].width
            let expected = prior.count >= 2 ? prior.sorted()[prior.count / 2] : nil
            let match = similarScale
                ? Alignment.match(preceding, following, expected: expected, cancelled: { Task.isCancelled })
                : AlignmentMatch()
            let changedTheme = abs(average(preceding) - average(following)) > 58
            let leavesContent = match.overlap < slices[index - 1].visibleHeight - (seams.last?.overlap ?? 0)
            let horizontalDrift = !match.uncertain && registrationDisagrees(
                thumbnails[index - 1], thumbnails[index], scaledHeight: slices[index - 1].height,
                offset: preceding.count - match.overlap)
            let needsReview = match.uncertain || changedTheme || !leavesContent || horizontalDrift
            if !needsReview { prior.append(match.overlap) }
            seams.append(Seam(id: index, automatic: needsReview ? 0 : match.overlap,
                              alternate: match.alternate ?? (needsReview && match.overlap > 0 ? match.overlap : nil),
                              overlap: needsReview ? 0 : match.overlap,
                              uncertain: needsReview, confirmed: !needsReview,
                              secondCandidate: match.secondCandidate))
            await progress(0.6 + 0.4 * Double(index) / Double(sources.count - 1))
        }
        try Task.checkCancellation()
        return PreparedDraft(draft: Draft(slices: slices, seams: seams, canvasWidth: width, mode: mode,
                                               detectedTop: chrome.top, detectedBottom: chrome.bottom),
                             thumbnails: thumbnails)
    }

    static func makeRecording(_ sources: [Source], gaps: Set<Int>,
                              progress: (Double) async -> Void) async throws -> PreparedDraft {
        guard sources.count >= 2, let first = sources.first, let frame = first.recordingFrame else {
            throw RecordingError.noScroll
        }
        let decoder = RecordingDecoder(url: ProjectStore.inputs.appendingPathComponent(frame.video))
        let sampleIndices = Set([0, sources.count / 3, sources.count * 2 / 3, sources.count - 1]).sorted()
        var samples: [[RowHash]] = []
        for index in sampleIndices {
            let raster = try await recordingRows(sources[index], decoder: decoder)
            samples.append(raster.rows)
        }
        let chrome = Alignment.chrome(samples)
        samples.removeAll()
        var slices: [Slice] = []
        var seams: [Seam] = []
        var thumbnails: [CGImage] = []
        var previous: [RowHash] = []
        for (index, source) in sources.enumerated() {
            let raster = try await recordingRows(source, decoder: decoder)
            let croppedRows = cropped(raster.rows, top: chrome.top, bottom: chrome.bottom)
            slices.append(Slice(source: source, width: source.width, height: source.height,
                                top: index == 0 ? 0 : chrome.top,
                                bottom: index == sources.count - 1 ? 0 : chrome.bottom))
            if let prior = thumbnails.last {
                seams.append(recordingSeam(index, previous, croppedRows, prior, raster.thumbnail,
                                           height: source.height, gap: gaps.contains(index)))
            }
            previous = croppedRows
            thumbnails.append(raster.thumbnail)
            await progress(Double(index + 1) / Double(sources.count))
        }
        try Task.checkCancellation()
        let draft = Draft(slices: slices, seams: seams, canvasWidth: first.width, mode: .fit,
                          detectedTop: chrome.top, detectedBottom: chrome.bottom)
        return PreparedDraft(draft: draft, thumbnails: thumbnails)
    }

    static func replaceRecordingFrame(in draft: Draft, at index: Int, with source: Source) async throws -> (Draft, CGImage) {
        guard index > 0, draft.slices.indices.contains(index), let frame = source.recordingFrame,
              draft.slices[index].source.recordingFrame?.video == frame.video else { throw StitchError.project }
        let decoder = RecordingDecoder(url: ProjectStore.inputs.appendingPathComponent(frame.video))
        var result = draft
        let original = draft.slices[index]
        result.slices[index] = Slice(source: source, width: original.width, height: original.height,
                                     top: original.top, bottom: original.bottom)
        let before = try await recordingRows(result.slices[index - 1].source, decoder: decoder)
        let selected = try await recordingRows(source, decoder: decoder)

        func update(_ seam: Int, from a: (rows: [RowHash], thumbnail: CGImage),
                    to b: (rows: [RowHash], thumbnail: CGImage)) {
            let left = result.slices[seam - 1]
            let right = result.slices[seam]
            let leftRows = cropped(a.rows, top: max(left.top, draft.detectedTop),
                                   bottom: max(left.bottom, draft.detectedBottom))
            let rightRows = cropped(b.rows, top: max(right.top, draft.detectedTop),
                                    bottom: max(right.bottom, draft.detectedBottom))
            let exposedChrome = left.bottom < draft.detectedBottom || right.top < draft.detectedTop
            result.seams[seam - 1] = recordingSeam(seam, leftRows, rightRows, a.thumbnail, b.thumbnail,
                                                    height: source.height, gap: exposedChrome)
        }

        update(index, from: before, to: selected)
        if result.slices.indices.contains(index + 1) {
            let after = try await recordingRows(result.slices[index + 1].source, decoder: decoder)
            update(index + 1, from: selected, to: after)
        }
        try Task.checkCancellation()
        result.masks = []
        return (result, selected.thumbnail)
    }

    private static func recordingRows(_ source: Source, decoder: RecordingDecoder) async throws -> (rows: [RowHash], thumbnail: CGImage) {
        guard let frame = source.recordingFrame else { throw StitchError.project }
        let image = try await decoder.frame(at: frame.tick).image
        return try autoreleasepool {
            (try hashes(image, height: source.height),
             try thumbnail(image, maxWidth: recordingThumbnailWidth, maxHeight: recordingThumbnailHeight))
        }
    }

    private static func recordingSeam(_ index: Int, _ a: [RowHash], _ b: [RowHash], _ left: CGImage, _ right: CGImage,
                                      height: Int, gap: Bool) -> Seam {
        let match = Alignment.match(a, b, cancelled: { Task.isCancelled })
        let drift = !match.uncertain && registrationDisagrees(left, right, scaledHeight: height, offset: a.count - match.overlap)
        let suspicious = gap || match.uncertain || drift || abs(average(a) - average(b)) > 58
        let overlap = suspicious ? 0 : match.overlap
        return Seam(id: index, automatic: overlap, alternate: match.alternate ?? (suspicious && match.overlap > 0 ? match.overlap : nil),
                    overlap: overlap, uncertain: suspicious, confirmed: !suspicious, secondCandidate: match.secondCandidate)
    }

    private static func registrationDisagrees(_ a: CGImage, _ b: CGImage, scaledHeight: Int, offset: Int) -> Bool {
        guard a.width == b.width, a.height == b.height, offset > 0 else { return false }
        let request = VNTranslationalImageRegistrationRequest(targetedCGImage: b)
        do {
            try VNImageRequestHandler(cgImage: a, options: [:]).perform([request])
            guard let alignment = request.results?.first as? VNImageTranslationAlignmentObservation else { return false }
            let transform = alignment.alignmentTransform
            let scaledOffset = CGFloat(offset) * CGFloat(a.height) / CGFloat(scaledHeight)
            return abs(abs(transform.ty) - scaledOffset) <= max(5, scaledOffset * 0.12)
                && abs(transform.tx) > max(2, CGFloat(a.width) / 100)
        } catch { return false }
    }

    static func hashes(_ image: CGImage, height: Int) throws -> [RowHash] {
        let width = 32
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue), let data = context.data else {
            throw StitchError.image
        }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let values = data.assumingMemoryBound(to: UInt8.self)
        var previous: [UInt8]?
        return (0..<height).map { row in
            let current = Array(UnsafeBufferPointer(start: values + row * width, count: width))
            let hash = RowHash(current, previous: previous)
            previous = current
            return hash
        }
    }

    static func thumbnail(_ image: CGImage, maxWidth: Int = 420, maxHeight: Int? = nil) throws -> CGImage {
        let heightLimitedWidth = maxHeight.map { max(1, image.width * $0 / image.height) } ?? image.width
        let width = min(image.width, min(maxWidth, heightLimitedWidth))
        let height = max(1, Int(Double(image.height) * Double(width) / Double(image.width)))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw StitchError.image }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let preview = context.makeImage() else { throw StitchError.image }
        return preview
    }

    private static func cropped(_ rows: [RowHash], top: Int, bottom: Int) -> [RowHash] {
        Array(rows.dropFirst(top).dropLast(bottom))
    }

    private static func average(_ rows: [RowHash]) -> Int {
        let samples = rows.enumerated().filter { $0.offset.isMultiple(of: 24) }.flatMap { $0.element.pixels }
        return samples.reduce(0) { $0 + Int($1) } / max(1, samples.count)
    }
}
