import SwiftUI
import Photos
import PhotosUI
import UniformTypeIdentifiers

enum GridPick {
    case photo(PHPickerResult)
    case sample(Int)

    func copyToInputs() async throws -> URL {
        switch self {
        case .photo(let result):
            let provider = result.itemProvider
            guard let type = provider.registeredTypeIdentifiers.first(where: {
                UTType($0)?.conforms(to: .image) == true
            }) else { throw StitchError.image }
            let target = try ProjectStore.uniqueInput()
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                provider.loadFileRepresentation(forTypeIdentifier: type) { url, error in
                    do {
                        guard let url else { throw error ?? StitchError.noSource }
                        try FileManager.default.copyItem(at: url, to: target)
                        continuation.resume()
                    } catch {
                        try? FileManager.default.removeItem(at: target)
                        continuation.resume(throwing: error)
                    }
                }
            }
            return target
        case .sample(let index):
            return try await Seed.gridImage(index)
        }
    }

    var assetID: String? {
        if case .photo(let result) = self { return result.assetIdentifier }
        return nil
    }
}

struct GridPhotoPicker: UIViewControllerRepresentable {
    let finish: ([GridPick]) -> Void

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var configuration = PHPickerConfiguration(photoLibrary: .shared())
        configuration.filter = .images
        configuration.selectionLimit = Entitlement.maxGridSelection
        configuration.selection = .ordered
        configuration.preferredAssetRepresentationMode = .current
        let controller = PHPickerViewController(configuration: configuration)
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: PHPickerViewController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(finish: finish) }

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        let finish: ([GridPick]) -> Void

        init(finish: @escaping ([GridPick]) -> Void) { self.finish = finish }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            finish(results.map(GridPick.photo))
        }
    }
}

struct SeedGridPicker: View {
    let finish: ([GridPick]) -> Void
    @State private var selection: [Int] = []

    var body: some View {
        VStack(spacing: 12) {
            SheetTitle(title: L.t("home.pick"), id: "grid.picker.close")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 3), spacing: 8) {
                ForEach(1...12, id: \.self) { index in
                    let selected = selection.contains(index)
                    Button {
                        if let position = selection.firstIndex(of: index) {
                            selection.remove(at: position)
                        } else {
                            selection.append(index)
                        }
                    } label: {
                        Label(L.f("home.image", index), systemImage: selected ? "checkmark.circle.fill" : "photo")
                            .font(.caption.bold()).frame(maxWidth: .infinity, minHeight: 48)
                            .card(selected ? Theme.yellow : .white)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityIdentifier("grid.picker.photo.\(index)")
                }
            }
            ActionButton(title: L.t("grid.picker.done"), icon: "checkmark", id: "grid.picker.done") {
                finish(selection.map(GridPick.sample))
            }.disabled(selection.isEmpty)
            Spacer()
        }.padding(16)
    }
}
