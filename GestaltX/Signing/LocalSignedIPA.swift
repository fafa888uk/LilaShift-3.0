import Foundation
import SwiftUI
import UIKit

/// Retain the temporary URL until the system Files picker finishes copying.
final class LocalSignedIPA: Identifiable, Sendable {
    let id = UUID()
    let url: URL
    private let directory: URL

    init(directory: URL) {
        self.directory = directory
        url = directory.appendingPathComponent("LilaShift-Signed.ipa")
    }

    deinit {
        let temp = directory
        DispatchQueue.global(qos: .utility).async {
            guard temp.deletingLastPathComponent().standardizedFileURL.path == FileManager.default.temporaryDirectory.standardizedFileURL.path,
                  temp.lastPathComponent.hasPrefix("Signing-"),
                  UUID(uuidString: String(temp.lastPathComponent.dropFirst(8))) != nil else { return }
            try? FileManager.default.removeItem(at: temp)
        }
    }
}

struct LocalSignedIPAPicker: UIViewControllerRepresentable {
    let item: LocalSignedIPA
    let completion: (Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(item: item, completion: completion) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let controller = UIDocumentPickerViewController(forExporting: [item.url], asCopy: true)
        controller.delegate = context.coordinator
        return controller
    }
    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        private let item: LocalSignedIPA
        private var completion: ((Bool) -> Void)?
        init(item: LocalSignedIPA, completion: @escaping (Bool) -> Void) {
            self.item = item
            self.completion = completion
        }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            completion?(false)
            completion = nil
        }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            completion?(!urls.isEmpty)
            completion = nil
        }
    }
}
