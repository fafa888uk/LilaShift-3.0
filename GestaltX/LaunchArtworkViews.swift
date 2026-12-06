// SPDX-License-Identifier: GPL-3.0-only
import Combine
import Photos
import PhotosUI
import SwiftUI

@MainActor
final class LaunchArtworkModel: ObservableObject {
    @Published private(set) var draft: Data?
    @Published private(set) var saved: Data?
    @Published private(set) var savedPreviewUnreadable = false
    @Published private(set) var busy = false
    @Published private(set) var feedback: String?
    @Published private(set) var failed = false
    private let store = LaunchArtworkPreviewStore(storage: AppDirectories.launchImagesStorage)

    var visible: Data? { draft ?? saved }

    func load() async {
        await perform(AL("The saved launch preview could not be read.")) {
            do {
                saved = try await store.read()
                savedPreviewUnreadable = false
            } catch {
                savedPreviewUnreadable = true
                throw error
            }
        }
    }

    func choose(_ item: PhotosPickerItem) async {
        await perform(L("This image could not be used. Choose another image.")) {
            guard let data = try await item.loadTransferable(type: Data.self) else {
                throw CustomizationFailure("This image could not be used. Choose another image.")
            }
            let preview = try await store.prepare(data)
            guard !Task.isCancelled else { return }
            draft = preview
        }
    }

    func discard() {
        draft = nil
        feedback = nil
    }

    func apply() async {
        guard let draft else { return }
        await perform(AL("The launch preview could not be saved locally.")) {
            try await store.apply(draft)
            saved = draft
            self.draft = nil
            savedPreviewUnreadable = false
            feedback = AL("Launch preview applied in Aurora.")
        }
    }

    func restore() async {
        await perform(AL("The local launch preview could not be restored.")) {
            try await store.restore()
            saved = nil
            draft = nil
            savedPreviewUnreadable = false
            feedback = AL("Aurora’s default preview was restored.")
        }
    }

    func saveToPhotos() async {
        guard let visible else { return }
        await perform(AL("The launch preview could not be saved to Photos.")) {
            var authorization = PHPhotoLibrary.authorizationStatus(for: .addOnly)
            if authorization == .notDetermined { authorization = await PHPhotoLibrary.requestAuthorization(for: .addOnly) }
            guard authorization == .authorized || authorization == .limited else {
                throw CustomizationFailure("Allow LilaShift to add photos in Settings, then try again.")
            }
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                let options = PHAssetResourceCreationOptions()
                options.originalFilename = "Aurora-launch-preview.png"
                request.addResource(with: .photo, data: visible, options: options)
            }
            feedback = AL("Launch preview saved to Photos.")
        }
    }

    private func perform(_ failure: String, operation: () async throws -> Void) async {
        guard !busy else { return }
        busy = true
        feedback = nil
        failed = false
        defer { busy = false }
        do {
            try await operation()
        } catch is CancellationError {
            return
        } catch let error as LaunchArtworkError {
            failed = true
            feedback = error.errorDescription
        } catch let error as CustomizationFailure {
            failed = true
            feedback = error.errorDescription
        } catch {
            failed = true
            feedback = failure
        }
    }
}

struct LaunchArtworkView: View {
    @StateObject private var model = LaunchArtworkModel()
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var image: UIImage?
    @State private var asksRestore = false

    var body: some View {
        ScrollView {
            VStack(spacing: LilaSpacing.medium) {
                LilaGlassCard(tint: LilaColors.brand) {
                    VStack(alignment: .leading, spacing: LilaSpacing.small) {
                        Label(AL("System launch screen unavailable"), systemImage: "lock.shield")
                            .font(.headline)
                            .accessibilityIdentifier("aurora-launch-system-unavailable")
                        Text(AL("iOS does not allow Aurora to read or change another app’s launch screen."))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                LilaGlassCard {
                    VStack(spacing: LilaSpacing.medium) {
                        Text(AL("Local launch preview")).font(.headline)
                        preview
                        Text(AL("This preview is stored in Aurora and does not change any app’s launch screen."))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if model.busy {
                            ProgressView().accessibilityLabel(L("Reading…"))
                        }
                        if let feedback = model.feedback {
                            Label(feedback, systemImage: model.failed ? "exclamationmark.circle" : "checkmark.circle")
                                .font(.footnote)
                                .foregroundStyle(model.failed ? Color.orange : Color.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .accessibilityAddTraits(.updatesFrequently)
                        }
                    }
                }
                actions
            }
            .padding(LilaSpacing.large)
        }
        .background(LilaAuroraBackground())
        .navigationTitle(L("App Launch Images"))
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.load() }
        .task(id: model.visible) {
            let data = model.visible
            let decoded = await Task.detached(priority: .userInitiated) {
                data.flatMap { UIImage(data: $0) }
            }.value
            guard !Task.isCancelled else { return }
            image = decoded
        }
        .onChange(of: selectedPhoto) { _, item in
            guard let item else { return }
            selectedPhoto = nil
            Task { await model.choose(item) }
        }
        .confirmationDialog(AL("Restore Aurora’s default preview?"), isPresented: $asksRestore, titleVisibility: .visible) {
            Button(AL("Restore Local Preview"), role: .destructive) { Task { await model.restore() } }
        }
    }

    private var preview: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
            } else {
                Image(GestaltBrand.markAsset)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 54, height: 54)
                    .clipShape(RoundedRectangle(cornerRadius: 13))
            }
        }
        .frame(width: 144, height: 312)
        .background(Color.lilaOpaqueSurface, in: .rect(cornerRadius: 19))
        .clipShape(.rect(cornerRadius: 19))
        .accessibilityLabel(AL("Local launch preview"))
    }

    private var actions: some View {
        LilaGlassCard {
            VStack(alignment: .leading, spacing: LilaSpacing.medium) {
                PhotosPicker(selection: $selectedPhoto, matching: .images, preferredItemEncoding: .compatible) {
                    Label(L("Choose Photo"), systemImage: "photo")
                }
                Button { Task { await model.apply() } } label: {
                    Label(AL("Apply Local Preview"), systemImage: "checkmark")
                }
                .disabled(model.draft == nil)
                .accessibilityIdentifier("aurora-launch-apply-local")
                Button { Task { await model.saveToPhotos() } } label: {
                    Label(AL("Save Preview to Photos"), systemImage: "square.and.arrow.down")
                }
                .disabled(model.visible == nil)
                if model.draft != nil {
                    Button(L("Discard Changes"), role: .destructive) { model.discard() }
                }
                Button { asksRestore = true } label: {
                    Label(AL("Restore Local Preview"), systemImage: "arrow.uturn.backward")
                }
                .disabled(model.saved == nil && !model.savedPreviewUnreadable)
                NavigationLink {
                    List {
                        AppAppearancePreviewView(app: .init(id: Bundle.main.bundleIdentifier ?? "com.fafa.lilashift.aurora",
                                                            name: GestaltBrand.displayName))
                    }
                    .scrollContentBackground(.hidden)
                    .background(LilaAuroraBackground())
                    .navigationTitle(AL("App Appearance Preview"))
                    .navigationBarTitleDisplayMode(.inline)
                } label: {
                    Label(AL("App Appearance Preview"), systemImage: "app.badge")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .disabled(model.busy)
    }
}
