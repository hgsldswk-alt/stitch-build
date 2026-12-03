import AVFoundation
import CoreGraphics
import Foundation

enum RecordingError: LocalizedError {
    case unreadable, tooLong, noScroll, tooManyFrames

    var errorDescription: String? {
        switch self {
        case .unreadable: return L.t("recording.error.read")
        case .tooLong: return L.t("recording.error.duration")
        case .noScroll: return L.t("recording.error.scroll")
        case .tooManyFrames: return L.t("recording.error.frames")
        }
    }
}

struct RecordingSelection {
    let sources: [Source]
    let gaps: Set<Int>
}

final class RecordingDecoder {
    static let timescale: CMTimeScale = 600
    static let maximumDuration = 180.0

    private let asset: AVURLAsset
    private let generator: AVAssetImageGenerator

    init(url: URL, limit: Int? = nil) {
        asset = AVURLAsset(url: url)
        generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = CMTime(value: 26, timescale: Self.timescale)
        generator.requestedTimeToleranceAfter = CMTime(value: 14, timescale: Self.timescale)
        if let limit { generator.maximumSize = CGSize(width: limit, height: limit) }
    }

    func inspect() async throws -> (start: Int64, end: Int64, width: Int, height: Int) {
        let duration = try await asset.load(.duration)
        guard duration.seconds.isFinite, duration.seconds > 0 else { throw RecordingError.unreadable }
        guard duration.seconds <= Self.maximumDuration else { throw RecordingError.tooLong }
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw RecordingError.unreadable }
        let size = try await track.load(.naturalSize)
        let transform = try await track.load(.preferredTransform)
        let range = try await track.load(.timeRange)
        let displaySize = CGRect(origin: .zero, size: size).applying(transform).standardized.size
        guard displaySize.width >= 40, displaySize.height >= 40 else { throw RecordingError.unreadable }
        let clipEnd = CMTimeMinimum(duration, CMTimeRangeGetEnd(range))
        let start = max(0, CMTimeConvertScale(range.start, timescale: Self.timescale, method: .roundTowardPositiveInfinity).value)
        let end = CMTimeConvertScale(clipEnd, timescale: Self.timescale, method: .roundTowardZero).value
        guard end > start else { throw RecordingError.unreadable }
        return (start, max(start, end - 26), Int(displaySize.width.rounded()), Int(displaySize.height.rounded()))
    }

    func frame(at tick: Int64) async throws -> (image: CGImage, tick: Int64) {
        try Task.checkCancellation()
        let time = CMTime(value: tick, timescale: Self.timescale)
        let result: (image: CGImage, actualTime: CMTime)
        do {
            result = try await image(at: time)
        } catch {
            try Task.checkCancellation()
            let tolerance = generator.requestedTimeToleranceBefore
            generator.requestedTimeToleranceBefore = .positiveInfinity
            defer { generator.requestedTimeToleranceBefore = tolerance }
            result = try await image(at: time)
        }
        try Task.checkCancellation()
        let actual = CMTimeConvertScale(result.actualTime, timescale: Self.timescale, method: .roundHalfAwayFromZero)
        return (result.image, actual.isNumeric ? actual.value : tick)
    }

    private func image(at time: CMTime) async throws -> (image: CGImage, actualTime: CMTime) {
        try await withTaskCancellationHandler {
            try await generator.image(at: time)
        } onCancel: {
            self.generator.cancelAllCGImageGeneration()
        }
    }
}

struct RecordingFingerprint {
    enum Motion: Equatable {
        case still, vertical(Int), unclear
    }

    static let width = 48
    static let height = 192
    let pixels: [UInt8]

    init(pixels: [UInt8]) {
        precondition(pixels.count == Self.width * Self.height)
        self.pixels = pixels
    }

    init(_ image: CGImage) throws {
        let width = Self.width
        let height = Self.height
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue), let data = context.data else {
            throw StitchError.image
        }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        pixels = Array(UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: width * height))
    }

    func motion(to next: Self) -> Motion {
        let baseline = difference(to: next, shift: 0)
        guard baseline > 2.0 else { return .still }
        let reach = Self.height * 7 / 10
        var candidates: [(shift: Int, difference: Double)] = []
        for shift in -reach...reach where abs(shift) >= 2 {
            let score = difference(to: next, shift: shift)
            if score < 16, score < baseline * 0.64, baseline - score > 1.5 {
                candidates.append((shift, score))
            }
        }
        guard let best = candidates.min(by: { $0.difference < $1.difference }) else { return .unclear }
        let ambiguous = candidates.contains {
            abs($0.shift - best.shift) > Self.height / 24 &&
            $0.difference - best.difference < max(0.8, best.difference * 0.22)
        }
        return ambiguous ? .unclear : .vertical(best.shift)
    }

    private func difference(to next: Self, shift: Int) -> Double {
        let margin = Self.height / 9
        let start = max(margin, margin - shift)
        let end = min(Self.height - margin, Self.height - margin - shift)
        var total = 0
        var count = 0
        for y in stride(from: start, to: end, by: 4) {
            let a = (y + shift) * Self.width
            let b = y * Self.width
            for x in stride(from: 4, to: Self.width - 3, by: 5) {
                total += abs(Int(pixels[a + x]) - Int(next.pixels[b + x]))
                count += 1
            }
        }
        return Double(total) / Double(max(1, count))
    }
}

