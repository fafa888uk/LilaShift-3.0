// SPDX-License-Identifier: GPL-3.0-only
// DVT map view (audit §6). Fixed-pin only in v1: tap to
// place a pin, search a place, or import one GPX waypoint.
// No route playback, no joystick, no freehand drawing — the
// DVT session moves the simulated location to exactly one
// coordinate. Reuses GPXCodec + NominatimSearchClient;
// Favorites reuse only the shared `FavoriteLocation` list
// (UserDefaults key `reloc.favorites`); the Reloc sheets
// themselves are not reused (they take @ObservedObject
// RelocViewModel, outside this module's scope).
import MapKit
import SwiftUI
import UniformTypeIdentifiers

/// Picker selection for the map style. MapKit's `MapStyle`
/// is a struct with no `Hashable` conformance, so it cannot
/// be a `Picker` selection value directly (Tests #556:
/// "generic struct 'Picker' requires that 'MapStyle'
/// conform to 'Hashable'"). This enum is the Hashable
/// stand-in and maps 1:1 onto the three styles the picker
/// offers; `.mapStyle` takes the mapped value.
private enum DVTMapStyleChoice: String, Hashable, CaseIterable {
    case standard
    case imagery
    case hybrid

    var mapStyle: MapStyle {
        switch self {
        case .standard: return .standard
        case .imagery: return .imagery
        case .hybrid: return .hybrid
        }
    }
}

/// Map + search + favorites + GPX for the DVT page.
/// The view model owns the pin; this view only renders it.
struct DVTMapView: View {
    @ObservedObject var viewModel: DVTLocationViewModel

    @State private var position: MapCameraPosition = .region(DVTMapView.defaultRegion)
    @State private var mapStyle: DVTMapStyleChoice = .standard
    @State private var showSearch = false
    @State private var showFavorites = false
    @State private var showImporter = false

    static let defaultRegion = MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 37.3349, longitude: -122.0090),
        span: MKCoordinateSpan(latitudeDelta: 0.05, longitudeDelta: 0.05))

    private static let gpxType = UTType(filenameExtension: "gpx") ?? .xml

    var body: some View {
        VStack(spacing: 10) {
            MapReader { proxy in
                Map(position: $position) {
                    if let coordinate = viewModel.selectedCoordinate {
                        Annotation(viewModel.selectedPlaceName, coordinate: coordinate) {
                            Image(systemName: "mappin.circle.fill")
                                .font(.title)
                                .foregroundStyle(Color.gestaltAccent)
                                .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
                        }
                    }
                }
                .mapStyle(mapStyle.mapStyle)
                .mapControls {
                    MapUserLocationButton()
                    MapCompass()
                    MapScaleView()
                }
                .onTapGesture { point in
                    if let coordinate = proxy.convert(point, from: .local) {
                        viewModel.setPin(
                            latitude: coordinate.latitude,
                            longitude: coordinate.longitude,
                            name: L("dvt.map.dropped_pin"))
                    }
                }
                .frame(height: 320)
                .clipShape(RoundedRectangle(cornerRadius: GlassTokens.cardRadius))
            }

            Picker("", selection: $mapStyle) {
                Text(L("dvt.map.style_standard")).tag(DVTMapStyleChoice.standard)
                Text(L("dvt.map.style_satellite")).tag(DVTMapStyleChoice.imagery)
                Text(L("dvt.map.style_hybrid")).tag(DVTMapStyleChoice.hybrid)
            }
            .pickerStyle(.segmented)

            HStack(spacing: 8) {
                Button(L("dvt.map.search")) { showSearch = true }
                    .buttonStyle(GlassSecondaryButtonStyle())
                Button(L("dvt.map.favorites")) { showFavorites = true }
                    .buttonStyle(GlassSecondaryButtonStyle())
                Button(L("dvt.map.gpx_import")) { showImporter = true }
                    .buttonStyle(GlassSecondaryButtonStyle())
                if let url = viewModel.gpxExportURL {
                    ShareLink(item: url) {
                        Label(L("dvt.map.gpx_export"), systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(GlassSecondaryButtonStyle())
                } else {
                    Button(L("dvt.map.gpx_export")) { _ = viewModel.exportGPX() }
                        .buttonStyle(GlassSecondaryButtonStyle())
                        .disabled(viewModel.selectedCoordinate == nil)
                }
            }

            Text(L("dvt.map.tap_hint"))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)

            if let message = viewModel.gpxMessage {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(GlassTokens.dangerColor)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .onAppear {
            if let coordinate = viewModel.selectedCoordinate {
                position = .region(MKCoordinateRegion(
                    center: coordinate,
                    span: MKCoordinateSpan(latitudeDelta: 0.05, longitudeDelta: 0.05)))
            }
        }
        .sheet(isPresented: $showSearch) {
            DVTSearchSheet(viewModel: viewModel)
        }
        .sheet(isPresented: $showFavorites) {
            DVTFavoritesSheet(viewModel: viewModel)
        }
        .fileImporter(
            isPresented: $showImporter,
            allowedContentTypes: [Self.gpxType],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case let .success(urls):
                guard let url = urls.first else { return }
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                if let data = try? Data(contentsOf: url) {
                    viewModel.importGPX(data: data)
                }
            case let .failure(error):
                viewModel.gpxMessage = error.localizedDescription
            }
        }
    }
}

/// Place search over Nominatim (OpenStreetMap). The query
/// string goes to a public Nominatim server — no account
/// data, no device identity — stated on the sheet.
private struct DVTSearchSheet: View {
    @ObservedObject var viewModel: DVTLocationViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results: [PlaceSearchResult] = []
    @State private var searching = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(L("dvt.map.search_privacy"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Section {
                    ForEach(results) { result in
                        Button {
                            viewModel.setPin(
                                latitude: result.latitude,
                                longitude: result.longitude,
                                name: result.name)
                            dismiss()
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(result.name).font(.subheadline)
                                Text(result.address ?? "")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .navigationTitle(L("dvt.map.search"))
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: L("dvt.map.search_placeholder"))
            .onSubmit(of: .search) {
                let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { return }
                searching = true
                Task {
                    results = await NominatimSearchClient.search(query: text, region: nil)
                    searching = false
                }
            }
            .overlay {
                if searching { ProgressView() }
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L("Done")) { dismiss() }
                }
            }
        }
    }
}

/// Favorites: the shared `reloc.favorites` list, read and
/// written through `CredentialStore().loadFavorites() /
/// saveFavorites(_:)` — the same list the Reloc page sees.
private struct DVTFavoritesSheet: View {
    @ObservedObject var viewModel: DVTLocationViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var newName = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        TextField(L("dvt.map.favorite_name_placeholder"), text: $newName)
                        Button(L("dvt.map.add_favorite")) {
                            viewModel.addFavorite(name: newName)
                            newName = ""
                        }
                        .disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                  || viewModel.selectedCoordinate == nil)
                    }
                }
                Section {
                    if viewModel.favorites.isEmpty {
                        Text(L("dvt.map.no_favorites"))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(viewModel.favorites) { favorite in
                        Button {
                            viewModel.setPin(
                                latitude: favorite.latitude,
                                longitude: favorite.longitude,
                                name: favorite.name)
                            dismiss()
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(favorite.name).font(.subheadline)
                                Text(String(format: "%.5f, %.5f",
                                           favorite.latitude, favorite.longitude))
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .onDelete { offsets in
                        for index in offsets {
                            viewModel.removeFavorite(viewModel.favorites[index])
                        }
                    }
                }
            }
            .navigationTitle(L("dvt.map.favorites"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L("Done")) { dismiss() }
                }
            }
        }
    }
}
