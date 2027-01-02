// SPDX-License-Identifier: AGPL-3.0-only
// Shared favorites store for the DVT virtual-location page.
// Extracted from `GestaltX/RelocPort/Core/CredentialStore.swift`
// (Reukix/Reloc v1.0.6 port) when the Reloc MFi route retired
// (LilaShift 5.1.2 stage 2). Only the favorites list survives:
// the Reloc settings (interval, GCJ-02, joystick, routes,
// refresh countdown), the anti-snapback rules and the Reloc
// JSON backup codec are deleted with the Reloc route. The
// UserDefaults key stays `reloc.favorites` on purpose so
// favorites saved by 5.0.0 / 5.1.x keep working; it is a
// storage key, not user-visible copy.
import Foundation

public struct FavoriteLocation: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var subtitle: String?
    public var group: String?
    public var note: String?
    public var latitude: Double
    public var longitude: Double
    public var altitude: Double

    private enum CodingKeys: String, CodingKey {
        case id, name, subtitle, group, note, latitude, longitude, altitude
    }

    public init(
        id: UUID = UUID(),
        name: String,
        subtitle: String? = nil,
        group: String? = nil,
        note: String? = nil,
        latitude: Double,
        longitude: Double,
        altitude: Double = 10.0
    ) {
        self.id = id
        self.name = name
        self.subtitle = subtitle
        let cleanGroup = group?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.group = (cleanGroup?.isEmpty == false) ? cleanGroup : nil
        let cleanNote = note?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.note = (cleanNote?.isEmpty == false) ? cleanNote : nil
        self.latitude = latitude
        self.longitude = longitude
        self.altitude = altitude
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(UUID.self, forKey: .id)
        self.name = try c.decode(String.self, forKey: .name)
        self.subtitle = try c.decodeIfPresent(String.self, forKey: .subtitle)
        let rawGroup = try c.decodeIfPresent(String.self, forKey: .group)?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.group = (rawGroup?.isEmpty == false) ? rawGroup : nil
        let rawNote = try c.decodeIfPresent(String.self, forKey: .note)?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.note = (rawNote?.isEmpty == false) ? rawNote : nil
        self.latitude = try c.decode(Double.self, forKey: .latitude)
        self.longitude = try c.decode(Double.self, forKey: .longitude)
        self.altitude = try c.decodeIfPresent(Double.self, forKey: .altitude) ?? 10.0
    }
}

/// Persists the DVT page's saved places.
public final class FavoriteLocationStore {
    private let defaults = UserDefaults.standard

    private enum Keys {
        static let favorites = "reloc.favorites"
        static let favoritesCorrupted = "reloc.favorites.corrupted"
    }

    private static let starterAppleParkID = UUID(uuidString: "10000000-0000-4000-8000-000000000001")!
    private static let starterTokyoStationID = UUID(uuidString: "10000000-0000-4000-8000-000000000002")!
    private static let starterTaipei101ID = UUID(uuidString: "10000000-0000-4000-8000-000000000003")!

    /// What the favorites read found: a stored list, a
    /// genuine first use (nothing stored), or stored bytes
    /// that no longer decode. The corrupt case must never be
    /// conflated with first use — the starter examples would
    /// pose as the user's own favorites and the next save
    /// would overwrite the real data for good.
    public enum LoadResult {
        case stored([FavoriteLocation])
        case firstUse
        case corrupted
    }

    public func loadFavoritesResult() -> LoadResult {
        guard let data = defaults.data(forKey: Keys.favorites) else { return .firstUse }
        guard let decoded = try? JSONDecoder().decode([FavoriteLocation].self, from: data) else {
            // Preserve the unreadable bytes under a side key
            // before anything can overwrite the slot, so the
            // user's real favorites stay recoverable.
            if defaults.data(forKey: Keys.favoritesCorrupted) == nil {
                defaults.set(data, forKey: Keys.favoritesCorrupted)
            }
            return .corrupted
        }
        return .stored(decoded)
    }

    public func loadFavorites() -> [FavoriteLocation] {
        switch loadFavoritesResult() {
        case .stored(let favorites):
            return favorites
        case .corrupted:
            return []
        case .firstUse:
            return [
                FavoriteLocation(
                    id: Self.starterAppleParkID,
                    name: "Apple Park",
                    subtitle: "Cupertino, CA",
                    latitude: 37.334606,
                    longitude: -122.009102,
                    altitude: 20.0
                ),
                FavoriteLocation(
                    id: Self.starterTokyoStationID,
                    name: L("reloc.favorite.tokyo_station.name"),
                    subtitle: L("reloc.favorite.tokyo_station.subtitle"),
                    latitude: 35.681236,
                    longitude: 139.767125,
                    altitude: 10.0
                ),
                FavoriteLocation(
                    id: Self.starterTaipei101ID,
                    name: L("reloc.favorite.taipei_101.name"),
                    subtitle: L("reloc.favorite.taipei_101.subtitle"),
                    latitude: 25.033964,
                    longitude: 121.564468,
                    altitude: 12.0
                ),
            ]
        }
        return decoded
    }

    /// Saves and verifies by reading back. Returns whether
    /// the stored bytes now decode to exactly what was saved,
    /// so callers can keep their in-memory list unchanged on
    /// failure instead of claiming a save that never landed.
    @discardableResult
    public func saveFavorites(_ favorites: [FavoriteLocation]) -> Bool {
        guard let encoded = try? JSONEncoder().encode(favorites) else { return false }
        defaults.set(encoded, forKey: Keys.favorites)
        guard let readBack = defaults.data(forKey: Keys.favorites),
              let decoded = try? JSONDecoder().decode([FavoriteLocation].self, from: readBack) else {
            return false
        }
        return decoded == favorites
    }
}
