// SPDX-License-Identifier: GPL-3.0-only
// 快捷指令动作集 (2026-12-21): four App Intents wired to the
// real virtual-location (DVT) and signing engines, plus the
// shared core the in-app page reuses so the page and the
// Shortcuts actions can never drift apart. Clean-room: the
// action set was inspired by the idea of sideloading shortcut
// actions, no third-party code is used.
//
// Honesty rules, same as the pages:
// - Setting a location reports the session phase the engine
//   actually reached; a down LocalDevVPN tunnel or a missing
//   pairing is reported as the failure it is, never as success.
// - Refresh renews through SigningCenter with scheduled=true,
//   so a needed two-factor code fails cleanly instead of
//   hanging on a prompt nobody can see in the background.
// - Expiry answers come from a fresh overview read; a failed
//   read returns the failure text, not stale numbers.
import AppIntents
import Foundation
import SigningEngine

// MARK: - Shared core

enum ShortcutsActionCore {
    struct Coordinate: Equatable {
        var latitude: Double
        var longitude: Double
        var altitude: Double
        var name: String
    }

    enum Failure: Error, Equatable {
        case missingCoordinate
        case invalidLatitude
        case invalidLongitude

        var message: String {
            switch self {
            case .missingCoordinate:
                return LilaCopy.localized(
                    "没有给出地点：请选择一个收藏地点，或同时填写纬度和经度。",
                    "No place given: pick a favorite place, or fill in both latitude and longitude.")
            case .invalidLatitude:
                return LilaCopy.localized(
                    "纬度无效：须在 -90 到 90 之间。",
                    "Invalid latitude: it must be between -90 and 90.")
            case .invalidLongitude:
                return LilaCopy.localized(
                    "经度无效：须在 -180 到 180 之间。",
                    "Invalid longitude: it must be between -180 and 180.")
            }
        }
    }

    /// A chosen favorite wins over typed coordinates; typed
    /// coordinates must come as a pair and be in range.
    static func resolveCoordinate(
        favorite: FavoriteLocation?,
        latitude: Double?,
        longitude: Double?,
        name: String?
    ) -> Result<Coordinate, Failure> {
        if let favorite {
            return .success(Coordinate(
                latitude: favorite.latitude,
                longitude: favorite.longitude,
                altitude: favorite.altitude,
                name: favorite.name))
        }
        guard let latitude, let longitude else { return .failure(.missingCoordinate) }
        guard latitude.isFinite, (-90...90).contains(latitude) else {
            return .failure(.invalidLatitude)
        }
        guard longitude.isFinite, (-180...180).contains(longitude) else {
            return .failure(.invalidLongitude)
        }
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return .success(Coordinate(
            latitude: latitude,
            longitude: longitude,
            altitude: 10,
            name: trimmed.isEmpty
                ? LilaCopy.localized("快捷指令地点", "Shortcut place")
                : trimmed))
    }

    /// One expiry line per record, soonest first. Pure so the
    /// wording is unit-tested without the signing engine.
    static func expirySummary(
        installedExpiry: Date?,
        apps: [(label: String, expiry: Date, suspended: Bool)],
        now: Date = Date()
    ) -> String {
        var rows: [(label: String, expiry: Date, suspended: Bool)] = []
        if let installedExpiry {
            rows.append((LilaCopy.localized("当前紫序包", "This LilaShift package"),
                         installedExpiry, false))
        }
        rows.append(contentsOf: apps)
        guard !rows.isEmpty else {
            return LilaCopy.localized(
                "没有可查询的侧载记录：还没有保存签名资料，也没有记录其他侧载应用。先在签名页导入证书或为其他应用签名，之后这里会显示到期时间。",
                "No sideload records to check: no signing material is saved and no other sideloaded apps are recorded. Import a certificate or sign another app on the Signing page first.")
        }
        let lines = rows.sorted { $0.expiry < $1.expiry }.map { row in
            var line = "\(row.label)：\(row.expiry.formatted())（\(signingRemainingText(expiry: row.expiry, now: now))）"
            if row.suspended {
                line += LilaCopy.localized("，续签已暂停", ", renewal paused")
            }
            return line
        }
        return LilaCopy.localized("侧载到期情况：\n", "Sideload expiry:\n")
            + lines.joined(separator: "\n")
    }

