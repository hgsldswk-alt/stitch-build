import SwiftUI
import UIKit
import QuickLook
import Photos
import UniformTypeIdentifiers

extension UTType {
    static let stitchBatch = UTType(exportedAs: "com.hgsldswk.stitch.batch", conformingTo: .data)
}

struct SystemShare: UIViewControllerRepresentable {
    let url: URL
    let complete: (Bool, Bool) -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        controller.completionWithItemsHandler = { _, success, _, error in
            DispatchQueue.main.async { complete(success, error != nil) }
        }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

struct HistoryPreview: UIViewControllerRepresentable {
    let url: URL

    final class DataSource: NSObject, QLPreviewControllerDataSource {
        let url: URL
        init(url: URL) { self.url = url }
        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem { url as NSURL }
    }

    func makeCoordinator() -> DataSource { DataSource(url: url) }
    func makeUIViewController(context: Context) -> QLPreviewController {
        let controller = QLPreviewController()
        controller.dataSource = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: QLPreviewController, context: Context) {}
}

enum PhotoAccess {
    @MainActor static func manage(_ status: PHAuthorizationStatus) {
        if status == .limited,
           let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
                .first(where: { $0.activationState == .foregroundActive }),
           var controller = scene.windows.first(where: \.isKeyWindow)?.rootViewController {
            while let next = controller.presentedViewController { controller = next }
            PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: controller)
        } else if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }
}
