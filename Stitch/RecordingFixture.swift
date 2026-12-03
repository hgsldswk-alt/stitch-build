#if DEBUG
import AVFoundation
import CoreGraphics
import CoreText
import CoreVideo
import Foundation
import SwiftUI

struct SeedRecordingPicker: View {
    let finish: (RecordingPick?) -> Void

    var body: some View {
        VStack(spacing: 12) {
            SheetTitle(title: L.t("recording.title"), id: "recording.picker.close")
            ActionButton(title: L.t("recording.fixture"), icon: "film", id: "recording.picker.sample") {
                finish(RecordingPick { folder in
                    let url = folder.appendingPathComponent("Scroll-\(UUID().uuidString).mp4")
                    try await RecordingFixture.write(to: url)
                    return url
                })
            }
            Spacer()
        }.padding(16)
    }
}

enum RecordingFixture {
    private static let width = 240
    private static let height = 432

    static func write(to url: URL, withGap: Bool = ProcessInfo.processInfo.arguments.contains("-seed-recording-gap")) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 360_000, AVVideoMaxKeyFrameIntervalKey: 6]
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
        ])
        let bitmap = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        let page = try drawPage(bitmap: bitmap)
        guard writer.canAdd(input) else { throw RecordingError.unreadable }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? RecordingError.unreadable }
        writer.startSession(atSourceTime: .zero)
        var ready = false
        defer {
            if !ready {
                if writer.status == .writing { writer.cancelWriting() }
                try? FileManager.default.removeItem(at: url)
            }
        }
        var offsets = Array(repeating: 0, count: 5) + (1...12).map { $0 * 24 }
        if withGap { offsets += (0...11).map { 830 + $0 * 24 } }
        offsets += Array(repeating: offsets.last ?? 0, count: 5)
        for (index, offset) in offsets.enumerated() {
            while !input.isReadyForMoreMediaData {
                guard writer.status == .writing else { throw writer.error ?? RecordingError.unreadable }
                try await Task.sleep(for: .milliseconds(10))
            }
            try Task.checkCancellation()
            try autoreleasepool {
                guard let pool = adaptor.pixelBufferPool else { throw RecordingError.unreadable }
                var pixelBuffer: CVPixelBuffer?
                guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pixelBuffer) == kCVReturnSuccess, let pixelBuffer,
                      let crop = page.cropping(to: CGRect(x: 0, y: offset, width: width, height: height))
                else { throw RecordingError.unreadable }
                CVPixelBufferLockBaseAddress(pixelBuffer, [])
                defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }
                guard let address = CVPixelBufferGetBaseAddress(pixelBuffer),
                      let context = CGContext(data: address, width: width, height: height, bitsPerComponent: 8,
                                                bytesPerRow: CVPixelBufferGetBytesPerRow(pixelBuffer),
                                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: bitmap)
                else { throw RecordingError.unreadable }
                context.draw(crop, in: CGRect(x: 0, y: 0, width: width, height: height))
                let time = CMTime(value: Int64(index), timescale: 12)
                guard adaptor.append(pixelBuffer, withPresentationTime: time) else {
                    throw writer.error ?? RecordingError.unreadable
                }
            }
        }
        input.markAsFinished()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            writer.finishWriting { continuation.resume() }
        }
        try Task.checkCancellation()
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard writer.status == .completed, (1...2_000_000).contains(size) else {
            throw writer.error ?? RecordingError.unreadable
        }
        ready = true
    }

    private static func drawPage(bitmap: UInt32) throws -> CGImage {
        let pageHeight = 1_600
        guard let context = CGContext(data: nil, width: width, height: pageHeight, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: bitmap)
        else { throw RecordingError.unreadable }
        context.setFillColor(CGColor(gray: 0.98, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: pageHeight))
        let font = CTFontCreateWithName("Helvetica-Bold" as CFString, 11, nil)
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0.08, alpha: 1)
        ]
        var random: UInt32 = 29
        func next(_ upper: Int) -> Int {
            random = random &* 1_664_525 &+ 1_013_904_223
            return Int(random >> 16) % upper
        }
        for row in 0..<34 {
            let y = pageHeight - 48 * (row + 1)
            for column in 0..<6 {
                let gray = Double(next(9) + 1) / 10
                context.setFillColor(CGColor(red: gray, green: gray * 0.8, blue: 1 - gray * 0.7, alpha: 1))
                context.fill(CGRect(x: 8 + column * 39, y: y + 14 + next(12), width: 20 + next(15), height: 12 + next(12)))
            }
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: "Row \(row + 1)   Item \(next(9_999))",
                                                                           attributes: attributes))
            context.textPosition = CGPoint(x: 8 + next(42), y: y + 3)
            CTLineDraw(line, context)
        }
        guard let image = context.makeImage() else { throw RecordingError.unreadable }
        return image
    }
}
#endif
