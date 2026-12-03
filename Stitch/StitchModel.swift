import Foundation
import SwiftUI
import Photos
import PhotosUI
import UniformTypeIdentifiers

struct HistoryEntry: Codable, Identifiable {
    let id: UUID
    let file: String
    let format: ExportFormat
    let count: Int
    let width: Int
    let height: Int
    let date: Date
    var url: URL { ProjectStore.outputs.appendingPathComponent(id.uuidString).appendingPathComponent(file) }
}

private struct Book: Codable {
    var ledger = DeliveryLedger()
    var history: [HistoryEntry] = []
}

private struct Session: Codable {
    var selected: [Source] = []
    var draft: Draft?
    var gridDraft: GridDraft?
    var manual = false
    var preferredStyle = FrameStyle.plain
}

enum ExportTarget: String, Identifiable {
    case photos, share
    var id: String { rawValue }
}

struct ShareJob: Identifiable {
    var id: UUID
    let url: URL
    var delivery: HistoryEntry?
    var features: Set<Feature> = []
    var sources: [String] = []
    var fresh: Bool { delivery != nil }
}

@MainActor
final class StitchModel: NSObject, ObservableObject, PHPhotoLibraryChangeObserver {
    @Published var selected: [Source] = []
    @Published var draft: Draft?
    @Published private(set) var gridDraft: GridDraft?
    @Published private(set) var gridPreviews: [String: CGImage] = [:]
    @Published var previews: [CGImage] = []
    @Published var grid: [String: CGImage] = [:]
    @Published var pane = false
    @Published var progress: Double?
    @Published var delivering = false
    @Published var workLabel = ""
    @Published var status: String?
    @Published var libraryChanged = false
    @Published var authorization = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    @Published var share: ShareJob?
    @Published private(set) var pendingRecording: RecordingSelection?
    @Published private var book = Book()
    @Published var preferredStyle = FrameStyle.plain
    private var manual = false
    private var task: Task<Void, Never>?
    private var refreshTask: Task<Void, Never>?
    private var sourcesGeneration = 0
    private var started = false
    private var observing = false

    var history: [HistoryEntry] { book.history }
    var milestone: Int? { book.ledger.pending.first }
    var busy: Bool { progress != nil || share != nil }

    deinit {
        if observing { PHPhotoLibrary.shared().unregisterChangeObserver(self) }
    }

    func start() {
        guard !started else { return }
        started = true
        do {
            if Launch.reset, FileManager.default.fileExists(atPath: ProjectStore.root.path) {
                try FileManager.default.removeItem(at: ProjectStore.root)
            }
            try ProjectStore.setup()
            book = ProjectStore.read(Book.self, "book.json") ?? Book()
            if let saved = ProjectStore.read(Session.self, "draft.json") {
                selected = saved.selected
                draft = saved.draft
                gridDraft = saved.gridDraft
                manual = saved.manual
                preferredStyle = saved.preferredStyle
            }
            var active = Set(selected.compactMap(\.file))
            active.formUnion(draft?.sources.compactMap(\.inputFile) ?? [])
            active.formUnion(gridDraft?.sources.compactMap(\.file) ?? [])
            try ProjectStore.clear(ProjectStore.inputs, keeping: active)
            try ProjectStore.clear(ProjectStore.outputs, keeping: Set(history.map { $0.id.uuidString }))
            if Launch.seed {
                if selected.isEmpty { assign(try Seed.images(), manual: false) }
            } else {
                PHPhotoLibrary.shared().register(self)
                observing = true
                refresh()
            }
            loadGrid()
        } catch { status = error.localizedDescription }
    }

    nonisolated func photoLibraryDidChange(_ changeInstance: PHChange) {
        Task { @MainActor [weak self] in self?.refresh(onChange: true) }
    }

    func openDemo() {
        guard !busy else { return }
        do { assign(try Seed.images(), manual: true) }
        catch { status = error.localizedDescription }
    }

    func requestRead() {
        guard !Launch.seed else { return }
        Task {
            authorization = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
            refresh(force: !manual)
        }
    }

    func refresh(force: Bool = false, onChange: Bool = false) {
        guard !Launch.seed else { return }
        authorization = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard authorization == .authorized || authorization == .limited else {
            refreshTask?.cancel()
            if selected.contains(where: { $0.asset != nil }) { status = L.t("error.source") }
            return
        }
        let photos = Screenshots.recent()
        if !force, (manual || draft != nil || pane || busy) {
            let assets = selected.compactMap(\.asset)
            if PHAsset.fetchAssets(withLocalIdentifiers: assets, options: nil).count != assets.count {
                status = L.t("error.source")
            }
            if onChange { libraryChanged = true }
            return
        }
        refreshTask?.cancel()
        let stamp = sourcesGeneration
        refreshTask = Task {
            let sources = await Preparation.suggestion(Screenshots.groups(photos))
            guard !Task.isCancelled, stamp == sourcesGeneration, !busy else { return }
            libraryChanged = false
            assign(sources, manual: false)
        }
    }

