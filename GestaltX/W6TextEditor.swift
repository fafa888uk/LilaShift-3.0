// SPDX-License-Identifier: GPL-3.0-only
// W-20d (audit 1-8): text viewer/editor for any file in the
// browser. View mode shows line numbers and a coarse syntax
// highlight picked by file extension (Swift / C-family / Python
// / JSON / shell / markup keyword colouring, comments and
// strings). Edit mode is a plain editor; saving goes through
// the safety net — backup first, in-place write, read-back
// comparison. Files over the cap stay read-only rather than
// being silently truncated.
import Foundation
import SwiftUI
import Combine
import UIKit

enum W6TextLanguage: String, Equatable {
    case swift, cLike, python, json, shell, markup, plain

    static func forExtension(_ ext: String) -> W6TextLanguage {
        switch ext.lowercased() {
        case "swift": return .swift
        case "c", "h", "m", "mm", "cpp", "hpp", "cc", "js", "ts", "java", "kt", "cs", "go", "rs":
            return .cLike
        case "py", "rb": return .python
        case "json": return .json
        case "sh", "bash", "zsh": return .shell
        case "xml", "html", "plist", "storyboard", "xib": return .markup
        default: return .plain
        }
    }

    var keywords: [String] {
        switch self {
        case .swift:
            return ["func", "var", "let", "if", "else", "guard", "return", "struct", "class", "enum",
                    "import", "for", "while", "switch", "case", "default", "break", "continue",
                    "private", "public", "internal", "static", "final", "extension", "protocol",
                    "throws", "throw", "try", "catch", "do", "in", "where", "some", "any", "actor",
                    "async", "await", "true", "false", "nil", "self", "super", "init", "deinit", "typealias"]
        case .cLike:
            return ["function", "var", "let", "const", "if", "else", "return", "for", "while", "switch",
                    "case", "default", "break", "continue", "class", "struct", "enum", "void", "int",
                    "float", "double", "char", "bool", "static", "public", "private", "new", "delete",
                    "true", "false", "null", "nullptr", "this", "import", "from", "export", "async", "await"]
        case .python:
            return ["def", "class", "if", "elif", "else", "for", "while", "return", "import", "from",
                    "as", "with", "try", "except", "finally", "raise", "pass", "break", "continue",
                    "lambda", "yield", "True", "False", "None", "and", "or", "not", "in", "is"]
        case .shell:
            return ["if", "then", "else", "elif", "fi", "for", "while", "do", "done", "case", "esac",
                    "function", "return", "export", "local", "echo", "exit", "in"]
        case .json, .markup, .plain:
            return []
        }
    }

    var lineComment: String? {
        switch self {
        case .swift, .cLike, .json: return "//"
        case .python, .shell: return "#"
        case .markup, .plain: return nil
        }
    }
}

/// Coarse single-pass highlighter: comments and string literals
/// first (they win), then whole-word keywords, then numbers.
enum W6SyntaxHighlighter {
    static func highlight(line: String, language: W6TextLanguage) -> AttributedString {
        let attributed = NSMutableAttributedString(string: line)
        let nsLine = line as NSString
        let full = NSRange(location: 0, length: nsLine.length)

        func paint(_ range: NSRange, _ color: UIColor) {
            guard range.location != NSNotFound, range.length > 0,
                  range.location + range.length <= nsLine.length else { return }
            attributed.addAttribute(.foregroundColor, value: color, range: range)
        }

        // String literals.
        if let regex = try? NSRegularExpression(pattern: "\"(?:\\\\.|[^\"\\\\])*\"|'(?:\\\\.|[^'\\\\])*'") {
            for match in regex.matches(in: line, range: full) {
                paint(match.range, .systemRed)
            }
        }
        // Keywords (whole word).
        if !language.keywords.isEmpty {
            let pattern = "\\b(?:" + language.keywords.joined(separator: "|") + ")\\b"
            if let regex = try? NSRegularExpression(pattern: pattern) {
                for match in regex.matches(in: line, range: full) {
                    paint(match.range, .systemPurple)
                }
            }
        }
        // Numbers.
        if let regex = try? NSRegularExpression(pattern: "\\b\\d+(?:\\.\\d+)?\\b") {
            for match in regex.matches(in: line, range: full) {
                paint(match.range, .systemBlue)
            }
        }
        // Line comment wins over everything before it on the line.
        if let marker = language.lineComment, let range = line.range(of: marker) {
            let nsRange = NSRange(range, in: line)
            paint(NSRange(location: nsRange.location, length: nsLine.length - nsRange.location), .systemGray)
        }
        return AttributedString(attributed)
    }
}

