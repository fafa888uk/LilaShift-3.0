// SPDX-License-Identifier: GPL-3.0-only
//
//  JunkCleanStore.swift
//  照片垃圾清理的状态层：权限、扫描结果与用户勾选。
//
//  The store holds scan results and the user's hand-made
//  selection only. It never deletes on its own: `deleteSelected`
//  is invoked from the page's confirmation dialog, after the
//  user selected items and confirmed a second time, and it
//  forwards exactly that selection to the engine's single
//  delete path. After a successful delete the scan is re-run
//  so the page shows what actually remains.

import Foundation
import Photos

@MainActor
final class JunkCleanStore: ObservableObject {
    @Published private(set) var authorization: PHAuthorizationStatus =
        JunkCleanEngine.authorizationStatus()
    @Published private(set) var groups: [JunkCleanGroup] = []
    @Published private(set) var hasScanned = false
    @Published private(set) var isScanning = false
    @Published private(set) var isDeleting = false
    @Published var message: String?
    /// Hand-picked asset local identifiers. Selection is the
    /// only way an item can reach the delete path.
    @Published private(set) var selection: Set<String> = []

    var canScan: Bool {
        authorization == .authorized || authorization == .limited
    }

    var isLimited: Bool { authorization == .limited }

    var selectedItems: [JunkCleanItem] {
        groups.flatMap(\.items).filter { selection.contains($0.id) }
    }

    /// Bytes the selection is known to free: measured sizes
    /// only; unknown sizes are counted, never estimated.
    var selectedKnownBytes: Int64 {
        selectedItems.compactMap(\.fileSize).reduce(0, +)
    }
    var selectedUnknownCount: Int {
        selectedItems.filter { $0.fileSize == nil }.count
    }

    func groups(for category: JunkCleanCategory) -> [JunkCleanGroup] {
        groups.filter { $0.category == category }
    }

    func refreshAuthorization() {
        authorization = JunkCleanEngine.authorizationStatus()
    }

    func requestAuthorization() {
        Task {
            authorization = await JunkCleanEngine.requestAuthorization()
        }
    }

    func scan() {
        guard canScan, !isScanning else { return }
        isScanning = true
        message = nil
        Task.detached(priority: .userInitiated) {
            let scanned = JunkCleanEngine.scan()
            await MainActor.run {
                self.groups = scanned
                self.selection = []
                self.hasScanned = true
                self.isScanning = false
            }
        }
    }

    func toggle(_ item: JunkCleanItem) {
        if selection.contains(item.id) {
            selection.remove(item.id)
        } else {
            selection.insert(item.id)
        }
    }

    func isSelected(_ item: JunkCleanItem) -> Bool {
        selection.contains(item.id)
    }

    /// Deletes exactly the current selection. Only reachable
    /// from the page's second-confirmation dialog.
    func deleteSelected() {
        let identifiers = Array(selection)
        guard !identifiers.isEmpty, !isDeleting else { return }
        isDeleting = true
        JunkCleanEngine.delete(identifiers: identifiers) { [weak self] success, reason in
            Task { @MainActor in
                guard let self else { return }
                self.isDeleting = false
                if success {
                    self.message = String(format: L("Deleted %d item(s)."), identifiers.count)
                    self.selection = []
                    self.scan()
                } else {
                    self.message = String(format: L("Delete failed: %@"),
                                          reason ?? L("The selected photos could not be found."))
                }
            }
        }
    }
}
