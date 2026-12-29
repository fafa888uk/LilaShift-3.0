// SPDX-License-Identifier: GPL-3.0-only
// The "Open As…" hub for one W6 file row: every viewer and
// editor in this line hangs off this menu, so a file row always
// offers the same entry point and each viewer registers in one
// place. Viewers that cannot handle the file are not listed.
import SwiftUI

struct W6FileViewerHubView: View {
    let entry: W6FileEntry

    private var url: URL { entry.url }

    static let textExtensions: Set<String> = [
        "txt", "md", "swift", "c", "h", "m", "mm", "cpp", "hpp", "js", "ts",
        "json", "py", "rb", "sh", "xml", "html", "css", "log", "conf", "ini",
        "toml", "yaml", "yml", "csv",
    ]

    var body: some View {
        List {
            Section {
                NavigationLink {
                    W6FileInfoView(url: url)
                } label: {
                    Label(L("Get Info"), systemImage: "info.circle")
                }
                NavigationLink {
                    W6PermissionEditorView(url: url)
                } label: {
                    Label(L("Permissions"), systemImage: "lock.shield")
                }
                if !entry.isDirectory {
                    NavigationLink {
                        W6HexEditorView(url: url)
                    } label: {
                        Label(L("Hex Editor"), systemImage: "number.square")
                    }
                }
                if Self.textExtensions.contains(entry.url.pathExtension.lowercased()) || entry.url.pathExtension.isEmpty {
                    NavigationLink {
                        W6TextEditorView(url: url)
                    } label: {
                        Label(L("Text Editor"), systemImage: "doc.plaintext")
                    }
                }
                if ["db", "sqlite", "sqlite3"].contains(entry.url.pathExtension.lowercased()) {
                    NavigationLink {
                        W6SQLiteBrowserView(url: url)
                    } label: {
                        Label(L("SQLite Browser"), systemImage: "tablecells")
                    }
                }
                if entry.url.pathExtension.lowercased() == "plist" {
                    NavigationLink {
                        W6PlistEditorView(url: url)
                    } label: {
                        Label(L("Plist Editor"), systemImage: "list.bullet.indent")
                    }
                }
            }
        }
        .navigationTitle(entry.name)
    }
}
