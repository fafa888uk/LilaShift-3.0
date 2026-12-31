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
                if W6ArchiveKind.of(url) != nil {
                    NavigationLink {
                        W6ArchiveExtractView(url: url)
                    } label: {
                        Label(L("Extract Archive"), systemImage: "archivebox")
                    }
                }
                if ["dylib", "a", "o", "so"].contains(entry.url.pathExtension.lowercased()) || entry.url.pathExtension.isEmpty {
                    NavigationLink {
                        W6MachOInfoView(url: url)
                    } label: {
                        Label(L("Mach-O Info"), systemImage: "cpu")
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
            Section {
                NavigationLink {
                    W6QuickLookView(url: url)
                } label: {
                    Label(L("Quick Look"), systemImage: "eye")
                }
                if !entry.isDirectory {
                    NavigationLink {
                        W6CustomInspectorsView(url: url)
                    } label: {
                        Label(L("Custom Inspectors"), systemImage: "chevron.left.forwardslash.chevron.right")
                    }
                }
                if W6MediaKind.of(url) == .image {
                    NavigationLink {
                        W6ImagePreviewView(url: url)
                    } label: {
                        Label(L("Image Preview"), systemImage: "photo")
                    }
                }
                if W6PhotoLibraryDelete.isDCIMMedia(url) {
                    NavigationLink {
                        W6PhotoDeleteView(url: url)
                    } label: {
                        Label(L("Delete Media"), systemImage: "trash")
                    }
                }
                if W6MediaKind.of(url) == .video || W6MediaKind.of(url) == .audio {
                    NavigationLink {
                        W6MediaPlayerView(url: url)
                    } label: {
                        Label(L("Media Player"), systemImage: "play.circle")
                    }
                }
            }
        }
        .navigationTitle(entry.name)
    }
}