    func assign(_ sources: [Source], manual: Bool) {
        guard sources != selected || manual != self.manual else { return }
        sourcesGeneration += 1
        selected = sources
        self.manual = manual
        let previous = draft
        draft = nil
        previews = []
        if manual, gridDraft != nil { pane = false }
        if persist() { removeRecording(previous) }
        loadGrid()
    }

    func move(_ index: Int, by offset: Int) {
        guard selected.indices.contains(index + offset) else { return }
        var sources = selected
        sources.swapAt(index, index + offset)
        assign(sources, manual: true)
    }

    func pick(_ items: [PhotosPickerItem]) {
        guard !items.isEmpty else { return }
        run("work.import") { [self] in
            var sources: [Source] = []
            var missing = 0
            for (index, item) in items.enumerated() {
                try Task.checkCancellation()
                do {
                    let asset = item.itemIdentifier.flatMap { PHAsset.fetchAssets(withLocalIdentifiers: [$0], options: nil).firstObject }
                    if let asset {
                        sources.append(Screenshots.source(asset))
                    } else if let file = try await item.loadTransferable(type: PickedImage.self) {
                        sources.append(try Screenshots.imported(file.url, id: item.itemIdentifier))
                    } else { missing += 1 }
                } catch { missing += 1 }
                progress = Double(index + 1) / Double(items.count)
            }
            try Task.checkCancellation()
            guard !sources.isEmpty else { throw StitchError.noSource }
            let stable = sources.enumerated().sorted {
                $0.element.date == $1.element.date ? $0.offset < $1.offset : $0.element.date < $1.element.date
            }.map(\.element)
            assign(stable, manual: true)
            if missing > 0 { status = L.t("error.partial") }
        }
    }

    func importBatch(_ url: URL) {
        run("work.import") { [self] in
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            let folder = try self.jobFolder()
            defer { try? FileManager.default.removeItem(at: folder) }
            let files = try await Self.unpack(url, into: folder)
            var sources: [Source] = []
            for (index, file) in files.enumerated() {
                let dest = try ProjectStore.uniqueInput()
                try FileManager.default.moveItem(at: file, to: dest)
                sources.append(try Screenshots.imported(dest))
                self.progress = Double(index + 1) / Double(files.count)
            }
            assign(sources, manual: true)
        }
    }

    func pickGrid(_ picks: [GridPick], entitlement: Entitlement) {
        guard !picks.isEmpty else { return }
        let allowed = picks.prefix(entitlement.gridLimit)
        run("work.import") { [self] in
            var sources: [Source] = []
            var images: [String: CGImage] = [:]
            var copied: [URL] = []
            var retained: Set<String> = []
            defer {
                for url in copied where !retained.contains(url.lastPathComponent) {
                    try? FileManager.default.removeItem(at: url)
                }
            }
            for (index, pick) in allowed.enumerated() {
                try Task.checkCancellation()
                do {
                    let url = try await pick.copyToInputs()
                    copied.append(url)
                    try Task.checkCancellation()
                    let (source, image) = try await Self.gridInput(url, assetID: pick.assetID)
                    sources.append(source)
                    images[source.id] = image
                } catch is CancellationError { throw CancellationError() }
                catch { /* Keep readable photos in their original selection order. */ }
                progress = Double(index + 1) / Double(allowed.count)
            }
            try Task.checkCancellation()
            guard !sources.isEmpty else { throw StitchError.noSource }
            retained = Set(sources.compactMap(\.file))
            let previous = gridDraft
            let previousLong = draft
            gridDraft = GridDraft(sources: sources)
            gridPreviews = images
            draft = nil
            previews = []
            pane = true
            if persist() {
                removeGridFiles(previous, keeping: retained)
                removeRecording(previousLong)
                if sources.count < allowed.count { status = L.t("grid.error.partial") }
            }
        }
    }

    private nonisolated static func gridInput(_ url: URL, assetID: String?) async throws -> (Source, CGImage) {
        try autoreleasepool {
            let imported = try Screenshots.imported(url, id: assetID)
            let source = Source(id: url.lastPathComponent, fingerprint: imported.fingerprint, date: imported.date,
                                file: imported.file, width: imported.width, height: imported.height)
            return (source, try GridExporter.thumbnail(source, limit: 180))
        }
    }

