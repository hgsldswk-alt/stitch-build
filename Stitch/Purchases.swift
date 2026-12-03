import Foundation
import StoreKit
import Combine

@MainActor
final class Purchases: ObservableObject {
    private enum Operation { case loading, purchasing, restoring }

    static let productID = "com.hgsldswk.stitch.premium"
    @Published private(set) var entitlement = Entitlement()
    @Published private(set) var product: Product?
    @Published private var operation: Operation?
    @Published var message: String?
    private var listener: Task<Void, Never>?
    private var revision = 0

    deinit { listener?.cancel() }

    var busy: Bool { operation != nil }
    var isPurchasing: Bool { operation == .purchasing }
    var displayPrice: String? { product?.displayPrice ?? (Launch.screenshots ? "$2.99" : nil) }

    func start() async {
        guard !Launch.seed, !Launch.freePeriod, listener == nil else { return }
        listener = Task { [weak self] in
            for await update in StoreKit.Transaction.updates {
                guard !Task.isCancelled, let self else { return }
                if case .verified(let transaction) = update, transaction.productID == Self.productID {
                    await self.apply(transaction)
                }
            }
        }
        await refresh()
    }

    func refresh() async {
        guard !Launch.seed, !Launch.freePeriod else { return }
        revision += 1
        let stamp = revision
        var purchased = false
        for await result in StoreKit.Transaction.currentEntitlements {
            if case .verified(let transaction) = result, transaction.productID == Self.productID,
               transaction.productType == .nonConsumable, transaction.revocationDate == nil, !transaction.isUpgraded {
                purchased = true
            }
        }
        if revision == stamp { entitlement.purchasedPro = purchased }
    }

    func load() async {
        guard !Launch.seed, !busy, product == nil else { return }
        operation = .loading
        message = nil
        defer { operation = nil }
        product = try? await Product.products(for: [Self.productID]).first { $0.id == Self.productID && $0.type == .nonConsumable }
        if product == nil { message = L.t("purchase.catalog") }
    }

    func buy() async {
        guard !busy, let product else { return }
        operation = .purchasing
        message = nil
        defer { operation = nil }
        do {
            switch try await product.purchase() {
            case .success(.verified(let transaction)): await apply(transaction)
            case .pending: message = L.t("purchase.pending")
            case .userCancelled: break
            default: message = L.t("purchase.failed")
            }
        } catch { message = L.t("purchase.failed") }
    }

    func restore() async {
        guard !busy, !Launch.seed else { return }
        operation = .restoring
        message = nil
        defer { operation = nil }
        do {
            try await AppStore.sync()
            await refresh()
            message = L.t(entitlement.hasPro ? "purchase.restored" : "purchase.none")
        } catch { message = L.t("purchase.failed") }
    }

    private func apply(_ transaction: StoreKit.Transaction) async {
        guard transaction.productID == Self.productID, transaction.productType == .nonConsumable else { return }
        revision += 1
        entitlement.purchasedPro = transaction.revocationDate == nil && !transaction.isUpgraded
        await transaction.finish()
        if !entitlement.hasPro { await refresh() }
    }
}
