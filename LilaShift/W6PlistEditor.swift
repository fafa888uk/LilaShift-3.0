// SPDX-License-Identifier: GPL-3.0-only
// W-20a: in-place plist editor for any plist file in the
// browser (audit 1-10). Keys can be added, deleted, renamed and
// reordered; values are edited by type. Saving keeps the
// original format (binary stays binary, XML stays XML) and the
// original inode: the file is backed up through the editor
// safety net first, overwritten in place, then re-read and
// re-parsed and compared against the model — a save that does
// not read back equal is reported as failed.
import Foundation
import SwiftUI
import Combine

// MARK: - Node model

struct W6PlistNode: Equatable, Identifiable {
    enum Kind: String, Equatable, CaseIterable {
        case dictionary, array, string, boolean, integer, real, date, data
    }

    var id = UUID()
    var kind: Kind
    var key: String = ""
    var stringValue: String = ""
    var boolValue: Bool = false
    var intValue: Int64 = 0
    var realValue: Double = 0
    var dateValue: Date = Date()
    var dataValue: Data = Data()
    var children: [W6PlistNode] = []

    var isContainer: Bool { kind == .dictionary || kind == .array }

    static func build(from value: Any) -> W6PlistNode {
        switch value {
        case let dict as [String: Any]:
            var node = W6PlistNode(kind: .dictionary)
            node.children = dict.keys.sorted().map { key in
                var child = build(from: dict[key]!)
                child.key = key
                return child
            }
            return node
        case let array as [Any]:
            var node = W6PlistNode(kind: .array)
            node.children = array.map { build(from: $0) }
            return node
        case let string as String:
            var node = W6PlistNode(kind: .string); node.stringValue = string; return node
        case let number as NSNumber:
            // CFBoolean bridges to NSNumber; the objC type
            // encoding is the only reliable discriminator.
            if String(cString: number.objCType) == "c" {
                var node = W6PlistNode(kind: .boolean); node.boolValue = number.boolValue; return node
            }
            if CFNumberIsFloatType(number) {
                var node = W6PlistNode(kind: .real); node.realValue = number.doubleValue; return node
            }
            var node = W6PlistNode(kind: .integer); node.intValue = number.int64Value; return node
        case let date as Date:
            var node = W6PlistNode(kind: .date); node.dateValue = date; return node
        case let data as Data:
            var node = W6PlistNode(kind: .data); node.dataValue = data; return node
        default:
            var node = W6PlistNode(kind: .string); node.stringValue = "\(value)"; return node
        }
    }

    func plistValue() -> Any {
        switch kind {
        case .dictionary:
            var dict: [String: Any] = [:]
            for child in children { dict[child.key] = child.plistValue() }
            return dict
        case .array:
            return children.map { $0.plistValue() }
        case .string: return stringValue
        case .boolean: return boolValue
        case .integer: return NSNumber(value: intValue)
        case .real: return NSNumber(value: realValue)
        case .date: return dateValue
        case .data: return dataValue
        }
    }
}

// MARK: - Document

final class W6PlistDocument: ObservableObject {
    enum Format: Equatable { case binary, xml }

    let url: URL
    private(set) var format: Format
    @Published var root: W6PlistNode

    init(url: URL) throws {
        self.url = url
        let data = try Data(contentsOf: url)
        self.format = data.starts(with: Array("bplist00".utf8)) ? .binary : .xml
        var plistFormat = PropertyListSerialization.PropertyListFormat.xml
        let object = try PropertyListSerialization.propertyList(from: data, options: [], format: &plistFormat)
        self.root = W6PlistNode.build(from: object)
    }

    func node(at path: [Int]) -> W6PlistNode {
        var current = root
        for index in path { current = current.children[index] }
        return current
    }

    func mutate(at path: [Int], _ change: (inout W6PlistNode) -> Void) {
        func walk(_ node: inout W6PlistNode, _ rest: ArraySlice<Int>) {
            guard let head = rest.first else { change(&node); return }
            walk(&node.children[head], rest.dropFirst())
        }
        walk(&root, path[...])
    }

