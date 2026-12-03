import SwiftUI
import PhotosUI
import StoreKit
import UniformTypeIdentifiers

@main
@MainActor
struct StitchApp: App {
    var body: some Scene { WindowGroup { StitchRoot() } }
}

enum Panel: String, Identifiable {
    case settings, order, widths, limit, style, mosaic, delivery, history, code, gridPicker, recordingPicker, recordingLimit
    var id: String { rawValue }
}

@MainActor
struct StitchRoot: View {
    private enum GridUpgrade {
        case selection([GridPick])
        case delivery(ExportTarget)
    }

    private enum RootSheet: Identifiable {
        case panel(Panel), share(ShareJob)

        var id: String {
            switch self {
            case .panel(let panel): return panel.id
            case .share(let job): return job.id.uuidString
            }
        }
    }

    @StateObject private var model = StitchModel()
    @StateObject private var purchases = Purchases()
    @Environment(\.scenePhase) private var phase
    @Environment(\.requestReview) private var requestReview
    @AppStorage("stitch.didShowPaywall") private var didShowPaywall = false
    @State private var sheet: Panel?
    @State private var afterSheet: (() -> Void)?
    @State private var paywall = false
    @State private var gridUpgrade: GridUpgrade?
    @State private var recordingUpgrade = false
    @State private var picked: [PhotosPickerItem] = []
    @State private var filePicker = false
    @State private var target = ExportTarget.photos
    @State private var widthSources: [Source] = []
    @State private var historyItem: HistoryEntry?
    @State private var exportRequest: Draft?
    @State private var seededPaywall = false
    @State private var started = false

    var body: some View {
        Group {
            if model.pane, let grid = model.gridDraft {
                ResultScreen(model: model, layout: .grid(grid), open: showEditor, deliver: startDelivery)
            } else if model.pane, let draft = model.draft {
                ResultScreen(model: model, layout: .long(draft, watermark: !purchases.entitlement.hasPro && !draft.clean,
                                 mosaicLocked: !model.available(.mosaic, entitlement: purchases.entitlement)),
                             open: showEditor, deliver: startDelivery)
            } else {
                HomeScreen(model: model, picked: $picked, open: { sheet = $0 },
                           stitch: { begin(model.selected) }, grid: { sheet = .gridPicker },
                           recording: { sheet = .recordingPicker }, history: {
                               historyItem = $0
                               sheet = .history
                           }, manage: { PhotoAccess.manage(model.authorization) })
            }
        }
        .foregroundStyle(Theme.ink)
        .background(Theme.base.ignoresSafeArea())
        .tint(Theme.navy)
        .preferredColorScheme(.light)
        .safeAreaInset(edge: .top, spacing: 0) { feedback }
        .sheet(item: presentedSheet, onDismiss: {
            let pending = afterSheet
            afterSheet = nil
            if pending == nil, !recordingUpgrade { model.discardRecording() }
            pending?()
        }) { presentation in
            switch presentation {
            case .panel(let panel): panelView(panel)
            case .share(let job):
                SystemShare(url: job.url) { complete, failed in model.shared(job, completed: complete, failure: failed) }
                    .interactiveDismissDisabled()
            }
        }
        .fullScreenCover(isPresented: $paywall, onDismiss: finishUpgrade) {
            Paywall(purchases: purchases, gridLimitReached: gridUpgrade != nil,
                    recordingLimitCount: recordingUpgrade ? model.pendingRecording?.sources.count : nil) { paywall = false }
        }
        .fileImporter(isPresented: $filePicker, allowedContentTypes: [.stitchBatch]) { result in
            if case .success(let url) = result { model.importBatch(url) }
        }
        .onOpenURL { model.start(); model.importBatch($0) }
        .onChange(of: picked) { _, items in
            guard !items.isEmpty else { return }
            model.pick(items)
            picked = []
        }
        .onChange(of: phase) { _, value in if value == .active { model.refresh() } }
        .task {
            guard !started else { return }
            started = true
            model.start()
            await purchases.start()
            firstPaywall()
        }
        .task(id: canReview) {
            guard canReview else { return }
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled, model.shouldReview() { requestReview() }
        }
    }

