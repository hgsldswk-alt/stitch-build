import Foundation
import CoreGraphics

struct RowHash: Equatable {
    let pixels: [UInt8]
    let edges: [Int16]
    let texture: Int
    let signature: UInt64

    init(_ pixels: [UInt8], previous: [UInt8]? = nil) {
        self.pixels = pixels
        let edges: [Int16] = pixels.indices.map { index in
            let left = pixels[max(0, index - 1)]
            let above = previous?[index] ?? pixels[index]
            return Int16(Int(pixels[index]) * 2 - Int(left) - Int(above))
        }
        self.edges = edges
        texture = edges.reduce(0) { $0 + abs(Int($1)) } / max(1, pixels.count)
        signature = pixels.indices.prefix(32).reduce(UInt64(0)) { value, index in
            let code: UInt64 = edges[index] > 12 ? 1 : edges[index] < -12 ? 2 : 0
            return value | (code << (2 * index))
        }
    }

    func matches(_ other: Self) -> Bool {
        guard pixels.count == other.pixels.count else { return false }
        if (signature ^ other.signature).nonzeroBitCount > max(5, pixels.count / 4) { return false }
        if pixels == other.pixels && edges == other.edges { return true }
        var tones = 0
        var gradients = 0
        for index in pixels.indices {
            tones += abs(Int(pixels[index]) - Int(other.pixels[index]))
            gradients += abs(Int(edges[index]) - Int(other.edges[index]))
        }
        return tones <= pixels.count * 15 && gradients <= pixels.count * 23
    }

    func informativeMatch(_ other: Self) -> Bool {
        guard matches(other) else { return false }
        let middle = edges.count / 2
        let left = edges.prefix(middle).reduce(0) { $0 + abs(Int($1)) }
        let right = edges.dropFirst(middle).reduce(0) { $0 + abs(Int($1)) }
        return min(left, right) >= middle * 4 || max(left, right) >= middle * 15
    }
}

struct AlignmentMatch {
    var overlap = 0
    var alternate: Int?
    var uncertain = true
    var secondCandidate: Int?
}

enum Alignment {
    static func match(_ a: [RowHash], _ b: [RowHash], expected: Int? = nil,
                      cancelled: () -> Bool = { false }) -> AlignmentMatch {
        let upper = min(a.count, b.count) - 1
        let lower = max(12, upper / 22)
        guard upper >= lower,
              a.lazy.filter({ $0.texture >= 6 }).prefix(4).count == 4,
              b.lazy.filter({ $0.texture >= 6 }).prefix(4).count == 4 else { return AlignmentMatch() }
        var candidates: [(length: Int, score: Double, evidence: Int)] = []
        for length in stride(from: upper, through: lower, by: -1) {
            if length.isMultiple(of: 32), cancelled() { return AlignmentMatch() }
            let offset = a.count - length
            let coarse = Array(stride(from: 2, to: length, by: max(1, length / 17)))
            let hits = coarse.reduce(0) { $0 + (a[offset + $1].matches(b[$1]) ? 1 : 0) }
            guard hits * 100 >= coarse.count * 73 else { continue }

            var cells = Set<Int>()
            var informative = 0
            var stable = 0
            let dense = Array(stride(from: 2, to: length, by: max(1, length / 192)))
            for row in dense {
                let first = a[offset + row]
                let second = b[row]
                if first.matches(second) {
                    stable += 1
                    if min(first.texture, second.texture) >= 6, first.informativeMatch(second) {
                        informative += 1
                        cells.insert(min(3, 4 * row / length))
                    }
                }
            }
            guard stable * 100 >= dense.count * 83, informative >= 4, cells.count >= 2 else { continue }
            let coverage = Double(stable) / Double(dense.count)
            let richness = min(1, Double(informative) / Double(max(8, dense.count / 3)))
            candidates.append((length, coverage * 0.82 + richness * 0.18, informative))
        }
        let ranked = candidates.sorted {
            if abs($0.score - $1.score) < 0.0001 { return $0.length > $1.length }
            return $0.score > $1.score
        }
        guard let best = ranked.first else { return AlignmentMatch() }
        let alternative = ranked.first { abs($0.length - best.length) > 2 && best.score - $0.score <= 0.10 }
        let conflicts = expected.map { abs($0 - best.length) > max(24, upper / 7) } ?? false
        let weak = best.score < 0.92 || best.evidence < 12 || alternative != nil || conflicts
        return AlignmentMatch(overlap: weak ? 0 : best.length,
                              alternate: weak ? best.length : nil, uncertain: weak,
                              secondCandidate: alternative?.length)
    }

    static func chrome(_ rows: [[RowHash]], topLimit: Int? = nil,
                       bottomLimit: Int? = nil) -> (top: Int, bottom: Int) {
        guard rows.count >= 2, let height = rows.map(\.count).min(), height >= 35 else { return (0, 0) }
        func band(bottom: Bool, limit: Int) -> Int {
            var evidence = 0
            var mismatches = 0
            var lastStable = 0
            for index in 0..<limit {
                let reference = rows[0][bottom ? rows[0].count - index - 1 : index]
                let same = rows.dropFirst().allSatisfy { reference.matches($0[bottom ? $0.count - index - 1 : index]) }
                if same {
                    lastStable = index + 1
                    if reference.texture > 7 { evidence += 1 }
                    mismatches = 0
                } else {
                    mismatches += 1
                    if mismatches >= 3 { break }
                }
            }
            return evidence >= 3 && lastStable >= 8 && mismatches >= 3 ? lastStable : 0
        }
        return (band(bottom: false, limit: min(height / 5, topLimit ?? height / 5)),
                band(bottom: true, limit: min(height / 7, bottomLimit ?? height / 7)))
    }
}