enum RecordingSampling {
    static let maximumFrames = 300
    private static let shortestStep: Int64 = 60
    private static let longestStep: Int64 = 240
    private static let targetShift = RecordingFingerprint.height * 49 / 100

    static func extract(_ url: URL, progress: (Double) async -> Void) async throws -> RecordingSelection {
        let decoder = RecordingDecoder(url: url, limit: 384)
        let clip = try await decoder.inspect()
        let first = try await probe(decoder, at: clip.start)
        var ticks = [first.tick]
        var gaps = Set<Int>()
        var previous = first
        var pending: (tick: Int64, position: Int)?
        var direction: Int?
        var previousRequest = clip.start
        var step = longestStep / 2
        var position = 0
        var committed = 0
        var continuingGap = false

        func keep(_ tick: Int64, gap: Bool = false) throws {
            guard tick > (ticks.last ?? -1) else { return }
            guard ticks.count < maximumFrames else { throw RecordingError.tooManyFrames }
            if gap { gaps.insert(ticks.count) }
            ticks.append(tick)
        }

        while previousRequest < clip.end {
            try Task.checkCancellation()
            let request = min(clip.end, previousRequest + step)
            let candidate = try await probe(decoder, at: request)
            let movement = previous.sample.motion(to: candidate.sample)
            if case .unclear = movement, request - previousRequest > shortestStep {
                step = max(shortestStep, (request - previousRequest) / 2)
                continue
            }
            switch movement {
            case .still:
                step = min(longestStep, step + 48)
            case .vertical(let shift):
                let sign = shift > 0 ? 1 : -1
                direction = direction ?? sign
                var delta = shift * (direction ?? sign)
                var nextPosition = position + delta
                if ticks.count == 1, nextPosition < -RecordingFingerprint.height / 8 {
                    direction = sign
                    delta = -delta
                    nextPosition = -nextPosition
                    pending = nil
                }
                if let pending, delta > 0, nextPosition > pending.position,
                   nextPosition - committed > RecordingFingerprint.height * 2 / 3 {
                    try keep(pending.tick)
                    committed = pending.position
                }
                position = nextPosition
                if position > committed {
                    if position > (pending?.position ?? committed) { pending = (candidate.tick, position) }
                    if delta > 0, position - committed >= targetShift {
                        try keep(candidate.tick)
                        pending = nil
                        committed = position
                    }
                }
                let elapsed = max(shortestStep, candidate.tick - previous.tick)
                previous = candidate
                continuingGap = false
                let desired = elapsed / Int64(max(1, abs(shift))) * 21
                step = min(longestStep, max(shortestStep, min(step + 48, desired)))
            case .unclear:
                if let pending { try keep(pending.tick) }
                if continuingGap, candidate.tick > (ticks.last ?? -1) {
                    ticks[ticks.count - 1] = candidate.tick
                } else {
                    let count = ticks.count
                    try keep(candidate.tick, gap: true)
                    continuingGap = ticks.count > count
                }
                pending = nil
                position = 0
                committed = 0
                previous = candidate
            }
            previousRequest = request
            await progress(Double(request - clip.start) / Double(max(1, clip.end - clip.start)))
        }
        if let pending { try keep(pending.tick) }
        guard ticks.count >= 2, let direction else { throw RecordingError.noScroll }
        if direction < 0 {
            gaps = Set(gaps.map { ticks.count - $0 })
            ticks.reverse()
        }
        let filename = url.lastPathComponent
        let sources = ticks.map { source(video: filename, tick: $0, width: clip.width, height: clip.height) }
        return RecordingSelection(sources: sources, gaps: gaps)
    }

    static func source(video: String, tick: Int64, width: Int, height: Int) -> Source {
        let id = "\(video)#\(tick)"
        return Source(id: id, fingerprint: id, date: Date(timeIntervalSince1970: Double(tick) / 600),
                      width: width, height: height, recordingFrame: RecordingFrame(video: video, tick: tick))
    }

    private static func probe(_ decoder: RecordingDecoder, at tick: Int64) async throws -> (tick: Int64, sample: RecordingFingerprint) {
        let frame = try await decoder.frame(at: tick)
        return (frame.tick, try autoreleasepool { try RecordingFingerprint(frame.image) })
    }
}