    private var presentedSheet: Binding<RootSheet?> {
        Binding {
            if let job = model.share { return .share(job) }
            return sheet.map(RootSheet.panel)
        } set: { value in
            guard value == nil else { return }
            if model.share != nil { model.share = nil }
            else { sheet = nil }
        }
    }

    private var canReview: Bool {
        !model.pane && !model.busy && !paywall && sheet == nil && !filePicker &&
        model.status == nil && phase == .active && model.milestone == nil
    }

    @ViewBuilder private var feedback: some View {
        if let progress = model.progress {
            HStack {
                VStack(alignment: .leading) {
                    Text(model.workLabel).font(.footnote.bold())
                    ProgressView(value: progress)
                        .accessibilityIdentifier("work.progress")
                }
                IconButton(icon: "xmark", title: L.t("common.cancel"), id: "work.cancel") { model.cancel() }
                    .disabled(model.delivering)
            }
            .padding(10).card().padding(.horizontal, 16)
        } else if let status = model.status {
            HStack {
                Notice(text: status)
                IconButton(icon: "xmark", title: L.t("common.close"), id: "status.close") { model.status = nil }
            }
            .padding(.horizontal, 16)
        }
    }

    private func firstPaywall() {
        guard !Launch.freePeriod, !purchases.entitlement.hasPro else { return }
        if Launch.seed {
            guard !Launch.skipFirstPaywall,
                  !seededPaywall, !UserDefaults.standard.bool(forKey: "stitch.seedPaywall") || Launch.reset else { return }
            seededPaywall = true
            UserDefaults.standard.set(true, forKey: "stitch.seedPaywall")
        } else {
            guard !didShowPaywall else { return }
            didShowPaywall = true
        }
        if !Launch.skipFirstPaywall { paywall = true }
    }

    private func begin(_ sources: [Source], acceptedLimit: Bool = false) {
        guard sources.count >= 2, !model.busy else { return }
        let overLimit = !purchases.entitlement.requiredForCount(sources.count).isEmpty
        if overLimit && !acceptedLimit { sheet = .limit; return }
        if Set(sources.map(\.width)).count > 1 {
            widthSources = sources
            sheet = .widths
        } else {
            sheet = nil
            model.stitch(sources, mode: .fit)
        }
    }

    private func showEditor(_ panel: Panel) {
        if panel == .mosaic, !model.available(.mosaic, entitlement: purchases.entitlement),
           model.draft != nil {
            paywall = true
        } else {
            sheet = panel
        }
    }

    private func startDelivery(_ route: ExportTarget) {
        if let grid = model.gridDraft {
            guard !model.busy else { return }
            if grid.sources.count > purchases.entitlement.gridLimit {
                gridUpgrade = .delivery(route)
                paywall = true
            } else {
                model.exportGrid(grid, target: route, entitlement: purchases.entitlement)
            }
            return
        }
        guard var draft = model.draft, !model.busy, !draft.needsReview else { return }
        if route == .photos, draft.format == .pdf { draft.format = .png }
        let blockers = model.blockers(for: draft, entitlement: purchases.entitlement)
        if !blockers.isEmpty { paywall = true; return }
        let layout = ExportLayout(draft, watermark: !purchases.entitlement.hasPro && !draft.clean)
        if (!purchases.entitlement.hasPro && !draft.features.isEmpty) || layout.scale < 1 {
            target = route
            exportRequest = draft
            sheet = .delivery
        } else {
            model.export(draft, target: route, entitlement: purchases.entitlement)
        }
    }

    private func finishGridPicking(_ picks: [GridPick]) {
        dismissSheet {
            guard !picks.isEmpty else { return }
            if picks.count > purchases.entitlement.gridLimit {
                gridUpgrade = .selection(picks)
                paywall = true
            } else {
                model.pickGrid(picks, entitlement: purchases.entitlement)
            }
        }
    }

    private func finishGridUpgrade() {
        guard let pending = gridUpgrade else { return }
        gridUpgrade = nil
        switch pending {
        case .selection(let picks):
            model.pickGrid(picks, entitlement: purchases.entitlement)
        case .delivery(let route):
            if purchases.entitlement.hasPro { startDelivery(route) }
            else { model.trimGrid(to: purchases.entitlement.gridLimit) }
        }
    }

