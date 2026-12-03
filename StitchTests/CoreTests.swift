import XCTest
import CoreGraphics
import ImageIO
@testable import Stitch

final class CoreTests: XCTestCase {
    private func patterns(_ count: Int, start: Int = 0) -> [[UInt8]] {
        (start..<(start + count)).map { row in
            var value = UInt32(row + 1) &* 2_654_435_761
            return (0..<32).map { _ in
                value = value &* 1_664_525 &+ 1_013_904_223
                return UInt8(truncatingIfNeeded: value >> 24)
            }
        }
    }

    private func hashes(_ rows: [[UInt8]]) -> [RowHash] {
        rows.enumerated().map { row, values in
            RowHash(values, previous: row == 0 ? nil : rows[row - 1])
        }
    }

    func testNormalOverlapWithNoise() {
        let rows = patterns(205)
        var noisy = Array(rows[73..<205])
        for row in stride(from: 3, to: 50, by: 4) { noisy[row][12] ^= 3 }
        let result = Alignment.match(hashes(Array(rows.prefix(130))), hashes(noisy))
        XCTAssertEqual(result.overlap, 57)
        XCTAssertFalse(result.uncertain)
    }

    func testFlatPreservesRows() {
        let rows = hashes(Array(repeating: Array(repeating: 240, count: 32), count: 125))
        let result = Alignment.match(rows, rows)
        XCTAssertTrue(result.uncertain)
        XCTAssertEqual(result.overlap, 0)
    }

    func testRepeatedListRequiresConfirmation() {
        let row = patterns(20)
        let repeated = hashes(Array(repeating: row, count: 5).flatMap { $0 })
        let result = Alignment.match(repeated, repeated)
        XCTAssertTrue(result.uncertain)
        XCTAssertEqual(result.overlap, 0)
        XCTAssertNotNil(result.alternate)
    }

    func testUnrelatedScreensPreserveRows() {
        let result = Alignment.match(hashes(patterns(120)), hashes(patterns(120, start: 600)))
        XCTAssertTrue(result.uncertain)
        XCTAssertEqual(result.overlap, 0)
        XCTAssertNil(result.alternate)
    }

    func testFixedStatusAndInputBarsAreDetected() {
        let header = patterns(15)
        let footer = patterns(12, start: 350)
        let a = hashes(header + patterns(100, start: 700) + footer)
        let b = hashes(header + patterns(100, start: 900) + footer)
        let result = Alignment.chrome([a, b])
        XCTAssertEqual(result.top, 15)
        XCTAssertEqual(Double(result.bottom), 11, accuracy: 1)
    }

    func testStyleCodeWhitelist() throws {
        let style = FrameStyle(palette: .coral, border: 4, radius: 5)
        XCTAssertEqual(try StyleCode.decode(StyleCode.encode(style)), style)
        for body in ["2,coral,4,5", "1,other,4,5", "1,coral,999,5", "1,coral,4,05", "1,coral,4,5,extra"] {
            XCTAssertThrowsError(try StyleCode.decode("ST1:" + Data(body.utf8).base64EncodedString()))
        }
        for code in ["", "ST2:abcd", "ST1:*=*", String(repeating: "A", count: 140)] {
            XCTAssertThrowsError(try StyleCode.decode(code))
        }
    }

    func testFiveFreeAndUnlimitedEntitlement() {
        XCTAssertTrue(Entitlement().requiredForCount(5).isEmpty)
        XCTAssertEqual(Entitlement().requiredForCount(6), [.unlimited])
        XCTAssertTrue(Entitlement(purchasedPro: true).requiredForCount(40).isEmpty)
    }

