import Foundation

enum Feature: String, CaseIterable, Codable, Hashable {
    case unlimited, mosaic, watermark, pdf, frame

    var icon: String {
        switch self {
        case .unlimited: return "rectangle.on.rectangle"
        case .mosaic: return "square.grid.3x3.fill"
        case .watermark: return "sparkles"
        case .pdf: return "doc.richtext"
        case .frame: return "rectangle.inset.filled"
        }
    }

    var title: String { L.t("feature." + rawValue) }
    var detail: String { L.t("feature.detail." + rawValue) }
}

struct Entitlement {
    static let freeLimit = 5
    static let freeGridLimit = 9
    static let maxGridSelection = 100
    var purchasedPro = false
    var hasPro: Bool { Launch.freePeriod || purchasedPro }
    var gridLimit: Int { hasPro ? Self.maxGridSelection : Self.freeGridLimit }

    func requiredForCount(_ count: Int) -> Set<Feature> {
        count > Self.freeLimit && !hasPro ? [.unlimited] : []
    }
}

struct DeliveryLedger: Codable {
    private(set) var used: Set<Feature> = []
    private(set) var jobs: Set<UUID> = []
    private(set) var sources: Set<String> = []
    private(set) var exportDays: Set<Date> = []
    private(set) var achievements: Set<Int> = []
    private(set) var pending: [Int] = []
    private(set) var reviewedVersions: Set<String> = []
    private(set) var lastReview: Date?

    func canUse(_ feature: Feature, entitlement: Entitlement) -> Bool {
        entitlement.hasPro || !used.contains(feature)
    }

    mutating func finish(_ id: UUID, using features: Set<Feature>, sources ids: [String],
                         delivered: Bool, now: Date = Date(), calendar: Calendar = .current) {
        guard delivered, jobs.insert(id).inserted else { return }
        used.formUnion(features)
        sources.formUnion(ids)
        exportDays.insert(calendar.startOfDay(for: now))
        for goal in [100, 1_000] where sources.count >= goal && achievements.insert(goal).inserted {
            pending.append(goal)
        }
    }

    mutating func dismissGoal(_ goal: Int) { pending.removeAll { $0 == goal } }

    mutating func requestReview(version: String, now: Date = Date()) -> Bool {
        guard exportDays.count >= 2, jobs.count >= 2, !reviewedVersions.contains(version) else { return false }
        reviewedVersions.insert(version)
        lastReview = now
        return true
    }
}
