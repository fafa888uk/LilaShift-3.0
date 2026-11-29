// SPDX-License-Identifier: GPL-3.0-only
// MFi-v3 credential import UI for the Reloc port.
//
// Talks to the core store through the view model's instance:
// `RelocViewModel.credentialStore` (RLLocationCredentialStore).
// There is no store singleton: the one instance lives on the
// shared view model, and this view observes it, so the status
// shown here is always the live one.
//
// Conventions honoured (core file as landed):
//   - RLLocationCredentialStatus: notImported / importedValid /
//     importedInvalid(String) / missingFiles. The associated
//     value of importedInvalid is a LOCALIZATION KEY (for
//     example `reloc.credential.error.invalid`), never
//     credential content — it is rendered with L(), never
//     interpolated into another string.
//   - importCredential(certificateURL:identityURL:) throws
//   - clearCredentials()
//   - makeSigner() is consumed by the core session, not by UI.
//
// Red lines kept here, not in the core:
//   - No credential bytes ever enter code, logs, or this report.
//   - Files are picked by the user from their own MFi-v3
//     credentials and stored only in the app sandbox
//     (Documents/RelocMFi, per the port plan); nothing is
//     uploaded anywhere.
//   - Without imported credentials the UI says plainly that the
//     location cannot be changed — never a fake success.
import SwiftUI
import UniformTypeIdentifiers

struct RLCredentialImportView: View {
    @ObservedObject private var credentialStore: RLLocationCredentialStore
    @State private var certificateURL: URL?
    @State private var identityURL: URL?
    @State private var showCertificatePicker = false
    @State private var showIdentityPicker = false
    @State private var showClearConfirm = false
    @State private var notice: String?
    @State private var isImporting = false

    init(store: RLLocationCredentialStore) {
        self._credentialStore = ObservedObject(wrappedValue: store)
    }

    private var status: RLLocationCredentialStatus { credentialStore.status }

    private var certificateType: UTType {
        UTType(filenameExtension: "p7b") ?? .data
    }

    private var identityType: UTType {
        UTType(filenameExtension: "pk8") ?? .data
    }

    private var canImport: Bool {
        certificateURL != nil && identityURL != nil && !isImporting
    }

    private var hasStoredCredentials: Bool {
        // Deliberately not `status != .notImported` in the body:
        // kept as an explicit match so the view never depends on
        // the enum's Equatable conformance.
        if case .notImported = status { return false }
        return true
    }

    var body: some View {
        Form {
            Section {
                HStack(alignment: .top, spacing: 10) {
                    RLSettingsIconBadge(systemName: "key.fill", color: statusTint)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(statusTitle)
                            .font(.subheadline.weight(.semibold))
                        Text(statusDetail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 2)
            } header: {
                Text(L("reloc.credential.title"))
            } footer: {
                Text(L("reloc.credential.no_credential_hint"))
            }

            Section {
                fileRow(
                    title: L("reloc.credential.certificate"),
                    fileName: certificateURL?.lastPathComponent,
                    placeholder: L("reloc.credential.certificate_placeholder"),
                    systemImage: "doc.text.fill"
                ) { showCertificatePicker = true }

                fileRow(
                    title: L("reloc.credential.identity"),
                    fileName: identityURL?.lastPathComponent,
                    placeholder: L("reloc.credential.identity_placeholder"),
                    systemImage: "key.fill"
                ) { showIdentityPicker = true }

                Button {
                    importPickedCredentials()
                } label: {
                    HStack {
                        Label {
                            Text(L("reloc.credential.import"))
                                .foregroundStyle(.primary)
                        } icon: {
                            RLSettingsIconBadge(systemName: "square.and.arrow.down", color: RLTheme.emerald)
                        }
                        Spacer()
                        if isImporting {
                            ProgressView()
                        }
                    }
                }
                .disabled(!canImport)
            } header: {
                Text(L("reloc.credential.pick_header"))
            } footer: {
                Text(L("reloc.credential.pick_footer"))
            }

            if hasStoredCredentials {
                Section {
                    Button(role: .destructive) {
                        showClearConfirm = true
                    } label: {
                        Label(L("reloc.credential.clear"), systemImage: "trash")
                    }
                } footer: {
                    Text(L("reloc.credential.clear_footer"))
                }
            }

            if let notice {
                Section {
                    Text(notice)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle(L("reloc.credential.title"))
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(
            isPresented: $showCertificatePicker,
            allowedContentTypes: [certificateType],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let url = urls.first {
                certificateURL = url
                notice = nil
            }
        }
        .fileImporter(
            isPresented: $showIdentityPicker,
            allowedContentTypes: [identityType],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let url = urls.first {
                identityURL = url
                notice = nil
            }
        }
        .alert(
            L("reloc.credential.clear_title"),
            isPresented: $showClearConfirm
        ) {
            Button(L("reloc.common.cancel"), role: .cancel) {}
            Button(L("reloc.credential.clear"), role: .destructive) {
                credentialStore.clearCredentials()
                certificateURL = nil
                identityURL = nil
                notice = L("reloc.credential.cleared")
            }
        } message: {
            Text(L("reloc.credential.clear_message"))
        }
    }

    private func fileRow(
        title: String,
        fileName: String?,
        placeholder: String,
        systemImage: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .foregroundStyle(.primary)
                        Text(fileName ?? placeholder)
                            .font(.caption)
                            .foregroundStyle(fileName == nil ? .tertiary : .secondary)
                            .lineLimit(1)
                    }
                } icon: {
                    RLSettingsIconBadge(systemName: systemImage, color: RLTheme.accent)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private func importPickedCredentials() {
        guard let certificateURL, let identityURL else { return }
        isImporting = true
        defer { isImporting = false }
        let certAccess = certificateURL.startAccessingSecurityScopedResource()
        defer { if certAccess { certificateURL.stopAccessingSecurityScopedResource() } }
        let idAccess = identityURL.startAccessingSecurityScopedResource()
        defer { if idAccess { identityURL.stopAccessingSecurityScopedResource() } }
        do {
            try credentialStore.importCredential(
                certificateURL: certificateURL,
                identityURL: identityURL
            )
            switch credentialStore.status {
            case .importedValid:
                notice = L("reloc.credential.imported_ok")
            case .importedInvalid(let reasonKey):
                // The associated value IS a localization key.
                notice = L(reasonKey)
            case .missingFiles:
                notice = L("reloc.credential.missing_files_notice")
            case .notImported:
                notice = L("reloc.credential.import_failed_notice")
            }
        } catch {
            notice = String(format: L("reloc.credential.import_error_notice"), error.localizedDescription)
        }
    }

    private var statusTint: Color {
        switch status {
        case .importedValid: return RLTheme.emerald
        case .importedInvalid: return RLTheme.crimson
        case .missingFiles: return RLTheme.amber
        case .notImported: return RLTheme.accent
        }
    }

    private var statusTitle: String {
        switch status {
        case .notImported: return L("reloc.credential.status_not_imported")
        case .importedValid: return L("reloc.credential.status_valid")
        case .importedInvalid: return L("reloc.credential.status_invalid")
        case .missingFiles: return L("reloc.credential.status_missing")
        }
    }

    private var statusDetail: String {
        // The store owns the one status sentence (its
        // statusMessageKey); the importedInvalid case already
        // resolves to its reason key there. The titles above
        // are this view's own short labels.
        L(credentialStore.statusMessageKey)
    }
}
