import CoreGraphics
import Foundation
import XCTest
@testable import Stitch

final class RecordingTests: XCTestCase {
    func testFingerprintSkipsSmallDifferencesAndDetectsVerticalMotion() {
        let origin = fingerprint(y: 0)
        let noisy = RecordingFingerprint(pixels: origin.pixels.map { UInt8(clamping: Int($0) + 2) })
        XCTAssertEqual(origin.motion(to: noisy), .still)
        XCTAssertEqual(origin.motion(to: fingerprint(y: 47)), .vertical(47))
        XCTAssertEqual(fingerprint(y: 47).motion(to: origin), .vertical(-47))
        XCTAssertEqual(origin.motion(to: fingerprint(y: 0, x: 12)), .unclear)
    }

    func testRecordingCanRemoveLargeOverlapsAtConsecutiveSeams() throws {
        let rows = (0..<280).map { y in (0..<32).map { x in value(x: x, y: y) } }
        let parts = [0, 50, 100].map { offset in
            rows[offset..<(offset + 180)].map { RowHash($0) }
        }
        let matches = [Alignment.match(parts[0], parts[1]), Alignment.match(parts[1], parts[2])]
        XCTAssertEqual(matches.map(\.overlap), [130, 130])
        let slices = [0, 50, 100].map { offset in
            Slice(source: RecordingSampling.source(video: "test.mp4", tick: Int64(offset), width: 100, height: 180),
                  width: 100, height: 180, top: 0, bottom: 0)
        }
        let seams = matches.enumerated().map { index, match in
            Seam(id: index + 1, automatic: match.overlap, overlap: match.overlap, uncertain: false, confirmed: true)
        }
        let draft = Draft(slices: slices, seams: seams, canvasWidth: 100, mode: .fit)
        XCTAssertEqual(draft.limit(2), 179)
        XCTAssertEqual(draft.contentHeight, 280)
        XCTAssertEqual(ExportLayout(draft, watermark: false).starts, [0, 180, 230])
    }

    #if DEBUG
    func testExtractsAndStitchesACompressedScrollingVideo() async throws {
        let inputs = ProjectStore.inputs
        try FileManager.default.createDirectory(at: inputs, withIntermediateDirectories: true)
        let url = inputs.appendingPathComponent("RecordingTest-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: url) }
        try await RecordingFixture.write(to: url, withGap: false)
        let selection = try await RecordingSampling.extract(url, progress: { _ in })
        XCTAssertTrue((2...Entitlement.freeLimit).contains(selection.sources.count))
        XCTAssertTrue(selection.gaps.isEmpty)
        XCTAssertEqual(Set(selection.sources.map(\.id)).count, selection.sources.count)
        let result = try await Preparation.makeRecording(selection.sources, gaps: selection.gaps, progress: { _ in })
        XCTAssertTrue(result.draft.isRecording)
        XCTAssertTrue(result.draft.seams.contains { $0.automatic > 0 })
        XCTAssertEqual(result.thumbnails.count, selection.sources.count)
        XCTAssertEqual(result.draft.canvasWidth, 240)
    }
    #endif

    private func fingerprint(y: Int, x: Int = 0) -> RecordingFingerprint {
        let pixels = (0..<RecordingFingerprint.height).flatMap { row in
            (0..<RecordingFingerprint.width).map { column in value(x: x + column, y: y + row) }
        }
        return RecordingFingerprint(pixels: pixels)
    }

    private func value(x: Int, y: Int) -> UInt8 {
        var seed = UInt32(x + 1) &* 2_654_435_761 &+ UInt32(y + 1) &* 2_246_822_519
        seed = (seed ^ (seed >> 16)) &* 3_266_489_917
        return UInt8(truncatingIfNeeded: seed >> 17)
    }
}
