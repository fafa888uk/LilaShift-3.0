// SPDX-License-Identifier: GPL-3.0-only
//
//  KernelUndoJournal.swift
//  LilaShift
//
//  The undo journal for the experimental kernel channel. Every
//  write the channel makes is recorded here BEFORE it is applied
//  (the original value first, then the write), and every rollback
//  walks the journal in reverse order, reporting each entry's
//  outcome individually — a failed restore is surfaced, never
//  silently dropped.
//
//  The journal is session-scoped memory only. It is never written
//  to disk: the changes it tracks die with the session, with the
//  process, or with a reboot, and a journal that outlived its
//  session would describe memory that no longer exists.
//

import Foundation

struct KernelJournalEntry: Equatable, Sendable, Identifiable {
    enum Payload: Equatable, Sendable {
        /// One wake-animation settings object in SpringBoard whose
        /// backlight fade duration was zeroed.
        case backlightFade(settingsObject: UInt64)
    }

    let id: UUID
    let payload: Payload
    /// The exact value read before the write.
    let originalBits: UInt64
    /// The value the channel wrote.
    let appliedBits: UInt64
    /// Set once the original has been written back and verified.
    var restored: Bool

    var label: String {
        switch payload {
        case .backlightFade(let object):
            return "backlight fade (settings 0x\(String(object, radix: 16)))"
        }
    }
}

struct KernelRollbackOutcome: Equatable, Sendable {
    let entryID: UUID
    let label: String
    let restored: Bool
    let detail: String
}

final class KernelUndoJournal: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [KernelJournalEntry] = []

    var entries: [KernelJournalEntry] {
        lock.lock(); defer { lock.unlock() }
        return storage
    }

    var pendingCount: Int {
        entries.filter { !$0.restored }.count
    }

    func record(payload: KernelJournalEntry.Payload,
                originalBits: UInt64, appliedBits: UInt64) {
        lock.lock(); defer { lock.unlock() }
        storage.append(KernelJournalEntry(
            id: UUID(), payload: payload, originalBits: originalBits,
            appliedBits: appliedBits, restored: false))
    }

    func markRestored(entryID: UUID) {
        lock.lock(); defer { lock.unlock() }
        if let index = storage.firstIndex(where: { $0.id == entryID }) {
            storage[index].restored = true
        }
    }

    /// Removes restored entries once the session that owned them
    /// has fully closed; pending entries are kept so a failed
    /// rollback stays visible instead of being swept away.
    func pruneRestored() {
        lock.lock(); defer { lock.unlock() }
        storage.removeAll { $0.restored }
    }
}
