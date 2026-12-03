import SwiftUI

struct Paywall: View {
    @ObservedObject var purchases: Purchases
    var gridLimitReached = false
    var recordingLimitCount: Int?
    let close: () -> Void

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: 9) {
                    HStack {
                        Spacer()
                        IconButton(icon: "xmark", title: L.t("common.close"), id: "paywall.close", action: close)
                    }
                    hero(height: min(133, max(86, geometry.size.height * 0.17)))
                    features
                    purchase
                    if let message = purchases.message { Notice(text: message) }
                    Spacer(minLength: 0)
                    controls
                }
                .frame(minHeight: geometry.size.height, alignment: .top)
                .padding(.horizontal, 16)
            }
        }
        .foregroundStyle(Theme.ink)
        .background(Theme.base.ignoresSafeArea())
        .task { await purchases.load() }
        .onChange(of: purchases.entitlement.hasPro) { _, value in if value { close() } }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("paywall.screen")
    }

    private func hero(height: CGFloat) -> some View {
        VStack(spacing: 5) {
            Image("PaywallArt").resizable().scaledToFit().frame(height: height).accessibilityHidden(true)
            Text(L.t("paywall.title"))
                .font(.system(.largeTitle, design: .rounded, weight: .bold))
                .lineLimit(1).minimumScaleFactor(0.63)
                .accessibilityAddTraits(.isHeader).accessibilityIdentifier("paywall.title")
            Text(promise)
                .font(.footnote).multilineTextAlignment(.center).foregroundStyle(Theme.muted)
                .accessibilityIdentifier(gridLimitReached ? "grid.paywall.limit" : "paywall.promise")
        }
        .padding(8).frame(maxWidth: .infinity)
        .background(LinearGradient(colors: [Theme.pink, Theme.yellow.opacity(0.5)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 20))
    }

    private var features: some View {
        VStack(spacing: 1) {
            ForEach(Feature.allCases, id: \.self) { feature in
                ItemRow(title: feature.title, detail: feature.detail, icon: feature.icon,
                        color: feature == .watermark ? Theme.yellow : feature == .mosaic || feature == .pdf ? Theme.blue : Theme.pink)
                if feature != .frame { Divider() }
            }
        }.padding(.horizontal, 9).padding(.vertical, 3).card()
    }

    private var purchase: some View {
        VStack(spacing: 4) {
            if let price = purchases.displayPrice {
                ActionButton(title: L.f("paywall.price", price), icon: "lock.open", id: "paywall.buy") {
                    Task { await purchases.buy() }
                }.disabled(purchases.isPurchasing)
            } else if !Launch.seed {
                ActionButton(title: L.t(purchases.busy ? "purchase.loading" : "purchase.retry"),
                             icon: "arrow.clockwise", id: "paywall.reload") { Task { await purchases.load() } }
                    .disabled(purchases.busy)
            }
            if !gridLimitReached && recordingLimitCount == nil {
                Text(L.t("paywall.samples")).font(.caption).multilineTextAlignment(.center).foregroundStyle(Theme.muted)
            }
        }
    }

    private var controls: some View {
        VStack(spacing: 3) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 17) { links }
                VStack(spacing: 0) { links }
            }
            if !gridLimitReached && recordingLimitCount == nil {
                Text(L.t("paywall.free")).font(.caption).multilineTextAlignment(.center).foregroundStyle(Theme.muted)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, 4)
    }

    private var promise: String {
        if let count = recordingLimitCount { return L.f("recording.limit", count, Entitlement.freeLimit) }
        return L.t(gridLimitReached ? "grid.paywall.limit" : "paywall.promise")
    }

    @ViewBuilder private var links: some View {
        Button(L.t("paywall.continue"), action: close)
            .font(.footnote.bold()).frame(minHeight: 44).accessibilityIdentifier("paywall.continue")
        Button(L.t("purchase.restore")) { Task { await purchases.restore() } }
            .font(.footnote).frame(minHeight: 44).accessibilityIdentifier("paywall.restore")
            .disabled(purchases.busy || Launch.seed)
    }
}
