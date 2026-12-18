// SPDX-License-Identifier: GPL-3.0-only
// File handoff follows LoadController / LCSign's Share Extension workflow.
import UIKit
import UniformTypeIdentifiers

@objc(GXShareViewController)
final class ShareViewController: UIViewController {
    private enum Receipt: Sendable {
        case file(SharedPlistInbox, SharedPlistEntry)
        case network(SharedNetworkInbox.Entry)
        case routed(SharedRoutedInbox.Entry)

        var route: String {
            switch self {
            case .file, .routed: "share"
            case .network: "network-share"
            }
        }
        var confirmation: String {
            switch self {
            case .file(let inbox, _):
                inbox.kind == .wallpaper
                    ? "Open LilaShift to confirm importing the wallpaper pack."
                    : "Open LilaShift to confirm importing the plist."
            case .network:
                "Open Network Hub in LilaShift to confirm importing the network configuration."
            case .routed(let entry):
                switch entry.kind {
                case .gpx: "Open LilaShift to import the GPX route in Virtual Location."
                case .network: "Open Network Hub in LilaShift to confirm importing the network configuration."
                default: "Open LilaShift to finish importing in App Signing."
                }
            }
        }
        func cancel() {
            switch self {
            case .file(let inbox, let entry): try? inbox.acknowledge(entry)
            case .network(let entry): try? entry.remove()
            case .routed(let entry): SharedRoutedInbox.discard(entry)
            }
        }
    }
    private let status = UILabel()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let closeButton = UIButton(type: .system)
    private var started = false
    private var work: Task<Void, Never>?
    private var receivedMessage: String?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        let title = UILabel()
        title.text = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
            ?? text("LilaShift")
        title.font = .preferredFont(forTextStyle: .title2)
        title.textAlignment = .center
        status.text = text("Importing…")
        status.font = .preferredFont(forTextStyle: .body)
        status.numberOfLines = 0
        status.textAlignment = .center
        closeButton.setTitle(text("Cancel"), for: .normal)
        closeButton.addTarget(self, action: #selector(close), for: .touchUpInside)
        let stack = UIStackView(arrangedSubviews: [title, spinner, status, closeButton])
        stack.axis = .vertical
        stack.spacing = 20
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 28),
            stack.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -28),
            stack.centerYAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerYAnchor)
        ])
        spinner.startAnimating()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !started else { return }
        started = true
        work = Task { await receive() }
    }

    private func receive() async {
        do {
            let providers = (extensionContext?.inputItems as? [NSExtensionItem])?.flatMap { $0.attachments ?? [] } ?? []
            guard providers.count == 1 else { throw SharedPlistError(key: "Share one file at a time.") }
            guard SharedAppGroups.inboxes.first != nil else {
                throw SharedPlistError(key: "Sign LilaShift and its share extension with the same App Group, then try again.")
            }
            let receipt = try await read(providers[0])
            if Task.isCancelled { receipt.cancel(); throw CancellationError() }
            receivedMessage = receipt.confirmation
            // The inbox is the durable handoff; URL opening is just a notification.
            var components = URLComponents()
            components.scheme = SharedAppGroups.hostURLScheme
            components.host = receipt.route
            components.queryItems = [URLQueryItem(name: "from", value: SharedAppGroups.hostBundleIdentifier)]
            guard let url = components.url else { throw SharedPlistError(key: "The shared plist could not be read. Share it again.") }
            if let context = extensionContext {
                let opened = await context.open(url)
                guard !Task.isCancelled else { return }
                if opened { finish() } else { openContainingApp(url) }
            } else { showSaved() }
        } catch is CancellationError {
            // The user closed the extension before publishing a document.
        } catch {
            spinner.stopAnimating()
            status.text = error.localizedDescription
            closeButton.setTitle(text("OK"), for: .normal)
        }
    }

    private func read(_ provider: NSItemProvider) async throws -> Receipt {
        let wallpaperTypes = ["com.fafa.lilashift.aurora.wallpaper", "com.huami.gestaltx.wallpaper"]
        var types = wallpaperTypes + [UTType.zip.identifier, UTType.propertyList.identifier,
                                      UTType.xml.identifier, UTType.data.identifier]
        let typeIdentifiers = provider.registeredTypeIdentifiers
        types += provider.registeredTypeIdentifiers.filter { !types.contains($0) && $0 != UTType.fileURL.identifier }
        var firstError: Error?
        for type in types where provider.hasItemConformingToTypeIdentifier(type) {
            for inPlace in [false, true] {
                do { return try await readFile(provider, type: type, inPlace: inPlace, typeIdentifiers: typeIdentifiers) }
                catch {
                    try Task.checkCancellation()
                    if firstError == nil { firstError = error }
                }
            }
        }
        guard provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) else {
            throw firstError ?? SharedRoutedInbox.InboxError.unsupported
        }
        let suggestedName = provider.suggestedName
        return try await ItemProviderLoad<Receipt>.load { request in
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, error in
                request.complete(onDiscard: { $0.cancel() }) {
                    if let error { throw error }
                    let url = (item as? URL) ?? (item as? Data).flatMap { URL(dataRepresentation: $0, relativeTo: nil) }
                    guard let url else { throw SharedPlistError(key: "The shared plist could not be read. Share it again.") }
                    return try Self.save(url, suggestedName: suggestedName, typeIdentifiers: typeIdentifiers, checkCancellation: request.checkCancellation)
                }
            }
            return nil
        }
    }

    private func readFile(_ provider: NSItemProvider, type: String, inPlace: Bool, typeIdentifiers: [String]) async throws -> Receipt {
        let suggestedName = provider.suggestedName
        return try await ItemProviderLoad<Receipt>.load { request in
            let complete: @Sendable (URL?, Error?) -> Void = { url, error in
                request.complete(onDiscard: { $0.cancel() }) {
                    if let error { throw error }
                    guard let url else { throw SharedPlistError(key: "The shared plist could not be read. Share it again.") }
                    return try Self.save(url, suggestedName: suggestedName, typeIdentifiers: typeIdentifiers, checkCancellation: request.checkCancellation)
                }
            }
            if inPlace {
                return provider.loadInPlaceFileRepresentation(forTypeIdentifier: type) { url, _, error in complete(url, error) }
            } else {
                return provider.loadFileRepresentation(forTypeIdentifier: type, completionHandler: complete)
            }
        }
    }

    /// Dispatch by file kind. Only a MobileGestalt plist reaches the
    /// plist inbox (and its CacheExtra/device verification); signing
    /// material and GPX go to the routed inbox for their own pages,
    /// network files keep the sealed envelope, wallpaper packs keep
    /// the archive queue, and anything else is refused with a clear
    /// message instead of a MobileGestalt error.
    nonisolated private static func save(_ url: URL, suggestedName: String?, typeIdentifiers: [String], checkCancellation: () throws -> Void) throws -> Receipt {
        let name = suggestedName ?? url.lastPathComponent
        var kind = SharedFileKind.classify(name: name, typeIdentifiers: typeIdentifiers)
        if kind == .unknown {
            kind = SharedFileKind.classify(name: url.lastPathComponent, typeIdentifiers: typeIdentifiers)
        }
        switch kind {
        case .network:
            let data = try SharedPlistInbox.readAttachment(at: url, limit: SharedNetworkInbox.maxBytes)
            try checkCancellation()
            let receipt = Receipt.network(try SharedNetworkInbox.stage(data))
            do { try checkCancellation() } catch { receipt.cancel(); throw error }
            return receipt
        case .ipa, .certificate, .profile, .teamKey, .gpx:
            try checkCancellation()
            let receipt = Receipt.routed(try SharedRoutedInbox.stage(url, kind: kind, name: name))
            do { try checkCancellation() } catch { receipt.cancel(); throw error }
            return receipt
        case .mobileGestaltPlist, .wallpaper:
            let wallpaper = kind == .wallpaper
            let inbox = wallpaper ? SharedAppGroups.wallpaperInboxes.first : SharedAppGroups.inboxes.first
            guard let inbox else { throw SharedPlistError(key: "Sign LilaShift and its share extension with the same App Group, then try again.") }
            try checkCancellation()
            let entry: SharedPlistEntry
            if wallpaper { entry = try inbox.enqueueWallpaper(at: url, name: name, checkCancellation: checkCancellation) }
            else {
                let data = try SharedPlistInbox.readDocument(at: url)
                try checkCancellation()
                entry = try inbox.enqueue(data, name: name)
            }
            let receipt = Receipt.file(inbox, entry)
            do { try checkCancellation() } catch { receipt.cancel(); throw error }
            return receipt
        case .unknown:
            throw SharedRoutedInbox.InboxError.unsupported
        }
    }

    // Same modern responder-chain open used by LoadController. No sharedApplication.
    private func openContainingApp(_ url: URL) {
        var responder: UIResponder? = self
        while let current = responder {
            if let app = current as? UIApplication {
                app.open(url, options: [:]) { [weak self] opened in
                    guard let self, self.work?.isCancelled != true else { return }
                    if opened { self.finish() } else { self.showSaved() }
                }
                return
            }
            responder = current.next
        }
        showSaved()
    }

    private func showSaved() {
        spinner.stopAnimating()
        status.text = text(receivedMessage ?? "Open LilaShift to finish importing.")
        closeButton.setTitle(text("OK"), for: .normal)
    }
    private func finish() { extensionContext?.completeRequest(returningItems: nil) }
    @objc private func close() {
        work?.cancel()
        extensionContext?.completeRequest(returningItems: nil)
    }
    private func text(_ key: String) -> String { SharedLocalization.localized(key) }
}