    /// Refresh outcome wording. `submittedSelfRenewal` is kept
    /// distinct: submitting the self-install is not a verified
    /// renewal until the reopened app reads it back.
    static func refreshSummary(
        results: [(label: String, succeeded: Bool)],
        suspendedCount: Int,
        submittedSelfRenewal: Bool
    ) -> String {
        guard !results.isEmpty || suspendedCount > 0 else {
            return LilaCopy.localized(
                "没有可刷新的侧载应用：还没有保存签名资料，也没有记录其他侧载应用。先在签名页导入证书或为其他应用签名。",
                "Nothing to refresh: no signing material is saved and no other sideloaded apps are recorded. Import a certificate or sign another app on the Signing page first.")
        }
        var lines: [String] = []
        let ok = results.filter(\.succeeded).count
        lines.append(LilaCopy.localized(
            "刷新完成：\(results.count) 项中 \(ok) 项成功。",
            "Refresh finished: \(ok) of \(results.count) succeeded."))
        for result in results where !result.succeeded {
            lines.append(LilaCopy.localized(
                "\(result.label) 未成功，原因见紫序签名页。",
                "\(result.label) did not succeed; see the Signing page for the reason."))
        }
        if suspendedCount > 0 {
            lines.append(LilaCopy.localized(
                "\(suspendedCount) 个应用续签已暂停，未刷新；在签名页恢复后才会续签。",
                "\(suspendedCount) app(s) have renewal paused and were skipped; resume them on the Signing page."))
        }
        if submittedSelfRenewal {
            lines.append(LilaCopy.localized(
                "紫序自身续签已提交安装，重新打开紫序回读验证后才算成功。",
                "LilaShift's own renewal install was submitted; it counts only after reopening LilaShift verifies it."))
        }
        return lines.joined(separator: "\n")
    }

    // MARK: Engine flows (shared by intents and the page)

    @MainActor
    static func setVirtualLocation(_ coordinate: Coordinate) async -> String {
        let model = DVTLocationViewModel.shared
        if model.sessionPhase.isLive {
            await model.stopSimulation()
        }
        model.motionMode = .pin
        model.setPin(
            latitude: coordinate.latitude,
            longitude: coordinate.longitude,
            name: coordinate.name,
            altitude: coordinate.altitude)
        await model.startSimulation()
        if model.sessionPhase == .simulating {
            let confirmation: String
            switch model.confirmation {
            case .confirmed:
                confirmation = LilaCopy.localized(
                    "系统定位已回读确认。", "iOS location read-back confirmed it.")
            case .unconfirmed:
                confirmation = LilaCopy.localized(
                    "系统定位回读尚未确认，请打开紫序虚拟定位页查看状态。",
                    "iOS location read-back is not confirmed yet; check the Virtual Location page in LilaShift.")
            case .pending, nil:
                confirmation = LilaCopy.localized(
                    "系统定位回读确认中。", "Waiting for iOS location read-back.")
            }
            return LilaCopy.localized(
                "虚拟定位已设定到「\(coordinate.name)」（\(coordinate.latitude), \(coordinate.longitude)）。\(confirmation)紫序进程被系统结束后模拟可能失效，需要时重新运行本动作。",
                "Virtual location set to \"\(coordinate.name)\" (\(coordinate.latitude), \(coordinate.longitude)). \(confirmation) If iOS ends the LilaShift process the simulation may stop; run this action again if needed.")
        }
        if model.vpnState != .connected {
            return LilaCopy.localized(
                "虚拟定位未设定：LocalDevVPN 通道未连接。先打开 LocalDevVPN 连接，再重新运行本动作；首次使用还须在紫序虚拟定位页完成配对。",
                "Virtual location not set: the LocalDevVPN tunnel is not connected. Connect LocalDevVPN first, then run this action again; first use also needs pairing on the Virtual Location page.")
        }
        let reason = model.movementError
            ?? model.lastError.map { L($0.messageKey) }
            ?? LilaCopy.localized("原因未知", "unknown reason")
        return LilaCopy.localized(
            "虚拟定位未设定：\(reason)",
            "Virtual location not set: \(reason)")
    }

