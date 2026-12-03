import Photos
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct RecordingPick {
    let copy: @MainActor (URL) async throws -> URL

    static func movie(_ item: PHPickerResult) -> Self {
        Self { folder in
            if let id = item.assetIdentifier,
               let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject,
               asset.duration > RecordingDecoder.maximumDuration {
                throw RecordingError.tooLong
            }
            let provider = item.itemProvider
            guard let type = provider.registeredTypeIdentifiers.first(where: { UTType($0)?.conforms(to: .movie) == true }) else {
                throw RecordingError.unreadable
            }
            let transfer = Progress(totalUnitCount: 1)
            return try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URL, Error>) in
                    let load = provider.loadFileRepresentation(forTypeIdentifier: type) { url, _ in
                        guard let url else {
                            if transfer.isCancelled { continuation.resume(throwing: CancellationError()) }
                            else { continuation.resume(throwing: RecordingError.unreadable) }
                            return
                        }
                        let ext = url.pathExtension.isEmpty ? "mov" : url.pathExtension
                        let file = folder.appendingPathComponent("Scroll-\(UUID().uuidString)").appendingPathExtension(ext)
                        do {
                            if transfer.isCancelled { throw CancellationError() }
                            try FileManager.default.copyItem(at: url, to: file)
                            if transfer.isCancelled { throw CancellationError() }
                            continuation.resume(returning: file)
                        } catch {
                            try? FileManager.default.removeItem(at: file)
                            continuation.resume(throwing: error)
                        }
                    }
                    transfer.addChild(load, withPendingUnitCount: 1)
                    if transfer.isCancelled { load.cancel() }
                }
            } onCancel: {
                transfer.cancel()
            }
        }
    }
}

struct RecordingPhotoPicker: UIViewControllerRepresentable {
    let finish: (RecordingPick?) -> Void

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var configuration = PHPickerConfiguration(photoLibrary: .shared())
        configuration.filter = .videos
        configuration.selectionLimit = 1
        configuration.preferredAssetRepresentationMode = .current
        let controller = PHPickerViewController(configuration: configuration)
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: PHPickerViewController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(finish: finish) }

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        let finish: (RecordingPick?) -> Void
        init(finish: @escaping (RecordingPick?) -> Void) { self.finish = finish }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            finish(results.first.map(RecordingPick.movie))
        }
    }
}

struct RecordingLimitPanel: View {
    let count: Int
    let trim: () -> Void
    let upgrade: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                SheetTitle(title: L.t("recording.title"), id: "recording.limit.close")
                ItemRow(title: L.f("recording.limit", count, Entitlement.freeLimit), detail: "",
                        icon: "rectangle.on.rectangle", color: Theme.yellow)
                ActionButton(title: L.t("recording.upgrade"), icon: "lock.open", id: "recording.limit.upgrade", action: upgrade)
                ActionButton(title: L.f("recording.trim", Entitlement.freeLimit), icon: "scissors",
                             id: "recording.limit.trim", secondary: true, action: trim)
            }.padding(16)
        }
    }
}

struct RecordingFrameOptions: View {
    struct Option: Identifiable {
        let source: Source
        let image: CGImage
        var id: String { source.id }
    }

    let draft: Draft
    let index: Int
    let select: (Source) -> Void
    @State private var options: [Option] = []
    @State private var previous: CGImage?
    @State private var failed = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                SheetTitle(title: L.t("recording.repick"), id: "recording.repick.close")
                Text(L.t("recording.repick.detail")).font(.footnote).foregroundStyle(Theme.muted)
                if let previous {
                    HStack(alignment: .center, spacing: 10) {
                        Image(decorative: previous, scale: 1).resizable().scaledToFit()
                            .frame(height: 102).clipShape(RoundedRectangle(cornerRadius: 8))
                        Text(L.t("seam.previous")).font(.subheadline.bold())
                    }
                }
                if failed { Notice(text: L.t("recording.error.read")) }
                else if options.isEmpty { ProgressView() }
                else if options.count == 1 { Notice(text: L.t("recording.repick.none")) }
                else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 8)], spacing: 8) {
                        ForEach(Array(options.enumerated()), id: \.element.id) { number, option in
                            frameCard(option, number: number)
                        }
                    }
                }
            }.padding(16)
        }
        .background(Theme.base)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("recording-repick-screen")
        .task { await load() }
    }

    private func frameCard(_ option: Option, number: Int) -> some View {
        let current = option.source.id == draft.slices[index].source.id
        let time = option.source.recordingFrame.map { Double($0.tick) / Double(RecordingDecoder.timescale) } ?? 0
        return Button { select(option.source) } label: {
            VStack(spacing: 4) {
                Image(decorative: option.image, scale: 1).resizable().scaledToFit()
                    .frame(height: 134).clipShape(RoundedRectangle(cornerRadius: 7))
                Text(L.f("recording.time", time)).font(.caption.monospacedDigit())
                if current { Text(L.t("recording.current")).font(.caption.bold()) }
            }.frame(maxWidth: .infinity).padding(6).card(current ? Theme.yellow : .white)
        }
        .buttonStyle(.plain)
        .disabled(current)
        .accessibilityLabel(L.f("recording.time", time))
        .accessibilityValue(current ? L.t("recording.current") : "")
        .accessibilityAddTraits(current ? .isSelected : [])
        .accessibilityIdentifier("recording.frame.\(number)")
    }

    private func load() async {
        let source = draft.slices[index].source
        guard let frame = source.recordingFrame, let before = draft.slices[index - 1].source.recordingFrame else { return }
        let next = draft.slices.indices.contains(index + 1) ? draft.slices[index + 1].source.recordingFrame?.tick : nil
        let decoder = RecordingDecoder(url: ProjectStore.inputs.appendingPathComponent(frame.video), limit: 300)
        do {
            let clip = try await decoder.inspect()
            let farEnd = next ?? (frame.tick > before.tick ? min(clip.end, frame.tick + 360) : max(clip.start, frame.tick - 360))
            let low = min(before.tick, farEnd)
            let high = max(before.tick, farEnd)
            let times = Set((1...7).map { low + (high - low) * Int64($0) / 8 } + [frame.tick])
            let reference = try await decoder.frame(at: before.tick)
            previous = reference.image
            var seen: Set<Int64> = []
            var loaded: [Option] = []
            for time in times.sorted() {
                try Task.checkCancellation()
                guard let image = try? await decoder.frame(at: time) else { continue }
                let tick = time == frame.tick ? frame.tick : image.tick
                guard (tick == frame.tick || (tick > low && tick < high)), seen.insert(tick).inserted else { continue }
                let source = RecordingSampling.source(video: frame.video, tick: tick, width: source.width, height: source.height)
                loaded.append(Option(source: source, image: image.image))
            }
            try Task.checkCancellation()
            options = loaded.sorted { ($0.source.recordingFrame?.tick ?? 0) < ($1.source.recordingFrame?.tick ?? 0) }
            failed = options.isEmpty
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }
}