    /// Backup first, serialize in the ORIGINAL format, write in
    /// place (inode preserved), then re-read + re-parse and
    /// compare against the model.
    func save() throws {
        _ = try W6EditorSafety.backup(url)
        let plistFormat: PropertyListSerialization.PropertyListFormat = format == .binary ? .binary : .xml
        let data = try PropertyListSerialization.data(
            fromPropertyList: root.plistValue(), format: plistFormat, options: 0)
        try W6EditorSafety.writeInPlace(url, data: data)
        let reread = try Data(contentsOf: url)
        let parsed = try PropertyListSerialization.propertyList(from: reread, options: [], format: nil)
        guard Self.plistEqual(parsed, root.plistValue()) else {
            throw W6PlistSaveError.readbackMismatch
        }
        W6OperationLog.record(action: "plist-save", path: url.path,
                              detail: "format \(format == .binary ? "binary" : "xml"), \(reread.count) bytes verified")
    }
}

extension W6PlistDocument {
    /// Deep equality for plist object graphs (dictionaries
    /// unordered, arrays ordered, scalars by value).
    static func plistEqual(_ a: Any, _ b: Any) -> Bool {
        switch (a, b) {
        case let (x as [String: Any], y as [String: Any]):
            return NSDictionary(dictionary: x).isEqual(NSDictionary(dictionary: y))
        case let (x as [Any], y as [Any]):
            return NSArray(array: x).isEqual(NSArray(array: y))
        case let (x as NSObject, y as NSObject):
            return x.isEqual(y)
        default:
            return false
        }
    }
}

enum W6PlistSaveError: LocalizedError {
    case readbackMismatch
    var errorDescription: String? {
        L("The saved file did not read back with the same content, so the save is reported as failed.")
    }
}

// MARK: - Editor view

struct W6PlistEditorView: View {
    let url: URL

    @StateObject private var holder: W6PlistDocumentHolder
    @State private var path: [Int] = []
    @State private var status: String?
    @State private var failure: String?

    init(url: URL) {
        self.url = url
        _holder = StateObject(wrappedValue: W6PlistDocumentHolder(url: url))
    }

    var body: some View {
        Group {
            if let document = holder.document {
                editor(document)
            } else if let error = holder.error {
                ContentUnavailableView(
                    L("Could not read this item."),
                    systemImage: "exclamationmark.triangle",
                    description: Text(error))
            } else {
                ProgressView(L("Loading…"))
            }
        }
        .navigationTitle(L("Plist Editor"))
    }