    private nonisolated static func unpack(_ url: URL, into folder: URL) async throws -> [URL] {
        try TransferBatch.unpack(url, into: folder)
    }

    func stitch(_ sources: [Source], mode: WidthMode) {
        run("work.stitch") { [self] in
            let result = try await Preparation.make(sources, mode: mode) { [weak self] value in
                await self?.advance(value)
            }
            try Task.checkCancellation()
            show(result)
        }
    }

    func pickRecording(_ pick: RecordingPick, entitlement: @escaping () -> Entitlement,
                       limitReached: @escaping () -> Void) {
        run("recording.work.import") { [self] in
            discardRecording()
            let folder = try jobFolder()
            defer { try? FileManager.default.removeItem(at: folder) }
            let selected = try await pick.copy(folder)
            try Task.checkCancellation()
            workLabel = L.t("recording.work.frames")
            let recording: RecordingSelection
            do {
                recording = try await RecordingSampling.extract(selected) { [weak self] value in
                    await self?.advance(value * 0.7)
                }
            } catch let failure as RecordingError {
                throw failure
            } catch {
                try Task.checkCancellation()
                throw RecordingError.unreadable
            }
            try Task.checkCancellation()
            let file = ProjectStore.inputs.appendingPathComponent(selected.lastPathComponent)
            try FileManager.default.moveItem(at: selected, to: file)
            pendingRecording = recording
            let access = entitlement()
            if !access.requiredForCount(recording.sources.count).isEmpty {
                limitReached()
                return
            }
            try await prepareRecording(recording, limit: recording.sources.count)
        }
    }

    func continueRecording(entitlement: Entitlement, trim: Bool = false) {
        guard let recording = pendingRecording else { return }
        let free = trim || !entitlement.requiredForCount(recording.sources.count).isEmpty
        let limit = free ? Entitlement.freeLimit : recording.sources.count
        run("work.stitch") { [self] in try await prepareRecording(recording, limit: limit, initial: 0) }
    }

    func discardRecording() {
        if let file = pendingRecording?.sources.first?.inputFile {
            try? FileManager.default.removeItem(at: ProjectStore.inputs.appendingPathComponent(file))
        }
        pendingRecording = nil
    }

    private func prepareRecording(_ recording: RecordingSelection, limit: Int, initial: Double = 0.7) async throws {
        var keep = false
        defer {
            if keep { pendingRecording = nil }
            else { discardRecording() }
        }
        workLabel = L.t("work.stitch")
        let result = try await Preparation.makeRecording(Array(recording.sources.prefix(limit)), gaps: recording.gaps) { [weak self] value in
            await self?.advance(initial + (1 - initial) * value)
        }
        try Task.checkCancellation()
        keep = true
        show(result)
        if status == nil { status = L.t("recording.ready") }
    }

    func replaceRecordingFrame(at index: Int, with source: Source) {
        guard let draft, previews.indices.contains(index) else { return }
        run("work.stitch") { [self] in
            let (updated, preview) = try await Preparation.replaceRecordingFrame(in: draft, at: index, with: source)
            try Task.checkCancellation()
            previews[index] = preview
            self.draft = updated
            if persist(), !draft.masks.isEmpty { status = L.t("seam.remask") }
        }
    }

    private func show(_ result: PreparedDraft) {
        var prepared = result.draft
        prepared.style = preferredStyle
        let previous = draft
        let previousGrid = gridDraft
        previews = result.thumbnails
        draft = prepared
        gridDraft = nil
        gridPreviews = [:]
        pane = true
        if persist() {
            removeGridFiles(previousGrid)
            removeRecording(previous)
        }
    }

    private func removeRecording(_ old: Draft?) {
        guard let filename = old?.slices.first?.source.recordingFrame?.video,
              draft?.slices.first?.source.recordingFrame?.video != filename else { return }
        try? FileManager.default.removeItem(at: ProjectStore.inputs.appendingPathComponent(filename))
    }

