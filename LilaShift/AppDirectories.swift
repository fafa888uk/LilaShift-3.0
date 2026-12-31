// SPDX-License-Identifier: GPL-3.0-only
// App-owned storage locations (Stage 3).
//
// One place for the Application Support paths the models build
// inline with FileManager today (CustomizationModel,
// LaunchArtworkCatalogModel, LaunchArtworkModel). The paths are
// byte-identical to the inline ones they replace; the views and
// models are wired to these in the commit-5 move-out, and this file
// exists now so its locations are tested before that move.
import Foundation

enum AppDirectories {
    /// The app's Application Support directory.
    static var applicationSupport: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    }

    /// Customization packs (wallpapers, dialer skins).
    static var customizationStorage: URL {
        applicationSupport.appendingPathComponent("GestaltX/Customization", isDirectory: true)
    }

    /// Launch artwork (per-app launch images and their backups).
    static var launchImagesStorage: URL {
        applicationSupport.appendingPathComponent("GestaltX/LaunchImages", isDirectory: true)
    }

    /// The launch artwork catalog (scan results and ordering).
    static var launchImagesCatalogStorage: URL {
        applicationSupport.appendingPathComponent("GestaltX/LaunchImages/Catalog", isDirectory: true)
    }

    /// App-appearance drafts (per-app icon / wallpaper drafts).
    static var appAppearanceDraftsStorage: URL {
        applicationSupport.appendingPathComponent("GestaltX/AppAppearance/Drafts", isDirectory: true)
    }

    /// App archives (Stage 7): sandbox-compliant ZIP archives of
    /// this app's own data, plus their pre-restore archives.
    static var appArchivesStorage: URL {
        applicationSupport.appendingPathComponent("GestaltX/AppArchives", isDirectory: true)
    }

    /// Personal wallpaper library (Stage 8): the user's own images,
    /// one folder per entry under this root.
    static var wallpaperLibraryStorage: URL {
        applicationSupport.appendingPathComponent("GestaltX/WallpaperLibrary", isDirectory: true)
    }

    /// App Audio Library (Stage 13): per-app notification-sound
    /// backups and named overrides, following the launch-images
    /// storage pattern. Kept separate from the launch-images root
    /// because the audio store writes sibling `.bak` files next to
    /// the replaced sounds, not into this root.
    static var audioStorage: URL {
        applicationSupport.appendingPathComponent("GestaltX/Audio", isDirectory: true)
    }

    /// The App Audio Library catalog (scan results and ordering).
    static var audioCatalogStorage: URL {
        applicationSupport.appendingPathComponent("GestaltX/NotificationSoundCatalog-v2", isDirectory: true)
    }

    /// Notification-sound capture results (55000020): the
    /// App → sound-file mapping recorded by the capture page,
    /// stored next to the audio library it feeds.
    static var captureStorage: URL {
        applicationSupport.appendingPathComponent("GestaltX/Audio/Captured", isDirectory: true)
    }

    /// Custom-resolution backups: the pre-write copy of the
    /// IOMobileGraphicsFamily preferences plist (plus its
    /// existed/absent record) that Restore Native puts back.
    static var resolutionStorage: URL {
        applicationSupport.appendingPathComponent("GestaltX/Resolution", isDirectory: true)
    }
}
