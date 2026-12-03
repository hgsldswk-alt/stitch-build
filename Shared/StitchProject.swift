import Foundation
import CoreGraphics

enum StitchError: LocalizedError {
    case image, project, space, dimensions, write, photos, noSource, invalidCode
    var errorDescription: String? {
        switch self {
        case .image: return L.t("error.image")
        case .project: return L.t("error.project")
        case .space: return L.t("error.space")
        case .dimensions: return L.t("error.dimensions")
        case .write: return L.t("error.write")
        case .photos: return L.t("error.photos")
        case .noSource: return L.t("error.source")
        case .invalidCode: return L.t("error.code")
        }
    }
}

enum ExportFormat: String, CaseIterable, Codable, Identifiable {
    case png, jpg, pdf, heic
    static let longFormats: [Self] = [.png, .jpg, .pdf, .heic]
    static let gridFormats: [Self] = [.jpg, .heic]
    var id: String { rawValue }
    var title: String { rawValue.uppercased() }
}

enum FramePalette: String, CaseIterable, Codable, Identifiable {
    case paper, coral, navy, lemon
    var id: String { rawValue }
    var title: String { L.t("palette." + rawValue) }
    var color: CGColor {
        switch self {
        case .paper: return CGColor(red: 1, green: 1, blue: 1, alpha: 1)
        case .coral: return CGColor(red: 1, green: 0.42, blue: 0.42, alpha: 1)
        case .navy: return CGColor(red: 0.14, green: 0.21, blue: 0.35, alpha: 1)
        case .lemon: return CGColor(red: 1, green: 0.82, blue: 0.40, alpha: 1)
        }
    }
}

struct FrameStyle: Codable, Equatable {
    static let widths = [0, 2, 4, 8]
    static let radii = [0, 2, 5, 10]
    static let plain = FrameStyle(palette: .paper, border: 0, radius: 0)
    var palette: FramePalette
    var border: Int
    var radius: Int

    var valid: Bool { Self.widths.contains(border) && Self.radii.contains(radius) }
    var styled: Bool { palette != .paper || border != 0 || radius != 0 }
}

enum StyleCode {
    static func encode(_ style: FrameStyle) -> String {
        let payload = "1,\(style.palette.rawValue),\(style.border),\(style.radius)"
        return "ST1:" + Data(payload.utf8).base64EncodedString()
    }

    static func decode(_ input: String) throws -> FrameStyle {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.utf8.count <= 96, value.hasPrefix("ST1:"),
              let data = Data(base64Encoded: String(value.dropFirst(4))),
              data.base64EncodedString() == String(value.dropFirst(4)),
              let body = String(data: data, encoding: .ascii) else { throw StitchError.invalidCode }
        let items = body.split(separator: ",", omittingEmptySubsequences: false)
        guard items.count == 4, items[0] == "1",
              let palette = FramePalette(rawValue: String(items[1])),
              let border = Int(items[2]), let radius = Int(items[3]),
              String(border) == items[2], String(radius) == items[3] else { throw StitchError.invalidCode }
        let style = FrameStyle(palette: palette, border: border, radius: radius)
        guard style.valid else { throw StitchError.invalidCode }
        return style
    }
}

struct RecordingFrame: Codable, Equatable {
    let video: String
    let tick: Int64
}

struct Source: Codable, Identifiable, Equatable {
    let id: String
    let fingerprint: String
    let date: Date
    var file: String?
    var asset: String?
    let width: Int
    let height: Int
    var recordingFrame: RecordingFrame? = nil
    var inputFile: String? { file ?? recordingFrame?.video }
}

enum WidthMode: String, CaseIterable, Codable, Identifiable {
    case fit, padded
    var id: String { rawValue }
    var title: String { L.t("width." + rawValue) }
}

struct Seam: Codable, Equatable, Identifiable {
    var id: Int
    var automatic: Int
    var alternate: Int?
    var overlap: Int
    var uncertain: Bool
    var confirmed: Bool
    var secondCandidate: Int?
}

struct Slice: Codable, Equatable {
    let source: Source
    let width: Int
    let height: Int
    var top: Int
    var bottom: Int
    var visibleHeight: Int { height - top - bottom }
}

struct Mosaic: Codable, Equatable, Identifiable {
    var id = UUID()
    let rect: CGRect
    var ellipse = false
    var solid = false
    var blur: Bool? = nil
}

struct Draft: Codable, Equatable {
    var slices: [Slice]
    var seams: [Seam]
    var canvasWidth: Int
    var mode: WidthMode
    var detectedTop = 0
    var detectedBottom = 0
    var style = FrameStyle.plain
    var format = ExportFormat.png
    var clean = false
    var masks: [Mosaic] = []

    var sources: [Source] { slices.map(\.source) }
    var isRecording: Bool { slices.first?.source.recordingFrame != nil }
    var needsReview: Bool { seams.contains { !$0.confirmed } }
    var contentHeight: Int {
        slices.enumerated().reduce(0) { $0 + $1.element.visibleHeight - removed(at: $1.offset) }
    }
    func removed(at index: Int) -> Int { index == 0 ? 0 : seams[index - 1].overlap }
    func seamY(_ index: Int) -> Int {
        (0..<index).reduce(0) { $0 + slices[$1].visibleHeight - removed(at: $1) }
    }
    func limit(_ seam: Int) -> Int {
        let previouslyRemoved = isRecording ? 0 : removed(at: seam - 1)
        return min(slices[seam - 1].visibleHeight - previouslyRemoved, slices[seam].visibleHeight) - 1
    }
    var features: Set<Feature> {
        var result: Set<Feature> = []
        if slices.count > Entitlement.freeLimit { result.insert(.unlimited) }
        if !masks.isEmpty { result.insert(.mosaic) }
        if clean { result.insert(.watermark) }
        if format == .pdf { result.insert(.pdf) }
        if style.styled { result.insert(.frame) }
        return result
    }
}

extension Draft {
    static let minimumSliceHeight = 40

    mutating func crop(_ index: Int, top: Int, bottom: Int) {
        guard slices.indices.contains(index) else { return }
        let slice = slices[index]
        let newTop = min(max(0, top), slice.height - Self.minimumSliceHeight)
        let newBottom = min(max(0, bottom), slice.height - newTop - Self.minimumSliceHeight)
        let deltaTop = newTop - slice.top
        let deltaBottom = newBottom - slice.bottom
        guard deltaTop != 0 || deltaBottom != 0 else { return }
        slices[index].top = newTop
        slices[index].bottom = newBottom
        if index > 0, seams.indices.contains(index - 1) {
            seams[index - 1].overlap = max(0, seams[index - 1].overlap - deltaTop)
        }
        if seams.indices.contains(index) {
            seams[index].overlap = max(0, seams[index].overlap - deltaBottom)
        }
        for seam in [index, index + 1] where seam >= 1 && seams.indices.contains(seam - 1) {
            seams[seam - 1].overlap = min(seams[seam - 1].overlap, max(0, limit(seam)))
        }
        masks = []
    }
}
