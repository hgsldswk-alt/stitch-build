import XCTest
import CoreGraphics
import Darwin
import ImageIO
import UniformTypeIdentifiers
@testable import Stitch

final class GridTests: XCTestCase {
    func testDefaultColumnsNearSquare() {
        for (count, columns) in [(1, 3), (9, 3), (10, 4), (12, 4), (25, 5), (26, 6), (64, 8), (100, 10)] {
            XCTAssertEqual(GridDraft.defaultColumns(for: count), columns, "\(count) photos")
        }
    }

    func testDragMovesOnePhotoAndPreservesOtherOrder() {
        var grid = GridDraft(sources: (0..<5).map { source($0) })
        XCTAssertTrue(grid.move("1", to: "3"))
        XCTAssertEqual(grid.sources.map(\.id), ["0", "2", "3", "1", "4"])
        XCTAssertTrue(grid.move("4", to: "0"))
        XCTAssertEqual(grid.sources.map(\.id), ["4", "0", "2", "3", "1"])
        XCTAssertFalse(grid.move("4", to: "4"))
        XCTAssertFalse(grid.move("4", to: "missing"))
        XCTAssertEqual(grid.sources.map(\.id), ["4", "0", "2", "3", "1"])
    }

    func testFreeNinthPhotoAllowedAndTenthRequiresPro() {
        let choices = Array(1...12)
        let free = Entitlement()
        let pro = Entitlement(purchasedPro: true)
        XCTAssertEqual(free.gridLimit, 9)
        XCTAssertLessThanOrEqual(9, free.gridLimit)
        XCTAssertGreaterThan(10, free.gridLimit)
        XCTAssertEqual(Array(choices.prefix(free.gridLimit)), Array(1...9))
        XCTAssertEqual(Array(choices.prefix(pro.gridLimit)), choices)
        XCTAssertEqual(pro.gridLimit, 100)
        XCTAssertEqual(Entitlement.maxGridSelection, 100)
    }

    func testSixThousandPixelCapPreservesSquareCellsAndPixelSpacing() {
        var draft = GridDraft(sources: (0..<100).map { source($0) })
        draft.spacing = 0
        var layout = GridLayout(draft)
        XCTAssertEqual(layout.width, 6_000)
        XCTAssertEqual(layout.height, 6_000)
        XCTAssertEqual(layout.tile, 600)

        draft.columns = 3
        draft.spacing = 6
        layout = GridLayout(draft)
        XCTAssertEqual(layout.rows, 34)
        XCTAssertEqual(layout.tile, 170)
        XCTAssertEqual(layout.width, 522)
        XCTAssertEqual(layout.height, 5_978)
        XCTAssertLessThanOrEqual(layout.height, 6_000)

        draft.sources = Array(draft.sources.prefix(4))
        draft.columns = 10
        layout = GridLayout(draft)
        XCTAssertEqual(layout.width, 5_994)
        XCTAssertEqual(layout.height, 594)

        let small = GridLayout(GridDraft(sources: (0..<9).map { source($0, width: 24, height: 36) }))
        XCTAssertEqual(small.width, 76)
        XCTAssertEqual(small.height, 76)
    }

    func testHundredPhotoJPEGUsesTileThumbnailsWithinMemoryBudget() async throws {
        try await assertHundredPhotoExport(format: .jpg)
    }

    func testHundredPhotoHEICUsesTileThumbnailsWithinMemoryBudget() async throws {
        let supported = CGImageDestinationCopyTypeIdentifiers() as? [String] ?? []
        try XCTSkipUnless(supported.contains(UTType.heic.identifier), "This simulator has no HEIC encoder")
        try await assertHundredPhotoExport(format: .heic)
    }

    private func source(_ index: Int, width: Int = 3_024, height: Int = 4_032) -> Source {
        Source(id: String(index), fingerprint: String(index), date: .distantPast, file: "fixture.jpg",
               width: width, height: height)
    }

    private func assertHundredPhotoExport(format: ExportFormat) async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var draft = GridDraft(sources: (0..<100).map { source($0) })
        draft.format = format
        try makeFixture(at: folder.appendingPathComponent("fixture.jpg"))
        let layout = GridLayout(draft)
        XCTAssertEqual(layout.columns, 10)
        XCTAssertEqual(layout.rows, 10)
        XCTAssertEqual(layout.width, 5_998)
        XCTAssertEqual(layout.height, 5_998)