    @MainActor
    static func stopVirtualLocation() async -> String {
        let model = DVTLocationViewModel.shared
        let wasLive = model.sessionPhase.isLive || model.sessionPhase.isBusy
        await model.stopSimulation()
        if let error = model.movementError {
            return LilaCopy.localized(
                "停止虚拟定位时清除未确认：\(error) 请打开紫序虚拟定位页查看，必要时重启手机恢复真实定位。",
                "Stopping did not confirm the clear: \(error) Check the Virtual Location page, or restart the phone to restore the real location.")
        }
        return wasLive
            ? LilaCopy.localized(
                "虚拟定位已停止，系统将恢复真实定位（回读确认见紫序虚拟定位页）。",
                "Virtual location stopped; iOS returns to the real location (read-back is shown on the Virtual Location page).")
            : LilaCopy.localized(
                "当前没有进行中的虚拟定位，无需停止。若定位仍停在模拟位置，打开紫序虚拟定位页停止，或重启手机恢复。",
                "No virtual location is running, so there is nothing to stop. If the location is still simulated, stop it on the Virtual Location page or restart the phone.")
    }

    @MainActor
    static func refreshAllSideloaded() async -> String {
        let center = SigningCenter.shared
        if let failure = await center.readOverview() {
            return failure
        }
        let suspended = center.overview.signedApps.filter { $0.suspension != nil }
        var results: [(label: String, succeeded: Bool)] = []
        for app in center.overview.signedApps where app.suspension == nil {
            let ok = await center.renewSignedApp(app, scheduled: true)
            results.append((app.bundleID, ok))
        }
        // Self-renewal last: submitting the install can end
        // this process, so every other app goes first.
        var submittedSelf = false
        if center.overview.installed != nil {
            let ok = await center.install(renewSelf: true, scheduled: true)
            results.append((LilaCopy.localized("当前紫序包", "This LilaShift package"), ok))
            submittedSelf = ok
        }
        return refreshSummary(
            results: results,
            suspendedCount: suspended.count,
            submittedSelfRenewal: submittedSelf)
    }

    @MainActor
    static func sideloadExpiryReport() async -> String {
        let center = SigningCenter.shared
        if let failure = await center.readOverview() {
            return failure
        }
        return expirySummary(
            installedExpiry: center.overview.installed?.expiry,
            apps: center.overview.signedApps.map {
                (label: $0.bundleID, expiry: $0.expiry, suspended: $0.suspension != nil)
            })
    }
}

struct ShortcutsActionError: LocalizedError {
    var message: String
    var errorDescription: String? { message }
}

// MARK: - Favorite place entity

struct FavoritePlaceEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Favorite Place"
    static let defaultQuery = FavoritePlaceQuery()

    var id: UUID
    var name: String
    var latitude: Double
    var longitude: Double
    var altitude: Double

    init(_ favorite: FavoriteLocation) {
        id = favorite.id
        name = favorite.name
        latitude = favorite.latitude
        longitude = favorite.longitude
        altitude = favorite.altitude
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "\(name)",
            subtitle: "\(latitude), \(longitude)")
    }

    var favoriteLocation: FavoriteLocation {
        FavoriteLocation(
            id: id, name: name,
            latitude: latitude, longitude: longitude, altitude: altitude)
    }
}

