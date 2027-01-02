// SPDX-License-Identifier: GPL-3.0-only
// DVT map, favorites and route preview. Reuses GPXCodec from
// `GestaltX/LocationShared/`; Favorites reuse only the shared
// `FavoriteLocation` list (UserDefaults key `reloc.favorites`,
// kept for compatibility with favorites saved by 5.0.0 / 5.1.x).
import Foundation
import CoreLocation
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

    private func centerMap() {
        guard let pin = viewModel.selectedCoordinate, CLLocationCoordinate2DIsValid(pin) else { return }
        position = .region(MKCoordinateRegion(center: pin, latitudinalMeters: 1800, longitudinalMeters: 1800))
    }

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
                .frame(height: 286)
                .clipShape(RoundedRectangle(cornerRadius: GlassTokens.cardRadius))
            }

            if let pin = viewModel.selectedCoordinate {
                Button(action: centerMap) {
                    HStack {
                        Image(systemName: "mappin.and.ellipse")
                        VStack(alignment: .leading, spacing: 3) {
                            Text(viewModel.selectedPlaceName).font(.subheadline.bold()).lineLimit(2)
                            Text(String(format: "%.6f, %.6f", pin.latitude, pin.longitude))
                                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "scope")
                    }
                    .contentShape(Rectangle())
                }.buttonStyle(.plain)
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
                    .disabled(viewModel.gpxBusy || viewModel.sessionPhase.isLive || viewModel.sessionPhase.isBusy)
                Button(L("dvt.map.favorites")) { showFavorites = true }
                    .buttonStyle(GlassSecondaryButtonStyle())
                    .disabled(viewModel.gpxBusy || viewModel.sessionPhase.isLive || viewModel.sessionPhase.isBusy)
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
            DVTSearchSheet(viewModel: viewModel, onSelect: centerMap)
        }
        .sheet(isPresented: $showFavorites) {
            DVTFavoritesSheet(viewModel: viewModel, onSelect: centerMap)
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

/// Validate coordinate-shaped input locally, before any place search.
enum DVTPlaceQuery: Equatable {
    case empty, invalidCoordinate, tooLong
    case point(Double, Double)
    case text(String)

    static func parse(_ raw: String) -> Self {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return .empty }
        guard text.utf8.count <= 512 else { return .tooLong }
        let normalized = text.folding(options: .widthInsensitive, locale: Locale(identifier: "en_US_POSIX"))
            .replacingOccurrences(of: "，", with: ",")
            .replacingOccurrences(of: "、", with: ",")
            .replacingOccurrences(of: "−", with: "-")
            .replacingOccurrences(of: ";", with: ",")
        let parts = normalized.contains(",")
            ? normalized.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            : normalized.split(whereSeparator: \.isWhitespace).map(String.init)
        let numeric = normalized.allSatisfy { $0.isNumber || $0.isWhitespace || "+-.,eE".contains($0) }
        if parts.count == 2, let lat = Double(parts[0]), let lon = Double(parts[1]) {
            guard lat.isFinite, lon.isFinite, (-90...90).contains(lat), (-180...180).contains(lon)
            else { return .invalidCoordinate }
            return .point(lat, lon)
        }
        if numeric && (normalized.contains(",") || parts.count > 1) { return .invalidCoordinate }
        return .text(text)
    }
}

@MainActor
private struct DVTSearchSheet: View {
    @ObservedObject var viewModel: DVTLocationViewModel
    let onSelect: () -> Void
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool
    @State private var query = ""
    @State private var results: [PlaceSearchResult] = []
    @State private var status: String?
    @State private var active: MKLocalSearch?
    @State private var timer: Task<Void, Never>?
    @State private var ticket = UUID()

    private func cancel() {
        ticket = UUID()
        timer?.cancel()
        timer = nil
        let prior = active
        active = nil
        prior?.cancel()
    }