        let memory = MemoryPeak()
        memory.sample()
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "StitchTests.gridMemory"))
        timer.schedule(deadline: .now(), repeating: .milliseconds(10))
        timer.setEventHandler { memory.sample() }
        timer.resume()
        defer { timer.cancel() }

        var decoded: [String] = []
        let url = try await GridExporter.write(draft, to: folder, decode: { source, limit in
            decoded.append(source.id)
            XCTAssertEqual(limit, layout.decodeLimit)
            let thumbnail = try GridExporter.thumbnail(source, limit: limit, in: folder)
            XCTAssertLessThanOrEqual(max(thumbnail.width, thumbnail.height), limit)
            XCTAssertLessThan(limit, min(source.width, source.height))
            memory.sample()
            return thumbnail
        })
        XCTAssertEqual(decoded, draft.sources.map(\.id))
        let image = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(image, 0, nil) as? [CFString: Any])
        XCTAssertEqual(CGImageSourceGetCount(image), 1)
        XCTAssertEqual(properties[kCGImagePropertyPixelWidth] as? Int, 5_998)
        XCTAssertEqual(properties[kCGImagePropertyPixelHeight] as? Int, 5_998)
        memory.sample()
        let peak = memory.peak
        XCTAssertGreaterThan(peak, 0, "Could not sample the process footprint")
        let budget: UInt64 = format.title == "HEIC" ? 512_000_000 : 300_000_000
        XCTAssertLessThan(peak, budget, "\(format.title) sampled physical footprint: \(peak) bytes")
    }

    private func makeFixture(at url: URL) throws {
        try autoreleasepool {
            let context = try XCTUnwrap(CGContext(data: nil, width: 3_024, height: 4_032, bitsPerComponent: 8,
                                                   bytesPerRow: 3_024 * 4, space: CGColorSpaceCreateDeviceRGB(),
                                                   bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            context.setFillColor(red: 0.8, green: 0.3, blue: 0.2, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: 3_024, height: 4_032))
            context.setFillColor(red: 0.1, green: 0.4, blue: 0.8, alpha: 1)
            context.fill(CGRect(x: 0, y: 2_016, width: 3_024, height: 2_016))
            let image = try XCTUnwrap(context.makeImage())
            let output = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
            CGImageDestinationAddImage(output, image, nil)
            XCTAssertTrue(CGImageDestinationFinalize(output))
        }
    }
}

private final class MemoryPeak {
    private let lock = NSLock()
    private var maximum: UInt64 = 0

    var peak: UInt64 {
        lock.lock()
        defer { lock.unlock() }
        return maximum
    }

    func sample() {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { words in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), words, &count)
            }
        }
        guard result == KERN_SUCCESS else { return }
        lock.lock()
        maximum = max(maximum, info.phys_footprint)
        lock.unlock()
    }
}

extension GridTests {
    func testFullFrameSideBySideKeepsWholeScreenshots() {
        let shots = (0..<3).map { index in
            Source(id: "s\(index)", fingerprint: "f\(index)", date: Date(), file: nil, asset: nil, width: 1179, height: 2556)
        }
        var draft = GridDraft(sources: shots)
        draft.setFull(true)
        draft.spacing = 0
        XCTAssertEqual(draft.columns, 3)
        let layout = GridLayout(draft)
        XCTAssertEqual(layout.rows, 1)
        XCTAssertEqual(layout.tileWidth, 1179)
        XCTAssertEqual(layout.tileHeight, 2556)
        XCTAssertEqual(layout.width, 3 * 1179)
        XCTAssertEqual(layout.height, 2556)
        XCTAssertEqual(layout.decodeLimit, 2556)
        draft.setFull(false)
        XCTAssertNil(draft.fullFrame)
        XCTAssertGreaterThanOrEqual(draft.columns, GridDraft.columnRange.lowerBound)
        let old = try? JSONDecoder().decode(GridDraft.self, from: Data(#"{"sources":[],"columns":3,"spacing":2,"format":"jpg"}"#.utf8))
        XCTAssertEqual(old?.isFull, false)
    }
}
