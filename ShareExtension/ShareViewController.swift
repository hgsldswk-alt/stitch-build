import UIKit
import UniformTypeIdentifiers

final class ShareViewController: UIViewController, UIDocumentPickerDelegate {
    private let status = UILabel()
    private let busy = UIActivityIndicatorView(style: .medium)
    private let action = UIButton(type: .system)
    private let close = UIButton(type: .system)
    private var batch: URL?
    private var work: URL?
    private var loading: Task<Void, Never>?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        status.text = L.t("share.importing")
        status.textAlignment = .center
        status.font = .preferredFont(forTextStyle: .body)
        status.adjustsFontForContentSizeCategory = true
        status.numberOfLines = 0
        action.setTitle(L.t("share.files"), for: .normal)
        action.addTarget(self, action: #selector(save), for: .touchUpInside)
        action.accessibilityIdentifier = "extension.save"
        action.isHidden = true
        close.setTitle(L.t("common.close"), for: .normal)
        close.addTarget(self, action: #selector(finish), for: .touchUpInside)
        close.accessibilityIdentifier = "extension.close"
        busy.startAnimating()
        busy.hidesWhenStopped = true
        let stack = UIStackView(arrangedSubviews: [busy, status, action, close])
        stack.axis = .vertical
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 22),
            stack.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -22),
            stack.centerYAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerYAnchor),
            action.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            close.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
        ])
        let items = (extensionContext?.inputItems as? [NSExtensionItem] ?? []).flatMap { $0.attachments ?? [] }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        work = folder
        loading = Task {
            defer { busy.stopAnimating(); loading = nil }
            do {
                batch = try await Self.stage(items, into: folder)
                status.text = L.t("share.ready")
                action.isHidden = false
            } catch { status.text = L.t("share.failed") }
            UIAccessibility.post(notification: .layoutChanged, argument: status)
        }
    }

    @objc private func save() {
        guard let batch else { return }
        let picker = UIDocumentPickerViewController(forExporting: [batch], asCopy: true)
        picker.delegate = self
        present(picker, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        status.text = L.t("share.saved")
        action.isHidden = true
    }

    @objc private func finish() {
        loading?.cancel()
        if let work { try? FileManager.default.removeItem(at: work) }
        extensionContext?.completeRequest(returningItems: nil)
    }

    private nonisolated static func stage(_ providers: [NSItemProvider], into folder: URL) async throws -> URL {
        guard !providers.isEmpty else { throw CocoaError(.fileReadUnknown) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var images: [URL] = []
        for (index, provider) in providers.enumerated() {
            guard let identifier = provider.registeredTypeIdentifiers.first(where: { UTType($0)?.conforms(to: .image) == true }) else { continue }
            let url = folder.appendingPathComponent(String(index))
            try Task.checkCancellation()
            do {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                    _ = provider.loadFileRepresentation(forTypeIdentifier: identifier) { source, error in
                        continuation.resume(with: Result {
                            guard let source else { throw error ?? CocoaError(.fileReadUnknown) }
                            try FileManager.default.copyItem(at: source, to: url)
                        })
                    }
                }
            } catch {
                try Task.checkCancellation()
                guard provider.canLoadObject(ofClass: UIImage.self) else { throw error }
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                    _ = provider.loadObject(ofClass: UIImage.self) { object, error in
                        continuation.resume(with: Result {
                            guard let data = (object as? UIImage)?.pngData() else {
                                throw error ?? CocoaError(.fileReadUnknown)
                            }
                            try data.write(to: url, options: .atomic)
                        })
                    }
                }
            }
            images.append(url)
        }
        try Task.checkCancellation()
        let batch = folder.appendingPathComponent("Screenshot-Stitch.stitchbatch")
        try TransferBatch.pack(images, to: batch)
        return batch
    }
}