    func testFinishConsumesOnlyOnSuccessfulDeliveryAndDeduplicates() throws {
        var ledger = DeliveryLedger()
        let id = UUID()
        ledger.finish(id, using: [.mosaic, .watermark], sources: ["a"], delivered: false)
        XCTAssertTrue(ledger.canUse(.mosaic, entitlement: Entitlement()))
        XCTAssertTrue(ledger.jobs.isEmpty)
        ledger.finish(id, using: [.mosaic, .watermark], sources: ["a"], delivered: true)
        ledger.finish(id, using: [.pdf], sources: ["b"], delivered: true)
        XCTAssertFalse(ledger.canUse(.mosaic, entitlement: Entitlement()))
        XCTAssertTrue(ledger.canUse(.pdf, entitlement: Entitlement()))
        XCTAssertTrue(ledger.canUse(.mosaic, entitlement: Entitlement(purchasedPro: true)))
        XCTAssertEqual(ledger.jobs.count, 1)
        XCTAssertEqual(try JSONDecoder().decode(DeliveryLedger.self, from: JSONEncoder().encode(ledger)).used, [.mosaic, .watermark])
    }

    func testMilestoneOncePerThresholdAndReviewOncePerVersion() {
        var ledger = DeliveryLedger()
        let ids = (0..<100).map(String.init)
        let now = Date(timeIntervalSince1970: 1_780_000_000)
        ledger.finish(UUID(), using: [], sources: ids, delivered: true, now: now)
        XCTAssertEqual(ledger.pending, [100])
        ledger.dismissGoal(100)
        ledger.finish(UUID(), using: [], sources: ids, delivered: true, now: now.addingTimeInterval(86_400))
        XCTAssertTrue(ledger.pending.isEmpty)
        XCTAssertTrue(ledger.requestReview(version: "1", now: now.addingTimeInterval(86_400)))
        XCTAssertFalse(ledger.requestReview(version: "1", now: now.addingTimeInterval(2 * 86_400)))
        ledger.finish(UUID(), using: [], sources: (100..<1_000).map(String.init), delivered: true,
                      now: now.addingTimeInterval(2 * 86_400))
        XCTAssertEqual(ledger.pending, [1_000])
        XCTAssertTrue(ledger.requestReview(version: "2", now: now.addingTimeInterval(3 * 86_400)))
    }