    func reopen() {
        if let gridDraft {
            if gridPreviews.count == gridDraft.sources.count { pane = true; return }
            run("work.import") { [self] in
                gridPreviews = try await Self.loadGridPreviews(gridDraft.sources)
                try Task.checkCancellation()
                pane = true
            }
            return
        }
        guard let draft else { return }
        if previews.count == draft.slices.count { pane = true; return }
        run("work.stitch") { [self] in
            var images: [CGImage] = []
            let height = Preparation.recordingThumbnailHeight
            let decoder = draft.slices.first?.source.recordingFrame.map {
                RecordingDecoder(url: ProjectStore.inputs.appendingPathComponent($0.video), limit: height)
            }
            for source in draft.sources {
                try Task.checkCancellation()
                if let decoder, let frame = source.recordingFrame {
                    let image = try await decoder.frame(at: frame.tick).image
                    images.append(try Preparation.thumbnail(image, maxWidth: Preparation.recordingThumbnailWidth, maxHeight: height))
                } else {
                    let image = try await Screenshots.image(source, limit: 920)
                    images.append(try Preparation.thumbnail(image, maxWidth: draft.slices.count >= 20 ? 264 : 420))
                }
            }
            previews = images
            pane = true
        }
    }

    private nonisolated static func loadGridPreviews(_ sources: [Source]) async throws -> [String: CGImage] {
        var images: [String: CGImage] = [:]
        for source in sources {
            try Task.checkCancellation()
            images[source.id] = try autoreleasepool { try GridExporter.thumbnail(source, limit: 180) }
        }
        return images
    }

    func updateGrid(_ change: (inout GridDraft) -> Void) {
        guard !busy, var value = gridDraft else { return }
        change(&value)
        guard value != gridDraft else { return }
        gridDraft = value
        persist()
    }

    func moveGrid(_ source: String, to destination: String) -> Bool {
        guard !busy, var value = gridDraft, value.move(source, to: destination) else { return false }
        gridDraft = value
        persist()
        return true
    }

    func trimGrid(to limit: Int) {
        guard !busy, var value = gridDraft, value.sources.count > limit else { return }
        let previous = value
        value.sources = Array(value.sources.prefix(limit))
        gridDraft = value
        let keep = Set(value.sources.map(\.id))
        gridPreviews = gridPreviews.filter { keep.contains($0.key) }
        if persist() { removeGridFiles(previous, keeping: Set(value.sources.compactMap(\.file))) }
    }

    private func removeGridFiles(_ old: GridDraft?, keeping: Set<String> = []) {
        for file in old?.sources.compactMap(\.file) ?? [] where !keeping.contains(file) {
            try? FileManager.default.removeItem(at: ProjectStore.inputs.appendingPathComponent(file))
        }
    }

    func update(_ change: (inout Draft) -> Void) {
        guard !busy, var value = draft else { return }
        change(&value)
        draft = value
        persist()
    }

    func available(_ feature: Feature, entitlement: Entitlement) -> Bool {
        book.ledger.canUse(feature, entitlement: entitlement)
    }

    func blockers(for draft: Draft, entitlement: Entitlement) -> Set<Feature> {
        var result = Set(draft.features.filter { !available($0, entitlement: entitlement) })
        if draft.isRecording { result.formUnion(entitlement.requiredForCount(draft.slices.count)) }
        return result
    }

    func export(_ value: Draft, target: ExportTarget, entitlement: Entitlement) {
        guard !value.needsReview, blockers(for: value, entitlement: entitlement).isEmpty else { return }
        run("work.export") { [self] in
            let id = UUID()
            let folder = try jobFolder(id)
            defer { try? FileManager.default.removeItem(at: folder) }
            let layout = ExportLayout(value, watermark: !value.clean && !entitlement.hasPro)
            let decoder = value.slices.first?.source.recordingFrame.map {
                RecordingDecoder(url: ProjectStore.inputs.appendingPathComponent($0.video))
            }
            let url = try await Exporter.write(layout, to: folder, image: { source in
                if let decoder, let frame = source.recordingFrame { return try await decoder.frame(at: frame.tick).image }
                return try await Screenshots.image(source)
            }, progress: { [weak self] value in await self?.advance(value) })
            let delivery = HistoryEntry(id: id, file: url.lastPathComponent, format: value.format,
                                        count: value.slices.count, width: layout.width, height: layout.height, date: Date())
            let features = entitlement.hasPro ? [] : value.features
            try await deliver(delivery, from: folder, target: target, features: features, sources: value.sources)
        }
    }

    func exportGrid(_ value: GridDraft, target: ExportTarget, entitlement: Entitlement) {
        guard (1...entitlement.gridLimit).contains(value.sources.count) else { return }
        run("work.export") { [self] in
            let id = UUID()
            let folder = try jobFolder(id)
            defer { try? FileManager.default.removeItem(at: folder) }
            let layout = GridLayout(value)
            let url = try await GridExporter.write(value, to: folder, progress: { [weak self] in await self?.advance($0) })
            let delivery = HistoryEntry(id: id, file: url.lastPathComponent, format: value.format,
                                        count: value.sources.count, width: layout.width, height: layout.height, date: Date())
            try await deliver(delivery, from: folder, target: target, features: [], sources: value.sources)
        }
    }