    private func submit() {
        cancel()
        status = nil
        results = []
        switch DVTPlaceQuery.parse(query) {
        case .empty: return
        case .tooLong:
            status = LilaCopy.localized("请缩短地名后重试。", "Enter a shorter place name.")
        case .invalidCoordinate:
            status = LilaCopy.localized("请按「纬度, 经度」输入。纬度 ±90°，经度 ±180°。", "Enter latitude (±90°), then longitude (±180°).")
        case let .point(lat, lon):
            focused = false
            results = [PlaceSearchResult(id: "local", name: LilaCopy.localized("使用此坐标", "Use this coordinate"),
                address: nil, latitude: lat, longitude: lon, isoCountryCode: nil, isPureWGS84: true, isOSMResult: false)]
        case let .text(text):
            focused = false
            let id = ticket
            let request = MKLocalSearch.Request()
            request.naturalLanguageQuery = text
            let search = MKLocalSearch(request: request)
            active = search
            timer = Task { @MainActor in
                do { try await Task.sleep(for: .seconds(10)) } catch { return }
                guard ticket == id else { return }
                let prior = active
                active = nil
                prior?.cancel()
                // Maps stayed silent for 10s: try the keyless OSM
                // fallback before reporting a timeout, so a Maps
                // outage does not read as "search is broken".
                let fallback = await NominatimSearchClient.search(query: text, limit: 10)
                guard ticket == id else { return }
                if !fallback.isEmpty {
                    results = fallback
                } else {
                    status = LilaCopy.localized("地图服务响应超时。检查网络后重试，或直接输入坐标。", "Maps timed out. Retry or enter coordinates.")
                }
            }
            search.start { response, error in
                Task { @MainActor in
                    guard ticket == id else { return }
                    timer?.cancel()
                    timer = nil
                    active = nil
                    let places = response?.mapItems ?? []
                    results = places.prefix(15).enumerated().compactMap { index, item in
                        let pin = item.location.coordinate
                        guard CLLocationCoordinate2DIsValid(pin), pin.latitude.isFinite, pin.longitude.isFinite else { return nil }
                        return PlaceSearchResult(id: "\(id)-\(index)", name: item.name ?? text,
                            address: item.address?.fullAddress, latitude: pin.latitude, longitude: pin.longitude,
                            isoCountryCode: nil, isPureWGS84: false, isOSMResult: false)
                    }
                    if !results.isEmpty { return }
                    // Apple Maps found nothing or failed: fall back
                    // to keyless OSM Nominatim before telling the
                    // user there are no matches. Nominatim results
                    // are pure WGS-84 and carry isOSMResult, so the
                    // preview/selection path treats them correctly.
                    let fallback = await NominatimSearchClient.search(query: text, limit: 10)
                    guard ticket == id else { return }
                    if !fallback.isEmpty {
                        results = fallback
                        return
                    }
                    if let error, (error as? MKError)?.code != .placemarkNotFound {
                        status = LilaCopy.localized("地图服务未返回结果。检查网络后重试，或直接输入坐标。", "Maps did not respond. Retry or use coordinates.")
                    } else {
                        status = LilaCopy.localized("未找到地点，请加上城市名或在地图上点选。", "No matches. Include a city or tap the map.")
                    }
                }
            }
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField(L("dvt.map.search_placeholder"), text: $query)
                            .focused($focused).submitLabel(.search)
                            .autocorrectionDisabled().onSubmit(submit)
                            .onChange(of: query) { _, _ in cancel(); results = []; status = nil }
                            .accessibilityIdentifier("place-search-input")
                        if active != nil {
                            Button(L("Cancel")) { cancel() }.buttonStyle(.borderless)
                        } else {
                            Button(LilaCopy.localized("搜索", "Search"), action: submit)
                                .buttonStyle(.borderless).fixedSize()
                                .disabled(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                                .accessibilityIdentifier("place-search-submit")
                        }
                    }
                } footer: {
                    Text(LilaCopy.localized("输入地点名称或「纬度, 经度」（如 31.2304，121.4737）。坐标在本机解析；提交地名时先请求系统地图，查不到会自动改走公开地图数据再查一次。",
                                            "Enter a place or coordinates, e.g. 31.2304, 121.4737. Coordinates are parsed locally. Submitted names go to Maps first, then to public map data if Maps finds nothing."))
                }
                if active != nil {
                    ProgressView(LilaCopy.localized("正在查找地点…", "Finding places…"))
                } else if let status {
                    Label(status, systemImage: "info.circle").font(.subheadline)
                }
                if !results.isEmpty {
                    Section(LilaCopy.localized("选择位置并在地图上确认", "Choose a location to preview")) {
                        ForEach(results) { result in
                            Button {
                                viewModel.setPin(latitude: result.latitude, longitude: result.longitude, name: result.name)
                                onSelect()
                                dismiss()
                            } label: {
                                VStack(alignment: .leading, spacing: 5) {
                                    Label(result.name, systemImage: "mappin.circle.fill").font(.headline)
                                    if let address = result.address, !address.isEmpty {
                                        Text(address).font(.footnote).foregroundStyle(.secondary)
                                    }
                                    Text(String(format: "%.6f, %.6f", result.latitude, result.longitude))
                                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                }.padding(.vertical, 3)
                            }
                        }
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(L("dvt.map.search"))
            .navigationBarTitleDisplayMode(.inline)
            .task { focused = true }
            .onDisappear { cancel() }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button(L("Done")) { dismiss() } }
            }
        }
    }
}

private struct DVTFavoritesSheet: View {
    @ObservedObject var viewModel: DVTLocationViewModel
    @Environment(\.dismiss) private var dismiss
    let onSelect: () -> Void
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
                                name: favorite.name,
                                altitude: favorite.altitude)
                            onSelect()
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
