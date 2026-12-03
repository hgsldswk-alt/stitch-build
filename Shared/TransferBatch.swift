import Foundation

enum TransferBatch {
    static let magic = Data("STITCH01".utf8)
    static let block = 256 * 1024

    static func pack(_ files: [URL], to url: URL) throws {
        guard !files.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        try Data().write(to: url)
        let output = try FileHandle(forWritingTo: url)
        defer { try? output.close() }
        try output.write(contentsOf: magic)
        try integer(UInt64(files.count), to: output)
        for file in files {
            let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size > 0 else { throw CocoaError(.fileReadCorruptFile) }
            let input = try FileHandle(forReadingFrom: file)
            defer { try? input.close() }
            try integer(UInt64(size), to: output)
            try copy(input, output, length: UInt64(size))
        }
    }

    static func unpack(_ url: URL, into folder: URL) throws -> [URL] {
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        guard try input.read(upToCount: magic.count) == magic else { throw CocoaError(.fileReadCorruptFile) }
        let count = try integer(from: input)
        let total = UInt64(try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0)
        guard count > 0, total >= 16, count <= (total - 16) / 9 else { throw CocoaError(.fileReadCorruptFile) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return try (0..<count).map { index in
            try Task.checkCancellation()
            let length = try integer(from: input)
            let offset = try input.offset()
            guard offset <= total, length > 0, length <= total - offset else {
                throw CocoaError(.fileReadCorruptFile)
            }
            let file = folder.appendingPathComponent(String(index))
            try Data().write(to: file)
            let output = try FileHandle(forWritingTo: file)
            defer { try? output.close() }
            try copy(input, output, length: length)
            if index == count - 1, try input.offset() != total { throw CocoaError(.fileReadCorruptFile) }
            return file
        }
    }

    private static func integer(_ value: UInt64, to file: FileHandle) throws {
        var number = value.bigEndian
        try withUnsafeBytes(of: &number) { try file.write(contentsOf: Data($0)) }
    }

    private static func integer(from file: FileHandle) throws -> UInt64 {
        guard let bytes = try file.read(upToCount: 8), bytes.count == 8 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return bytes.reduce(0) { ($0 << 8) | UInt64($1) }
    }

    private static func copy(_ input: FileHandle, _ output: FileHandle, length: UInt64) throws {
        var remaining = length
        while remaining > 0 {
            try Task.checkCancellation()
            guard let bytes = try input.read(upToCount: Int(min(remaining, UInt64(block)))), !bytes.isEmpty else {
                throw CocoaError(.fileReadCorruptFile)
            }
            try output.write(contentsOf: bytes)
            remaining -= UInt64(bytes.count)
        }
    }
}