    private func deliver(_ entry: HistoryEntry, from folder: URL, target: ExportTarget,
                         features: Set<Feature>, sources: [Source]) async throws {
        try Task.checkCancellation()
        let destination = entry.url.deletingLastPathComponent()
        try FileManager.default.moveItem(at: folder, to: destination)
        var retain = false
        defer { if !retain { try? FileManager.default.removeItem(at: destination) } }
        let fingerprints = sources.map(\.fingerprint)
        if target == .photos {
            delivering = true
            if !Launch.seed { try await Screenshots.save(entry.url) }
            finish(entry, features: features, sources: fingerprints)
        } else {
            share = ShareJob(id: entry.id, url: entry.url, delivery: entry, features: features, sources: fingerprints)
        }
        retain = true
    }

    func shared(_ job: ShareJob, completed: Bool, failure: Bool) {
        guard share?.id == job.id else { return }
        if completed, let delivery = job.delivery {
            finish(delivery, features: job.features, sources: job.sources)
        } else if let delivery = job.delivery {
            try? FileManager.default.removeItem(at: delivery.url.deletingLastPathComponent())
        }
        if completed && !job.fresh { status = L.t("status.shared") }
        if !completed { status = L.t(failure ? "error.write" : "status.cancelled") }
        share = nil
    }

    func shareHistory(_ entry: HistoryEntry) {
        guard !busy, FileManager.default.fileExists(atPath: entry.url.path) else { return }
        share = ShareJob(id: UUID(), url: entry.url)
    }

    func delete(_ item: HistoryEntry) {
        var updated = book
        updated.history.removeAll { $0.id == item.id }
        guard write(updated) else { return }
        try? FileManager.default.removeItem(at: item.url.deletingLastPathComponent())
    }

    func dismiss(_ goal: Int) {
        var updated = book
        updated.ledger.dismissGoal(goal)
        _ = write(updated)
    }

    func shouldReview() -> Bool {
        guard !Launch.seed, !pane, !busy else { return false }
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        var updated = book
        return updated.ledger.requestReview(version: version) && write(updated)
    }

    @discardableResult
    func persist() -> Bool {
        do {
            try ProjectStore.write(Session(selected: selected, draft: draft, gridDraft: gridDraft, manual: manual,
                                           preferredStyle: preferredStyle), "draft.json")
            return true
        } catch {
            status = error.localizedDescription
            return false
        }
    }

    func cancel() { if !delivering { task?.cancel() } }

    func closeResult() {
        pane = false
        status = nil
    }

    private func finish(_ item: HistoryEntry, features: Set<Feature>, sources: [String]) {
        var updated = book
        updated.ledger.finish(item.id, using: features, sources: sources, delivered: true)
        updated.history.insert(item, at: 0)
        let expired = Array(updated.history.dropFirst(20))
        updated.history = Array(updated.history.prefix(20))
        guard write(updated) else { return }
        for old in expired { try? FileManager.default.removeItem(at: old.url.deletingLastPathComponent()) }
        status = L.t(item.format == .pdf || share != nil ? "status.shared" : "status.saved")
    }

    private func write(_ updated: Book) -> Bool {
        do {
            try ProjectStore.write(updated, "book.json")
            book = updated
            return true
        } catch {
            book = updated
            status = error.localizedDescription
            return false
        }
    }

    private func advance(_ value: Double) { progress = value }

    private func jobFolder(_ id: UUID = UUID()) throws -> URL {
        let folder = ProjectStore.work.appendingPathComponent(id.uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private func loadGrid() {
        grid = [:]
        let stamp = sourcesGeneration
        let sources = selected
        Task {
            for source in sources {
                guard stamp == sourcesGeneration else { break }
                if let thumbnail = try? await Screenshots.image(source, limit: 180), stamp == sourcesGeneration {
                    grid[source.id] = thumbnail
                }
            }
        }
    }

    private func run(_ title: String, operation: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        workLabel = L.t(title)
        status = nil
        progress = 0
        task = Task {
            defer { progress = nil; delivering = false; task = nil }
            do { try await operation() }
            catch is CancellationError { status = L.t("status.cancelled") }
            catch { status = error.localizedDescription }
        }
    }
}
