// SPDX-License-Identifier: GPL-3.0-only
// W-20f: Custom Inspectors — user JavaScript inspectors run
// against a file's content. Execution is sandboxed in a fresh
// JavaScriptCore context per run: the only inputs are the
// file's name, its byte length and its content (text when the
// file is valid UTF-8, base64 otherwise, capped at 1 MB), the
// context has no bridge to the app, and a watchdog caps a run
// at 2 seconds — a script that overruns is reported as timed
// out and its context is abandoned. Output is displayed as
// text; inspectors can never write.
import Foundation
import JavaScriptCore
import SwiftUI

struct W6InspectorScript: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var source: String
}

enum W6InspectorStore {
    private static let key = "w6.customInspectors"

    static func load() -> [W6InspectorScript] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let scripts = try? JSONDecoder().decode([W6InspectorScript].self, from: data)
        else { return [] }
        return scripts
    }

    static func save(_ scripts: [W6InspectorScript]) {
        if let data = try? JSONEncoder().encode(scripts) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}

enum W6InspectorRunner {
    static let timeLimit: TimeInterval = 2
    static let inputLimit = 1 << 20

    struct Outcome: Equatable {
        let text: String
        let timedOut: Bool
    }

    /// Run `script` against the file on a background queue and
    /// wait at most `timeLimit` seconds for it to finish.
    static func run(script: W6InspectorScript, fileURL: URL) -> Outcome {
        let semaphore = DispatchSemaphore(value: 0)
        var outcome = Outcome(text: "", timedOut: false)
        DispatchQueue.global(qos: .userInitiated).async {
            outcome = execute(script: script, fileURL: fileURL)
            semaphore.signal()
        }
        if semaphore.wait(timeout: .now() + timeLimit) == .timedOut {
            return Outcome(text: L("The script timed out after 2 seconds."), timedOut: true)
        }
        return outcome
    }

    private static func execute(script: W6InspectorScript, fileURL: URL) -> Outcome {
        guard let data = try? Data(contentsOf: fileURL) else {
            return Outcome(text: L("Could not read this item."), timedOut: false)
        }
        let capped = data.prefix(inputLimit)
        let context = JSContext()!
        var exception: String?
        context.exceptionHandler = { _, value in
            exception = value?.toString() ?? "error"
        }
        context.setObject(fileURL.lastPathComponent, forKeyedSubscript: "fileName" as NSString)
        context.setObject(data.count, forKeyedSubscript: "byteLength" as NSString)
        context.setObject(data.count > inputLimit, forKeyedSubscript: "truncated" as NSString)
        if let text = String(data: capped, encoding: .utf8) {
            context.setObject(text, forKeyedSubscript: "content" as NSString)
            context.setObject("", forKeyedSubscript: "contentBase64" as NSString)
        } else {
            context.setObject("", forKeyedSubscript: "content" as NSString)
            context.setObject(Data(capped).base64EncodedString(), forKeyedSubscript: "contentBase64" as NSString)
        }
        let value = context.evaluateScript(script.source)
        if let exception {
            return Outcome(text: exception, timedOut: false)
        }
        // An explicit `result` global wins; otherwise the
        // script's last expression value is the output.
        if let result = context.objectForKeyedSubscript("result"), !result.isUndefined, !result.isNull {
            return Outcome(text: result.toString() ?? "", timedOut: false)
        }
        if let value, !value.isUndefined, !value.isNull {
            return Outcome(text: value.toString() ?? "", timedOut: false)
        }
        return Outcome(text: "", timedOut: false)
    }
}

// MARK: - View

struct W6CustomInspectorsView: View {
    let url: URL

    @State private var scripts: [W6InspectorScript] = W6InspectorStore.load()
    @State private var editing: W6InspectorScript?
    @State private var output: String?
    @State private var running = false

    var body: some View {
        List {
            Section {
                Text(L("The script runs in a sandbox with a 2 second limit. It receives the file content read-only as content (text) or contentBase64, plus fileName and byteLength. Set result or end with an expression."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                ForEach(scripts) { script in
                    HStack {
                        Text(script.name)
                        Spacer()
                        Button(L("Run")) { run(script) }
                            .disabled(running)
                        Button(L("Edit")) { editing = script }
                    }
                }
                .onDelete { offsets in
                    scripts.remove(atOffsets: offsets)
                    W6InspectorStore.save(scripts)
                }
                Button(L("New Inspector")) {
                    editing = W6InspectorScript(name: "", source: "")
                }
            } header: {
                Text(L("Custom Inspectors"))
            }
            if let output {
                Section {
                    Text(output).font(.system(.caption, design: .monospaced()))
                        .textSelection(.enabled)
                } header: {
                    Text(L("Output"))
                }
            }
        }
        .navigationTitle(L("Custom Inspectors"))
        .sheet(item: $editing) { script in
            W6InspectorEditor(script: script) { saved in
                if let index = scripts.firstIndex(where: { $0.id == saved.id }) {
                    scripts[index] = saved
                } else {
                    scripts.append(saved)
                }
                W6InspectorStore.save(scripts)
            }
        }
    }

    private func run(_ script: W6InspectorScript) {
        running = true
        DispatchQueue.global(qos: .userInitiated).async {
            let outcome = W6InspectorRunner.run(script: script, fileURL: url)
            DispatchQueue.main.async {
                output = outcome.text
                running = false
            }
        }
    }
}

struct W6InspectorEditor: View {
    let script: W6InspectorScript
    let onSave: (W6InspectorScript) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var source: String

    init(script: W6InspectorScript, onSave: @escaping (W6InspectorScript) -> Void) {
        self.script = script
        self.onSave = onSave
        _name = State(initialValue: script.name)
        _source = State(initialValue: script.source)
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField(L("Name"), text: $name)
                TextEditor(text: $source)
                    .font(.system(.body, design: .monospaced))
                    .frame(minHeight: 200)
            }
            .navigationTitle(L("Script"))
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("Save")) {
                        var saved = script
                        saved.name = name.isEmpty ? L("Untitled") : name
                        saved.source = source
                        onSave(saved)
                        dismiss()
                    }
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("Cancel")) { dismiss() }
                }
            }
        }
    }
}