    private func finishUpgrade() {
        guard recordingUpgrade else { finishGridUpgrade(); return }
        recordingUpgrade = false
        if purchases.entitlement.hasPro { model.continueRecording(entitlement: purchases.entitlement) }
        else if model.pendingRecording != nil { sheet = .recordingLimit }
    }

    private func finishRecordingPicking(_ pick: RecordingPick?) {
        dismissSheet {
            guard let pick else { return }
            model.pickRecording(pick, entitlement: { purchases.entitlement }, limitReached: { sheet = .recordingLimit })
        }
    }

    private func dismissSheet(then action: @escaping () -> Void) {
        afterSheet = action
        sheet = nil
    }

    @ViewBuilder private func panelView(_ panel: Panel) -> some View {
        Group {
            switch panel {
            case .settings:
                SettingsPanel(model: model, purchases: purchases, openCode: { sheet = .code },
                              importFiles: { dismissSheet { filePicker = true } },
                              upgrade: { dismissSheet { paywall = true } },
                              demo: { sheet = nil; model.openDemo() })
            case .order: OrderPanel(model: model)
            case .widths:
                WidthPanel(sources: widthSources) { mode in sheet = nil; model.stitch(widthSources, mode: mode) }
            case .limit:
                LimitPanel(count: model.selected.count,
                           available: model.available(.unlimited, entitlement: purchases.entitlement),
                           useFirst: { begin(Array(model.selected.prefix(Entitlement.freeLimit)), acceptedLimit: true) },
                           sample: { begin(model.selected, acceptedLimit: true) },
                           upgrade: { dismissSheet { paywall = true } })
            case .style:
                StylePanel(model: model, pro: purchases.entitlement.hasPro, gate: { feature in
                    guard model.available(feature, entitlement: purchases.entitlement) else {
                        dismissSheet { paywall = true }
                        return false
                    }
                    return true
                })
            case .mosaic:
                if let draft = model.draft { MosaicPanel(model: model, draft: draft) }
            case .delivery:
                if let draft = exportRequest {
                    DeliveryPanel(draft: draft, showSamples: !purchases.entitlement.hasPro) {
                        dismissSheet { model.export(draft, target: target, entitlement: purchases.entitlement) }
                    }
                }
            case .history:
                if let item = historyItem {
                    VStack(spacing: 8) {
                        SheetTitle(title: L.t("home.history"), id: "history.close")
                        HistoryPreview(url: item.url)
                        HStack {
                            ActionButton(title: L.t("result.share"), icon: "square.and.arrow.up", id: "history.share") {
                                dismissSheet { model.shareHistory(item) }
                            }
                            ActionButton(title: L.t("history.delete"), icon: "trash", id: "history.delete", secondary: true) {
                                model.delete(item)
                                sheet = nil
                            }
                        }
                    }.padding(16)
                }
            case .code: CodePanel(model: model)
            case .gridPicker:
                if Launch.seed { SeedGridPicker(finish: finishGridPicking) }
                else { GridPhotoPicker(finish: finishGridPicking) }
            case .recordingPicker:
                #if DEBUG
                if Launch.seed && ProcessInfo.processInfo.arguments.contains("-seed-recording") {
                    SeedRecordingPicker(finish: finishRecordingPicking)
                } else {
                    RecordingPhotoPicker(finish: finishRecordingPicking)
                }
                #else
                RecordingPhotoPicker(finish: finishRecordingPicking)
                #endif
            case .recordingLimit:
                if let recording = model.pendingRecording {
                    RecordingLimitPanel(count: recording.sources.count, trim: {
                        dismissSheet { model.continueRecording(entitlement: purchases.entitlement, trim: true) }
                    }, upgrade: {
                        dismissSheet {
                            recordingUpgrade = true
                            paywall = true
                        }
                    })
                }
            }
        }
        .foregroundStyle(Theme.ink)
        .presentationBackground(Theme.base)
    }
}