struct FavoritePlaceQuery: EntityQuery {
    func entities(for identifiers: [UUID]) async throws -> [FavoritePlaceEntity] {
        let wanted = Set(identifiers)
        return FavoriteLocationStore().loadFavorites()
            .filter { wanted.contains($0.id) }
            .map(FavoritePlaceEntity.init)
    }

    func suggestedEntities() async throws -> [FavoritePlaceEntity] {
        FavoriteLocationStore().loadFavorites().map(FavoritePlaceEntity.init)
    }
}

// MARK: - Intents

struct SetVirtualLocationIntent: AppIntent {
    static let title: LocalizedStringResource = "Set Virtual Location"
    static let description = IntentDescription(
        "Set the virtual location to a favorite place or typed coordinates through the DVT channel. LocalDevVPN must be connected and pairing finished first.")
    static let openAppWhenRun = false

    @Parameter(title: "Favorite Place")
    var favorite: FavoritePlaceEntity?

    @Parameter(title: "Latitude")
    var latitude: Double?

    @Parameter(title: "Longitude")
    var longitude: Double?

    @Parameter(title: "Place Name")
    var placeName: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Set virtual location to \(\.$favorite)") {
            \.$latitude
            \.$longitude
            \.$placeName
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let coordinate: ShortcutsActionCore.Coordinate
        switch ShortcutsActionCore.resolveCoordinate(
            favorite: favorite?.favoriteLocation,
            latitude: latitude,
            longitude: longitude,
            name: placeName) {
        case .success(let value):
            coordinate = value
        case .failure(let failure):
            throw ShortcutsActionError(message: failure.message)
        }
        let text = await ShortcutsActionCore.setVirtualLocation(coordinate)
        return .result(value: text, dialog: IntentDialog(stringLiteral: text))
    }
}

struct StopVirtualLocationIntent: AppIntent {
    static let title: LocalizedStringResource = "Stop Virtual Location"
    static let description = IntentDescription(
        "Stop the running virtual location and let iOS return to the real location.")
    static let openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let text = await ShortcutsActionCore.stopVirtualLocation()
        return .result(value: text, dialog: IntentDialog(stringLiteral: text))
    }
}

struct RefreshSideloadedAppsIntent: AppIntent {
    static let title: LocalizedStringResource = "Refresh All Sideloaded Apps"
    static let description = IntentDescription(
        "Re-sign every recorded sideloaded app and this LilaShift package with the saved signing material. Apps with paused renewal are skipped and reported.")
    static let openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let text = await ShortcutsActionCore.refreshAllSideloaded()
        return .result(value: text, dialog: IntentDialog(stringLiteral: text))
    }
}

/// Checklist 233: internal automation entry for
/// `--set-us-region <regulatory model>`. Deliberately not listed
/// in the AppShortcutsProvider phrases; it returns the
/// machine-readable GESTALT_REGION_SUCCESS/FAILURE line.
struct SetUSRegionIntent: AppIntent {
    static let title: LocalizedStringResource = "Set US Region"
    static let description = IntentDescription(
        "Internal automation: set the device region to US (LL / LL/A) with the given regulatory model, verified by read-back.")
    static let openAppWhenRun = false

    @Parameter(title: "Regulatory Model")
    var regulatoryModel: String

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let text = await R2RegionAutomation.setUSRegion(regulatoryModel)
        return .result(value: text, dialog: IntentDialog(stringLiteral: text))
    }
}

struct SideloadExpiryIntent: AppIntent {
    static let title: LocalizedStringResource = "Sideload Expiry Check"
    static let description = IntentDescription(
        "Report when this LilaShift package and every recorded sideloaded app expire, soonest first.")
    static let openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let text = await ShortcutsActionCore.sideloadExpiryReport()
        return .result(value: text, dialog: IntentDialog(stringLiteral: text))
    }
}