    @ViewBuilder
    private func editor(_ document: W6PlistDocument) -> some View {
        let node = document.node(at: path)
        List {
            if !path.isEmpty {
                Button(L("Back")) { path.removeLast() }
            }
            Section {
                Text(document.format == .binary ? L("Binary") : "XML")
                    .foregroundStyle(.secondary)
                Text(L("The original format and file are kept: saving writes in place after a backup."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if node.isContainer {
                Section {
                    ForEach(Array(node.children.enumerated()), id: \.element.id) { index, child in
                        childRow(document, node: child, index: index)
                    }
                    .onDelete { offsets in
                        document.mutate(at: path) { $0.children.remove(atOffsets: offsets) }
                    }
                    .onMove { source, destination in
                        document.mutate(at: path) { $0.children.move(fromOffsets: source, toOffset: destination) }
                    }
                    Menu(L("Add Item")) {
                        ForEach(W6PlistNode.Kind.allCases, id: \.self) { kind in
                            Button(kindLabel(kind)) { addItem(document, kind: kind) }
                        }
                    }
                } header: {
                    Text(node.kind == .dictionary ? L("Dictionary") : L("Array"))
                }
            } else {
                Section { scalarEditor(document, node: node) } header: { Text(L("Value")) }
            }
            if let status { Section { Text(status).foregroundStyle(.secondary) } }
            if let failure { Section { Text(failure).foregroundStyle(.red) } }
        }
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button(L("Save")) { save(document) }
            }
            ToolbarItem(placement: .navigationBarLeading) { EditButton() }
        }
    }

    @ViewBuilder
    private func childRow(_ document: W6PlistDocument, node child: W6PlistNode, index: Int) -> some View {
        let parent = document.node(at: path)
        HStack {
            if parent.kind == .dictionary {
                TextField(L("New Key"), text: Binding(
                    get: { child.key },
                    set: { newKey in
                        document.mutate(at: path) { $0.children[index].key = newKey }
                    }))
                .autocorrectionDisabled()
            }
            Spacer()
            if child.isContainer {
                Button(child.kind == .dictionary ? L("Dictionary") : L("Array")) {
                    path.append(index)
                }
            } else {
                Text(summary(of: child)).foregroundStyle(.secondary).lineLimit(1)
                Button(L("Edit")) { path.append(index) }
            }
        }
    }

    @ViewBuilder
    private func scalarEditor(_ document: W6PlistDocument, node: W6PlistNode) -> some View {
        switch node.kind {
        case .string:
            TextField(L("String"), text: binding(document, \.stringValue))
        case .boolean:
            Toggle(L("Boolean"), isOn: binding(document, \.boolValue))
        case .integer:
            TextField(L("Number"), value: binding(document, \.intValue), format: .number)
                .keyboardType(.numbersAndPunctuation)
        case .real:
            TextField(L("Number"), value: binding(document, \.realValue), format: .number)
                .keyboardType(.numbersAndPunctuation)
        case .date:
            DatePicker(L("Date"), selection: binding(document, \.dateValue))
        case .data:
            TextField(L("Data"), text: Binding(
                get: { node.dataValue.base64EncodedString() },
                set: { text in
                    document.mutate(at: path) { $0.dataValue = Data(base64Encoded: text) ?? Data() }
                }))
            .autocorrectionDisabled()
        case .dictionary, .array:
            EmptyView()
        }
    }

    private func binding<T>(_ document: W6PlistDocument, _ keyPath: WritableKeyPath<W6PlistNode, T>) -> Binding<T> {
        Binding(
            get: { document.node(at: path)[keyPath: keyPath] },
            set: { value in document.mutate(at: path) { $0[keyPath: keyPath] = value } })
    }

    private func addItem(_ document: W6PlistDocument, kind: W6PlistNode.Kind) {
        document.mutate(at: path) { parent in
            var child = W6PlistNode(kind: kind)
            if parent.kind == .dictionary {
                var name = L("New Key")
                var counter = 2
                let existing = Set(parent.children.map(\.key))
                while existing.contains(name) { name = "\(L("New Key")) \(counter)"; counter += 1 }
                child.key = name
            }
            parent.children.append(child)
        }
    }

    private func summary(of node: W6PlistNode) -> String {
        switch node.kind {
        case .string: return node.stringValue
        case .boolean: return node.boolValue ? L("True") : L("False")
        case .integer: return "\(node.intValue)"
        case .real: return "\(node.realValue)"
        case .date: return "\(node.dateValue)"
        case .data: return "\(node.dataValue.count) bytes"
        case .dictionary, .array: return ""
        }
    }

    private func kindLabel(_ kind: W6PlistNode.Kind) -> String {
        switch kind {
        case .dictionary: return L("Dictionary")
        case .array: return L("Array")
        case .string: return L("String")
        case .boolean: return L("Boolean")
        case .integer, .real: return L("Number")
        case .date: return L("Date")
        case .data: return L("Data")
        }
    }

    private func save(_ document: W6PlistDocument) {
        do {
            try document.save()
            status = L("Saved.")
            failure = nil
        } catch {
            failure = error.localizedDescription
            status = nil
        }
    }
}

final class W6PlistDocumentHolder: ObservableObject {
    @Published var document: W6PlistDocument?
    @Published var error: String?

    init(url: URL) {
        do { document = try W6PlistDocument(url: url) }
        catch { self.error = error.localizedDescription }
    }
}
