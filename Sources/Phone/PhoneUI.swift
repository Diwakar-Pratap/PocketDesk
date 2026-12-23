import UIKit
import UniformTypeIdentifiers
import PhotosUI

/// System screens that need a touch, which are always shown on the phone.
@MainActor final class PhoneUI: NSObject, UIDocumentPickerDelegate, PHPickerViewControllerDelegate, UIAdaptivePresentationControllerDelegate {
    static let shared = PhoneUI()
    weak var presenter: UIViewController?
    private var done: (([URL]) -> Void)?

    private func present(_ v: UIViewController, _ done: (([URL]) -> Void)?) {
        guard let presenter else { done?([]); return }
        // Only one at a time: the earlier request is answered as cancelled.
        finish([])
        self.done = done
        let show = {
            presenter.present(v, animated: true)
            v.presentationController?.delegate = self
        }
        if presenter.presentedViewController != nil { presenter.dismiss(animated: false, completion: show) } else { show() }
    }

    private func finish(_ urls: [URL]) {
        let d = done
        done = nil
        d?(urls)
    }

    func pickFiles(multiple: Bool, done: @escaping ([URL]) -> Void) {
        let p = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true)
        p.allowsMultipleSelection = multiple
        p.delegate = self
        present(p, done)
    }

    func pickFolder(done: @escaping ([URL]) -> Void) {
        let p = UIDocumentPickerViewController(forOpeningContentTypes: [.folder])
        p.delegate = self
        present(p, done)
    }

    func pickPhotos(done: @escaping ([URL]) -> Void) {
        var c = PHPickerConfiguration()
        c.selectionLimit = 0
        c.filter = .any(of: [.images, .videos])
        c.preferredAssetRepresentationMode = .compatible
        let p = PHPickerViewController(configuration: c)
        p.delegate = self
        present(p, done)
    }

    func share(_ urls: [URL]) {
        let a = UIActivityViewController(activityItems: urls, applicationActivities: nil)
        if let v = presenter?.view {
            a.popoverPresentationController?.sourceView = v
            a.popoverPresentationController?.sourceRect = CGRect(x: v.bounds.midX, y: v.bounds.midY, width: 1, height: 1)
        }
        present(a, nil)
    }

    func documentPicker(_ c: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { finish(urls) }
    func documentPickerWasCancelled(_ c: UIDocumentPickerViewController) { finish([]) }
    func presentationControllerDidDismiss(_ p: UIPresentationController) { finish([]) }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let group = DispatchGroup()
        var urls: [URL] = []
        for r in results {
            let p = r.itemProvider
            let type = [UTType.movie, .image].first { p.hasItemConformingToTypeIdentifier($0.identifier) } ?? .image
            group.enter()
            p.loadFileRepresentation(forTypeIdentifier: type.identifier) { url, _ in
                // The system deletes its file as soon as this returns, so it is copied right here.
                var copy: URL?
                if let url {
                    let sub = dir.appendingPathComponent(UUID().uuidString)
                    try? FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
                    let to = sub.appendingPathComponent(url.lastPathComponent)
                    if (try? FileManager.default.copyItem(at: url, to: to)) != nil { copy = to }
                }
                DispatchQueue.main.async { copy.map { urls.append($0) }; group.leave() }
            }
        }
        group.notify(queue: .main) { [weak self] in
            self?.finish(urls)
            try? FileManager.default.removeItem(at: dir)
        }
    }
}
