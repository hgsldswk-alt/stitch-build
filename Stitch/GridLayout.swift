import Foundation
import CoreGraphics

struct GridDraft: Codable, Equatable {
    static let columnRange = 3...10
    static let fullColumnRange = 1...10
    static let spacings = [0, 2, 6]

    var sources: [Source]
    var columns: Int
    var spacing = 2
    var format = ExportFormat.jpg
    var fullFrame: Bool? = nil

    var isFull: Bool { fullFrame == true }
    var range: ClosedRange<Int> { isFull ? Self.fullColumnRange : Self.columnRange }

    mutating func setFull(_ on: Bool) {
        fullFrame = on ? true : nil
        columns = on ? min(Self.fullColumnRange.upperBound, max(1, sources.count)) : Self.defaultColumns(for: sources.count)
    }

    init(sources: [Source]) {
        self.sources = sources
        columns = Self.defaultColumns(for: sources.count)
    }

    static func defaultColumns(for count: Int) -> Int {
        let squareSide = Int(sqrt(Double(max(0, count))).rounded(.up))
        return min(columnRange.upperBound, max(columnRange.lowerBound, squareSide))
    }

    mutating func move(_ sourceID: String, to destinationID: String) -> Bool {
        guard sourceID != destinationID,
              let from = sources.firstIndex(where: { $0.id == sourceID }),
              let to = sources.firstIndex(where: { $0.id == destinationID }) else { return false }
        let source = sources.remove(at: from)
        sources.insert(source, at: to)
        return true
    }
}

struct GridLayout {
    static let maxSide = 6_000

    let columns: Int
    let rows: Int
    let spacing: Int
    let tile: Int
    let full: Bool
    let tileWidth: Int
    let tileHeight: Int
    let width: Int
    let height: Int

    var decodeLimit: Int { full ? max(tileWidth, tileHeight) : tile }

    init(_ draft: GridDraft) {
        full = draft.isFull
        let range = draft.range
        columns = min(max(draft.columns, range.lowerBound), range.upperBound)
        rows = max(1, (draft.sources.count + columns - 1) / columns)
        spacing = GridDraft.spacings.contains(draft.spacing) ? draft.spacing : 0
        if full {
            let aspect = min(5, max(0.2, draft.sources.map { Double($0.height) / Double(max(1, $0.width)) }.max() ?? 1))
            let naturalWidth = draft.sources.map(\.width).max() ?? 1
            let byWidth = (Self.maxSide - (columns - 1) * spacing) / columns
            let byHeight = Int(Double((Self.maxSide - (rows - 1) * spacing) / rows) / aspect)
            tileWidth = max(1, min(naturalWidth, byWidth, byHeight))
            tileHeight = max(1, min(Self.maxSide, Int((Double(tileWidth) * aspect).rounded())))
            tile = tileWidth
        } else {
            let tracks = max(columns, rows)
            let naturalTile = draft.sources.map { min($0.width, $0.height) }.max() ?? 1
            let cappedTile = (Self.maxSide - (tracks - 1) * spacing) / tracks
            tile = max(1, min(naturalTile, cappedTile))
            tileWidth = tile
            tileHeight = tile
        }
        width = columns * tileWidth + (columns - 1) * spacing
        height = rows * tileHeight + (rows - 1) * spacing
    }
}
