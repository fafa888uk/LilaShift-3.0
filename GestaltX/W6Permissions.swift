// SPDX-License-Identifier: GPL-3.0-only
// W-04 / W-05: permission self-lock diagnosis and repair, plus
// the general chmod editor (audit item 2-39).
//
// Some apps strip the read permission from their own files. The
// old browser reported a generic open failure, which reads as
// "needs root". W-04 instead stats the file, works out which
// permission class this process falls into (owner / group /
// other) and names the exact bit that is missing. W-05 offers
// the fix in one tap: the original mode is written to the
// operation log first, then chmod runs, then the mode is read
// back with lstat and compared — a change that does not read
// back is reported as failed, never as done.
import Foundation
import SwiftUI

// MARK: - Diagnosis (W-04)

enum W6AccessKind: String, Sendable {
    case read, write, execute
}

struct W6PermissionDiagnosis: Equatable, Sendable {
    /// The class this process is judged by for this file.
    let appliedClass: String
    /// Human-readable lines naming each missing bit and the
    /// octal value that would grant it.
    let missing: [String]
    /// The mode with exactly the missing bits added — the W-05
    /// one-tap fix.
    let suggestedMode: Int
    let currentMode: Int

    var isAccessible: Bool { missing.isEmpty }

    static func diagnose(path: String, access: W6AccessKind) -> W6PermissionDiagnosis? {
        var info = stat()
        guard lstat(path, &info) == 0 else { return nil }
        let mode = Int(info.st_mode & 0o777)
        let euid = geteuid()
        let egid = getegid()
        let appliedClass: String
        let classBits: Int
        let classShift: Int
        if euid == info.st_uid {
            appliedClass = L("Owner"); classShift = 6
        } else if egid == info.st_gid {
            appliedClass = L("Group"); classShift = 3
        } else {
            appliedClass = L("Other"); classShift = 0
        }
        classBits = (mode >> classShift) & 0o7
        let wanted: [(bit: Int, name: String, octal: Int)]
        switch access {
        case .read: wanted = [(0o4, L("Read"), 0o4 << classShift)]
        case .write: wanted = [(0o2, L("Write"), 0o2 << classShift)]
        case .execute: wanted = [(0o1, L("Execute"), 0o1 << classShift)]
        }
        var missing: [String] = []
        var suggested = mode
        for item in wanted where (classBits & item.bit) == 0 {
            missing.append(String(format: L("%@ %@ permission is missing — add bit %@."),
                                  appliedClass, item.name,
                                  String(format: "0%o", item.octal)))
            suggested |= item.octal
        }
        return W6PermissionDiagnosis(
            appliedClass: appliedClass, missing: missing,
            suggestedMode: suggested, currentMode: mode)
    }
}

/// A real open attempt, so the diagnosis is grounded in the
/// actual failure (errno) and not only in the mode bits.
enum W6FileAccessProbe {
    struct Result: Equatable, Sendable {
        let readable: Bool
        let writable: Bool
        let readErrno: Int32
    }

    static func probe(path: String) -> Result {
        let readFD = open(path, O_RDONLY)
        let readErrno = readFD < 0 ? errno : 0
        if readFD >= 0 { close(readFD) }
        let writeFD = open(path, O_WRONLY | O_APPEND)
        if writeFD >= 0 { close(writeFD) }
        return Result(readable: readFD >= 0, writable: writeFD >= 0, readErrno: readErrno)
    }
}

// MARK: - chmod engine (W-05)

enum W6PermissionEditor {
    enum Failure: LocalizedError {
        case statFailed(Int32)
        case chmodFailed(Int32)
        case readbackMismatch(expected: Int, actual: Int)

        var errorDescription: String? {
            switch self {
            case .statFailed(let code), .chmodFailed(let code):
                return String(format: L("(%@ failed: errno %d — %@)"),
                              "chmod", code, String(cString: strerror(code)))
            case .readbackMismatch(let expected, let actual):
                return String(format: L("The permissions read back as %@ instead of %@, so the change did not take effect."),
                              String(format: "0%o", actual), String(format: "0%o", expected))
            }
        }
    }

