// SPDX-License-Identifier: GPL-3.0-only
// DVT map, favorites and route preview. Reuses GPXCodec from
// `GestaltX/LocationShared/`; Favorites reuse only the shared
// `FavoriteLocation` list (UserDefaults key `reloc.favorites`,
// kept for compatibility with favorites saved by 5.0.0 / 5.1.x).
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

    var body: some View {
        VStack(spacing: 10) {
            MapReader { proxy in
                Map(position: $position) {
                    if viewModel.motionMode == .route {
                        ForEach(viewModel.previewSegments) { segment in
                            if segment.coordinates.count > 1 {
                                MapPolyline(coordinates: segment.coordinates)
                                    .stroke(Color.gestaltAccent, lineWidth: 3)
                            } else if let point = segment.coordinates.first {
                                Annotation("", coordinate: point) {
                                    Circle().fill(Color.gestaltAccent).frame(width: 8, height: 8)
                                }
                            }
                        }
                    }
                    if let coordinate = viewModel.selectedCoordinate {
                        Annotation(viewModel.selectedPlaceName, coordinate: coordinate) {
                            Image(systemName: "mappin.circle")
                                .font(.title)
                                .foregroundStyle(Color.gestaltAccent)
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

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 108), spacing: 8)], spacing: 8) {
                Button(L("dvt.map.search")) { showSearch = true }
                    .buttonStyle(GlassSecondaryButtonStyle())
                Button(L("dvt.map.favorites")) { showFavorites = true }
                    .buttonStyle(GlassSecondaryButtonStyle())
                Button(L("dvt.map.gpx_import")) { showImporter = true }
                    .buttonStyle(GlassSecondaryButtonStyle())
                if let file = viewModel.gpxExport {
                    ShareLink(item: file.url) {
                        Label(L("dvt.map.gpx_export"), systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(GlassSecondaryButtonStyle())
                } else {
                    Button(L("dvt.map.gpx_export")) { viewModel.exportGPX() }
                        .buttonStyle(GlassSecondaryButtonStyle())
                        .disabled(viewModel.selectedCoordinate == nil)
                }
            }
            .disabled(viewModel.gpxBusy)
            if viewModel.gpxBusy {
                HStack {
                    ProgressView()
                    Button(L("Cancel")) { viewModel.cancelGPXWork() }
                }
            }
            if viewModel.motionMode == .route, viewModel.previewIsPartial {
                Text(LilaCopy.localized(
                    "轨迹段较多，地图只显示前 \(RouteGeometry.maximumMapSegments) 段。距离和导出保留全部轨迹段。",
                    "Only the first \(RouteGeometry.maximumMapSegments) segments are drawn. Distance and export include all segments."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if viewModel.motionMode == .route, viewModel.routePoints.count > 1, viewModel.previewDistance == 0 {
                Text(LilaCopy.localized(
                    "轨迹段内没有可播放的距离，仍可查看和导出。",
                    "No distance to play within the segments. You can still view and export the points."))
                    .font(.footnote).foregroundStyle(.secondary)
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
        .onChange(of: viewModel.importedGPXID, initial: true) { _, _ in
            if let coordinate = viewModel.selectedCoordinate {
                position = .region(MKCoordinateRegion(
                    center: coordinate,
                    span: MKCoordinateSpan(latitudeDelta: 0.05, longitudeDelta: 0.05)))
            }
        }
        .onChange(of: viewModel.motionMode) { _, _ in viewModel.invalidateGPX() }
        .onChange(of: viewModel.speedPreset) { _, _ in viewModel.invalidateGPX() }
        .sheet(isPresented: $showSearch) {
            DVTSearchSheet(viewModel: viewModel)
        }
        .sheet(isPresented: $showFavorites) {
            DVTFavoritesSheet(viewModel: viewModel)
        }
        .fileImporter(
            isPresented: $showImporter,
            allowedContentTypes: [.locationGPX, .xml],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case let .success(urls):
                if let message = PickedFileFeedback.singleSelectionMessage(
                    count: urls.count, chineseAction: "导入 GPX", englishAction: "GPX import") {
                    viewModel.gpxMessage = message
                } else {
                    viewModel.importGPX(from: urls[0])
                }
            case let .failure(error):
                if let message = PickedFileFeedback.failureMessage(
                    error, chineseAction: "选择 GPX 文件", englishAction: "Picking a GPX file") {
                    viewModel.gpxMessage = message
                }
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
    @State private var searchTask: Task<Void, Never>?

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
                searchTask?.cancel()
                searchTask = Task {
                    let found = await NominatimSearchClient.search(query: text, region: nil)
                    guard !Task.isCancelled else { return }
                    results = found
                    searching = false
                }
            }
            .overlay {
                if searching { ProgressView() }
            }
            .onDisappear { searchTask?.cancel() }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L("Done")) { dismiss() }
                }
            }
        }
    }
}

/// Favorites: the shared `reloc.favorites` list, read and
/// written through `FavoriteLocationStore().loadFavorites() /
/// saveFavorites(_:)` (see `GestaltX/LocationShared/`).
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
                        // Resolve identities first: removing by index
                        // while iterating shifts later offsets.
                        let doomed = offsets.map { viewModel.favorites[$0] }
                        for favorite in doomed {
                            viewModel.removeFavorite(favorite)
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