    func testBandWriterUsesAllThirtySourcesInOrder() async throws {
        let parts: [Slice] = (0..<30).map { i in
            let input = Source(id: String(i), fingerprint: String(i), date: .distantPast,
                               file: nil, asset: nil, width: 43, height: 200)
            return Slice(source: input, width: input.width, height: input.height, top: 0, bottom: 0)
        }
        let seams = (1..<30).map { Seam(id: $0, automatic: 0, alternate: nil, overlap: 0, uncertain: false, confirmed: true) }
        let draft = Draft(slices: parts, seams: seams, canvasWidth: 43, mode: .fit)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let layout = ExportLayout(draft, watermark: false)
        var consumed: [String] = []
        let file = try await Exporter.write(layout, to: dir, image: { input in
            consumed.append(input.id)
            let context = try XCTUnwrap(CGContext(data: nil, width: input.width, height: input.height,
                bitsPerComponent: 8, bytesPerRow: input.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            let red = CGFloat(Int(input.id) ?? 0) / 29
            context.setFillColor(red: red, green: 0, blue: 0, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: input.width, height: input.height))
            return try XCTUnwrap(context.makeImage())
        })
        XCTAssertEqual(consumed, (0..<30).map(String.init))
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(file as CFURL, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(image.width, 43)
        XCTAssertEqual(image.height, 6_000)
        let colors = try XCTUnwrap(CGContext(data: nil, width: 1, height: 6_000, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        colors.interpolationQuality = .none
        colors.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 6_000))
        let bytes = try XCTUnwrap(colors.data).assumingMemoryBound(to: UInt8.self)
        XCTAssertEqual(Double(bytes[40]), 0, accuracy: 2)
        XCTAssertEqual(Double(bytes[4 * 5_990]), 255, accuracy: 2)
    }

    func testMosaicKeepsItsGridAcrossBandBoundaries() throws {
        let size = 64
        let rowBytes = size * 4
        let bounds = CGRect(x: 0, y: 0, width: size, height: size)
        func bitmap() throws -> CGContext {
            try XCTUnwrap(CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                                   bytesPerRow: rowBytes, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                   bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        }
        let original = try bitmap()
        for y in 0..<size {
            original.setFillColor(red: CGFloat(y) / 63, green: 0.5, blue: 0.25, alpha: 1)
            original.fill(CGRect(x: 0, y: y, width: size, height: 1))
        }
        let image = try XCTUnwrap(original.makeImage())
        let mask = Mosaic(rect: CGRect(x: 0.25, y: 0.125, width: 0.5, height: 0.75))
        let regions = MosaicRenderer.regions([mask], content: bounds)

        func draw(_ bands: [CGRect]) throws -> [UInt8] {
            let output = try bitmap()
            output.draw(image, in: bounds)
            for band in bands {
                MosaicRenderer.drawEffects(regions, image: image, imageRect: bounds, visible: band,
                                           rasterScale: 1, in: output)
            }
            let pixels = try XCTUnwrap(output.data).assumingMemoryBound(to: UInt8.self)
            return (0..<(size * size)).map { pixels[$0 * 4] }
        }
        let full = try draw([bounds])
        let split = try draw([CGRect(x: 0, y: 0, width: size, height: 35),
                              CGRect(x: 0, y: 35, width: size, height: size - 35)])
        XCTAssertEqual(full, split)
        XCTAssertNotEqual(full[30 * size + 20], full[45 * size + 20])
        XCTAssertEqual(full[30 * size + 20], full[31 * size + 20])
        XCTAssertNotEqual(full[30 * size + 2], full[31 * size + 2])
    }

    func testTransferBatchRoundTrip() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let payloads = [Data(repeating: 96, count: TransferBatch.block + 7), Data([10, 20, 30])]
        let files = try payloads.enumerated().map { index, payload in
            let url = root.appendingPathComponent("input-\(index)")
            try payload.write(to: url)
            return url
        }
        let bundle = root.appendingPathComponent("inputs.stitchbatch")
        try TransferBatch.pack(files, to: bundle)
        let restored = try TransferBatch.unpack(bundle, into: root.appendingPathComponent("restore"))
        XCTAssertEqual(try restored.map { try Data(contentsOf: $0) }, payloads)
    }

    func testCropSliceAdjustsNeighbourSeamsOnly() {
        func src(_ n: Int) -> Source {
            Source(id: "s\(n)", fingerprint: "f\(n)", date: Date(timeIntervalSince1970: Double(n)), file: nil, asset: nil, width: 100, height: 1000)
        }
        let slices = (0..<3).map { Slice(source: src($0), width: 100, height: 1000, top: 0, bottom: 0) }
        let seams = [Seam(id: 1, automatic: 200, alternate: nil, overlap: 200, uncertain: false, confirmed: true),
                     Seam(id: 2, automatic: 300, alternate: nil, overlap: 300, uncertain: false, confirmed: true)]
        var draft = Draft(slices: slices, seams: seams, canvasWidth: 100, mode: .fit)
        XCTAssertEqual(draft.contentHeight, 3000 - 200 - 300)
        draft.crop(1, top: 50, bottom: 0)
        XCTAssertEqual(draft.slices[1].top, 50)
        XCTAssertEqual(draft.seams[0].overlap, 150)
        XCTAssertEqual(draft.seams[1].overlap, 300)
        XCTAssertEqual(draft.contentHeight, 2500)
        draft.crop(1, top: 50, bottom: 120)
        XCTAssertEqual(draft.seams[1].overlap, 180)
        XCTAssertEqual(draft.contentHeight, 2500)
        draft.crop(0, top: 100, bottom: 0)
        XCTAssertEqual(draft.contentHeight, 2400)
        draft.crop(2, top: 5000, bottom: 5000)
        XCTAssertEqual(draft.slices[2].visibleHeight, Draft.minimumSliceHeight)
        XCTAssertGreaterThanOrEqual(draft.seams[1].overlap, 0)
        XCTAssertLessThanOrEqual(draft.seams[1].overlap, max(0, draft.limit(2)))
        draft.crop(1, top: 0, bottom: 0)
        XCTAssertEqual(draft.slices[1].top, 0)
        XCTAssertEqual(draft.seams[0].overlap, 200)
    }
}