    /// Record the original mode in the operation log, chmod,
    /// then verify by lstat read-back.
    static func apply(path: String, newMode: Int) throws {
        var info = stat()
        guard lstat(path, &info) == 0 else { throw Failure.statFailed(errno) }
        let original = Int(info.st_mode & 0o7777)
        W6OperationLog.record(
            action: "chmod", path: path,
            detail: String(format: "original 0%o -> requested 0%o", original, newMode))
        guard chmod(path, mode_t(newMode)) == 0 else { throw Failure.chmodFailed(errno) }
        var after = stat()
        guard lstat(path, &after) == 0 else { throw Failure.statFailed(errno) }
        let readback = Int(after.st_mode & 0o7777)
        guard readback == newMode else {
            throw Failure.readbackMismatch(expected: newMode, actual: readback)
        }
        W6OperationLog.record(
            action: "chmod-verified", path: path,
            detail: String(format: "mode now 0%o", readback))
    }
}

// MARK: - Editor view (2-39)

struct W6PermissionEditorView: View {
    let url: URL

    @State private var mode: Int = 0
    @State private var octalText: String = ""
    @State private var probe: W6FileAccessProbe.Result?
    @State private var diagnosis: W6PermissionDiagnosis?
    @State private var status: String?
    @State private var failure: String?

    private let classes: [(label: String, shift: Int)] = [
        (L("Owner"), 6), (L("Group"), 3), (L("Other"), 0),
    ]
    private let bits: [(label: String, bit: Int)] = [
        (L("Read"), 0o4), (L("Write"), 0o2), (L("Execute"), 0o1),
    ]

    var body: some View {
        List {
            if let probe, !probe.readable {
                Section {
                    Label(L("This file cannot be opened for reading."), systemImage: "lock.fill")
                    if let diagnosis {
                        ForEach(diagnosis.missing, id: \.self) { line in
                            Text(line)
                        }
                        Button(L("Fix Permissions in One Tap")) { applyFix(diagnosis.suggestedMode) }
                    }
                } header: {
                    Text(L("Diagnosis"))
                }
            } else if probe != nil {
                Section {
                    Label(L("This file can be read."), systemImage: "checkmark.circle")
                }
            }
            Section {
                ForEach(classes, id: \.shift) { entry in
                    HStack {
                        Text(entry.label)
                        Spacer()
                        ForEach(bits, id: \.bit) { bit in
                            Toggle(bit.label, isOn: binding(shift: entry.shift, bit: bit.bit))
                                .labelsHidden()
                            Text(bit.label).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                HStack {
                    Text(L("Octal"))
                    Spacer()
                    TextField("0644", text: $octalText)
                        .multilineTextAlignment(.trailing)
                        .autocorrectionDisabled()
                        .onSubmit { commitOctal() }
                    Button(L("Apply")) { commitOctal() }
                }
                Button(L("Apply Permissions")) { applyFix(mode) }
            } header: {
                Text(L("Permissions"))
            } footer: {
                Text(L("The original permissions are recorded in the operation log before every change, and the result is verified by reading the file back."))
            }
            if let status {
                Section { Text(status).foregroundStyle(.secondary) }
            }
            if let failure {
                Section { Text(failure).foregroundStyle(.red) }
            }
        }
        .navigationTitle(L("Permissions"))
        .task { reload() }
    }

    private func binding(shift: Int, bit: Int) -> Binding<Bool> {
        Binding(
            get: { (mode >> shift) & bit != 0 },
            set: { on in
                if on { mode |= (bit << shift) } else { mode &= ~(bit << shift) }
                octalText = String(format: "0%o", mode)
            })
    }

    private func commitOctal() {
        let text = octalText.trimmingCharacters(in: .whitespaces)
        guard let value = Int(text, radix: 8), (0...0o7777).contains(value) else {
            failure = L("Enter an octal value between 0000 and 7777.")
            return
        }
        mode = value
        applyFix(value)
    }

    private func applyFix(_ newMode: Int) {
        do {
            try W6PermissionEditor.apply(path: url.path, newMode: newMode)
            status = String(format: L("Permissions are now %@."), String(format: "0%o", newMode))
            failure = nil
            reload()
        } catch {
            failure = error.localizedDescription
            status = nil
        }
    }

    private func reload() {
        var info = stat()
        if lstat(url.path, &info) == 0 {
            mode = Int(info.st_mode & 0o777)
            octalText = String(format: "0%o", mode)
        }
        probe = W6FileAccessProbe.probe(path: url.path)
        diagnosis = W6PermissionDiagnosis.diagnose(path: url.path, access: .read)
    }
}