// MARK: - Document

final class W6TextDocument: ObservableObject {
    static let editLimit = 4 * 1024 * 1024

    let url: URL
    let language: W6TextLanguage
    let usedLatin1: Bool
    let readOnly: Bool
    @Published var text: String

    init(url: URL) throws {
        self.url = url
        self.language = W6TextLanguage.forExtension(url.pathExtension)
        let data = try Data(contentsOf: url)
        if let utf8 = String(data: data, encoding: .utf8) {
            self.text = utf8
            self.usedLatin1 = false
        } else {
            self.text = String(data: data, encoding: .isoLatin1) ?? ""
            self.usedLatin1 = true
        }
        self.readOnly = data.count > Self.editLimit || usedLatin1
    }

    var lines: [String] { text.components(separatedBy: "\n") }

    /// Backup, write in place, read back and compare exactly.
    func save() throws {
        guard !readOnly else { throw W6TextSaveError.readOnly }
        _ = try W6EditorSafety.backup(url)
        let data = Data(text.utf8)
        try W6EditorSafety.writeInPlace(url, data: data)
        let reread = try Data(contentsOf: url)
        guard reread == data else { throw W6TextSaveError.readbackMismatch }
        W6OperationLog.record(action: "text-save", path: url.path, detail: "\(data.count) bytes verified")
    }
}

enum W6TextSaveError: LocalizedError {
    case readOnly
    case readbackMismatch
    var errorDescription: String? {
        switch self {
        case .readOnly:
            return L("This file is read-only in the text editor (too large or not UTF-8).")
        case .readbackMismatch:
            return L("The saved file did not read back with the same content, so the save is reported as failed.")
        }
    }
}

// MARK: - View

struct W6TextEditorView: View {
    let url: URL

    @StateObject private var holder: W6TextDocumentHolder
    @State private var editing = false
    @State private var status: String?
    @State private var failure: String?

    init(url: URL) {
        self.url = url
        _holder = StateObject(wrappedValue: W6TextDocumentHolder(url: url))
    }

    var body: some View {
        Group {
            if let document = holder.document {
                VStack(spacing: 0) {
                    if document.usedLatin1 {
                        Text(L("Not valid UTF-8; shown as Latin-1."))
                            .font(.caption).foregroundStyle(.orange)
                            .padding(6)
                    }
                    if editing {
                        TextEditor(text: Binding(
                            get: { document.text },
                            set: { document.text = $0 }))
                        .font(.system(.body, design: .monospaced))
                    } else {
                        ScrollView([.vertical, .horizontal]) {
                            LazyVStack(alignment: .leading, spacing: 1) {
                                ForEach(Array(document.lines.enumerated()), id: \.offset) { index, line in
                                    HStack(alignment: .top, spacing: 8) {
                                        Text("\(index + 1)")
                                            .font(.caption.monospaced())
                                            .foregroundStyle(.secondary)
                                            .frame(width: 36, alignment: .trailing)
                                        Text(W6SyntaxHighlighter.highlight(line: line, language: document.language))
                                            .font(.system(.caption, design: .monospaced))
                                    }
                                }
                            }
                            .padding(8)
                        }
                    }
                    if let status { Text(status).font(.caption).foregroundStyle(.secondary).padding(4) }
                    if let failure { Text(failure).font(.caption).foregroundStyle(.red).padding(4) }
                }
                .toolbar {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        HStack {
                            Button(editing ? L("Done") : L("Edit")) { editing.toggle() }
                                .disabled(document.readOnly)
                            if editing {
                                Button(L("Save")) { save(document) }
                            }
                        }
                    }
                }
            } else if let error = holder.error {
                ContentUnavailableView(
                    L("Could not read this item."),
                    systemImage: "exclamationmark.triangle",
                    description: Text(error))
            } else {
                ProgressView(L("Loading…"))
            }
        }
        .navigationTitle(L("Text Editor"))
    }

    private func save(_ document: W6TextDocument) {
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

final class W6TextDocumentHolder: ObservableObject {
    @Published var document: W6TextDocument?
    @Published var error: String?

    init(url: URL) {
        do { document = try W6TextDocument(url: url) }
        catch { self.error = error.localizedDescription }
    }
}
