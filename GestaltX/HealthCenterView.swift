// SPDX-License-Identifier: GPL-3.0-only
// 健康中心 service + page (phase2-health-watch). Reads HealthKit
// on this device only: activity, heart/breathing, sleep stages,
// body metrics and workouts, with Watch-origin samples labelled.
// Read-only — the app never writes health data, so only
// NSHealthShareUsageDescription is declared. Export and the local
// auto-backup run only on explicit user action / opt-in; background
// sync is likewise opt-in and needs the background-delivery
// entitlement on the signing certificate.
import Foundation
import Combine
import HealthKit
import SwiftUI
import UniformTypeIdentifiers
import WatchConnectivity

// MARK: - Service

/// Resumes a continuation exactly once, whichever of the
/// HealthKit completion handler or the NSException path wins.
private final class HealthResumeOnce<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var resumed = false
    private let resume: (Value) -> Void
    init(_ resume: @escaping (Value) -> Void) { self.resume = resume }
    func resume(_ value: Value) {
        lock.lock()
        let first = !resumed
        resumed = true
        lock.unlock()
        if first { resume(value) }
    }
}

/// WCSession delegate: pairing is published only after real
/// activation, never read beforehand.
private final class HealthWatchSessionDelegate: NSObject, WCSessionDelegate {
    var onActivation: ((Bool) -> Void)?
    func session(_ session: WCSession,
                 activationDidCompleteWith activationState: WCSessionActivationState,
                 error: Error?) {
        if activationState == .activated { onActivation?(session.isPaired) }
    }
    func sessionDidBecomeInactive(_ session: WCSession) {}
    func sessionDidDeactivate(_ session: WCSession) { session.activate() }
}

@MainActor
final class HealthCenterModel: ObservableObject {
    @Published private(set) var snapshot: HealthSnapshot?
    @Published private(set) var loading = false
    @Published private(set) var errorText: String?
    @Published private(set) var requestStatus: HealthRequestStatus?
    @Published private(set) var watchPaired: Bool?
    /// nil = signature unreadable (unknown, never "available").
    @Published private(set) var healthKitEntitlement: Bool?
    @Published private(set) var backgroundDeliveryEntitlement: Bool?
    @Published private(set) var lastBackupText: String?
    /// False until the first detect() finishes, so the page
    /// never flashes a blocked message before checking.
    @Published private(set) var detected = false

    // Class-level availability check only; safe without the
    // entitlement and needed to label the page. No HKHealthStore
    // instance exists until the entitlement is confirmed:
    // calling store methods without it raises an ObjC
    // NSException Swift cannot catch (58000049 crash on open).
    let healthDataAvailable = HKHealthStore.isHealthDataAvailable()
    private var storeStorage: HKHealthStore?
    private var observerQueries: [HKObserverQuery] = []
    private let watchDelegate = HealthWatchSessionDelegate()

    private var canUseStore: Bool {
        HealthAccessGate.canUseStore(
            healthDataAvailable: healthDataAvailable,
            entitlement: healthKitEntitlement)
    }

    /// The store, created only behind the gate. Every HealthKit
    /// entry point takes it from here, so a missing/unconfirmed
    /// entitlement makes zero store calls.
    private func gatedStore() -> HKHealthStore? {
        guard canUseStore else { return nil }
        if let storeStorage { return storeStorage }
        let created = HKHealthStore()
        storeStorage = created
        return created
    }


    private var quantityTypes: [(HealthMetricKind, HKQuantityTypeIdentifier, HKUnit)] {
        [
            (.heartRate, .heartRate, HKUnit.count().unitDivided(by: .minute())),
            (.restingHeartRate, .restingHeartRate, HKUnit.count().unitDivided(by: .minute())),
            (.hrv, .heartRateVariabilitySDNN, HKUnit.secondUnit(with: .milli)),
            (.oxygenSaturation, .oxygenSaturation, .percent()),
            (.respiratoryRate, .respiratoryRate, HKUnit.count().unitDivided(by: .minute())),
            (.weight, .bodyMass, .gramUnit(with: .kilo)),
            (.bloodGlucose, .bloodGlucose, HKUnit(from: "mg/dL")),
        ]
    }

    private var readTypes: Set<HKObjectType> {
        // Correlation types (blood pressure) are not directly
        // authorizable; their component quantity types are, and
        // the correlation query reads through that authorization.
        var types: Set<HKObjectType> = []
        let quantityIdentifiers: [HKQuantityTypeIdentifier] = [
            .stepCount, .distanceWalkingRunning, .activeEnergyBurned,
            .appleExerciseTime, .appleStandTime,
            .bloodPressureSystolic, .bloodPressureDiastolic,
        ] + quantityTypes.map { $0.1 }
        for identifier in quantityIdentifiers {
            if let type = HKObjectType.quantityType(forIdentifier: identifier) {
                types.insert(type)
            }
        }
        if let sleep = HKObjectType.categoryType(forIdentifier: .sleepAnalysis) {
            types.insert(sleep)
        }
        types.insert(HKObjectType.workoutType())
        return types
    }

    func status(for kind: HealthMetricKind) -> HealthItemStatus {
        let hasData: Bool?
        if let snapshot {
            switch kind {
            case .sleep: hasData = snapshot.sleep.hasData
            case .workout: hasData = !snapshot.workouts.isEmpty
            default: hasData = snapshot.value(for: kind)?.value != nil
            }
        } else {
            hasData = nil
        }
        return HealthStatusEvaluator.status(
            healthDataAvailable: healthDataAvailable,
            entitlement: healthKitEntitlement,
            requestStatus: requestStatus,
            hasData: hasData)
    }

    var recovery: HealthRecoveryScore? {
        guard let snapshot else { return nil }
        return HealthRecoveryScorer.score(
            sleepHours: snapshot.sleep.hasData ? snapshot.sleep.asleepHours : nil,
            hrvRatioToBaseline: HealthRecoveryScorer.ratioToBaseline(snapshot.dailyHRV),
            restingHeartRateDelta: HealthRecoveryScorer.deltaToBaseline(
                snapshot.dailyRestingHeartRate))
    }

    /// Detection only: entitlement first, then (only behind the
    /// gate) request status. Never triggers the authorization
    /// sheet, and makes no store call at all when the entitlement
    /// is missing or unconfirmed.
    func detect() async {
        activateWatchSessionIfNeeded()
        let entitlements = await Task.detached(priority: .utility) {
            Self.readEntitlements()
        }.value
        healthKitEntitlement = entitlements.healthKit
        backgroundDeliveryEntitlement = entitlements.backgroundDelivery
        detected = true
        guard canUseStore else {
            requestStatus = nil
            return
        }
        requestStatus = await currentRequestStatus()
    }

    /// WCSession pairing is only valid after activation; reading
    /// `isPaired` before that is undefined. Activate once and let
    /// the delegate publish the real value when it lands.
    private func activateWatchSessionIfNeeded() {
        guard WCSession.isSupported() else { watchPaired = nil; return }
        let session = WCSession.default
        if session.activationState == .activated {
            watchPaired = session.isPaired
            return
        }
        watchDelegate.onActivation = { [weak self] paired in
            Task { @MainActor in self?.watchPaired = paired }
        }
        if session.delegate == nil { session.delegate = watchDelegate }
        session.activate()
    }

    private nonisolated static func readEntitlements()
        -> (healthKit: Bool?, backgroundDelivery: Bool?) {
        // Effective (kernel-granted) values first: what iOS will
        // actually enforce. The embedded signature is the fallback
        // that distinguishes "absent" (false) from "unreadable"
        // (nil); nil blocks exactly like false at the gate.
        func value(_ key: String, in embedded: [String: Any]?) -> Bool? {
            if let effective = GXEntitlementsReader
                .effectiveEntitlementValue(forKey: key) as? Bool {
                return effective
            }
            guard let embedded else { return nil }
            return embedded[key] as? Bool ?? false
        }
        var embedded: [String: Any]?
        if let executable = Bundle.main.executableURL,
           let data = try? Data(contentsOf: executable) {
            embedded = GXEntitlementsReader.entitlements(inMachOData: data)
                as? [String: Any]
        }
        return (value("com.apple.developer.healthkit", in: embedded),
                value("com.apple.developer.healthkit.background-delivery",
                      in: embedded))
    }

    private func currentRequestStatus() async -> HealthRequestStatus? {
        guard let store = gatedStore() else { return nil }
        let types = readTypes
        let result: (status: HealthRequestStatus?, exception: String?) =
            await withCheckedContinuation { continuation in
                let once = HealthResumeOnce<(HealthRequestStatus?, String?)> {
                    continuation.resume(returning: $0)
                }
                let exception = GXEntitlementsReader.catchException {
                    store.getRequestStatusForAuthorization(
                        toShare: [], read: types) { status, _ in
                        switch status {
                        case .shouldRequest: once.resume((.shouldRequest, nil))
                        case .unnecessary: once.resume((.unnecessary, nil))
                        case .unknown: once.resume((.unknown, nil))
                        @unknown default: once.resume((.unknown, nil))
                        }
                    }
                }
                if let exception {
                    once.resume((.unknown, HealthAccessGate.exceptionText(
                        name: exception.name.rawValue, reason: exception.reason)))
                }
            }
        if let exception = result.exception { errorText = exception }
        return result.status
    }

    /// Explicit user tap: show the system authorization sheet
    /// (read-only), then load. Behind the gate only; an
    /// NSException from the system becomes page text, not a crash.
    func requestAuthorizationAndLoad() async {
        guard let store = gatedStore() else {
            errorText = healthDataAvailable
                ? HealthAccessGate.blockedText(entitlement: healthKitEntitlement)
                : HealthItemStatus.unavailable.label
            return
        }
        let types = readTypes
        let failure: String? = await withCheckedContinuation { continuation in
            let once = HealthResumeOnce<String?> { continuation.resume(returning: $0) }
            let exception = GXEntitlementsReader.catchException {
                store.requestAuthorization(toShare: [], read: types) { _, error in
                    once.resume(error?.localizedDescription)
                }
            }
            if let exception {
                once.resume(HealthAccessGate.exceptionText(
                    name: exception.name.rawValue, reason: exception.reason))
            }
        }
        if let failure {
            errorText = failure.hasPrefix("健康") || failure.hasPrefix("HealthKit")
                ? failure
                : String(format: LilaCopy.localized(
                    "健康授权失败：%@（多为证书无 HealthKit 权限，请换带健康权限的证书重签）",
                    "Health authorization failed: %@ (usually no HealthKit entitlement)"),
                    failure)
        } else {
            errorText = nil
        }
        requestStatus = await currentRequestStatus()
        await load()
    }

    func load() async {
        guard canUseStore, !loading else { return }
        loading = true
        defer { loading = false }
        let calendar = Calendar.current
        let now = Date()
        let startOfToday = calendar.startOfDay(for: now)
        var metrics: [HealthMetricValue] = []

        // Today sums: steps / distance / energy / exercise / stand.
        let sums: [(HealthMetricKind, HKQuantityTypeIdentifier, HKUnit, Double)] = [
            (.steps, .stepCount, .count(), 1),
            (.distance, .distanceWalkingRunning, .meter(), 0.001),
            (.activeEnergy, .activeEnergyBurned, .kilocalorie(), 1),
            (.exerciseMinutes, .appleExerciseTime, .minute(), 1),
            (.standMinutes, .appleStandTime, .minute(), 1),
        ]
        for (kind, identifier, unit, scale) in sums {
            let value = await todaySum(identifier, unit: unit, from: startOfToday, to: now)
            metrics.append(HealthMetricValue(
                kind: kind, value: value.map { $0 * scale }, date: now))
        }
        // Latest readings.
        for (kind, identifier, unit) in quantityTypes {
            metrics.append(await latest(kind, identifier: identifier, unit: unit))
        }
        metrics.append(await latestBloodPressure())
        let sleep = await sleepStages(from: now.addingTimeInterval(-24 * 3600), to: now)
        metrics.append(HealthMetricValue(
            kind: .sleep,
            value: sleep.hasData ? sleep.asleepHours : nil, date: now))
        let workouts = await recentWorkouts(from: now.addingTimeInterval(-7 * 24 * 3600))
        metrics.append(HealthMetricValue(
            kind: .workout,
            value: workouts.isEmpty ? nil : Double(workouts.count), date: now))

        let weekAgo = calendar.date(byAdding: .day, value: -6, to: startOfToday)
            ?? startOfToday
        let dailySteps = await dailySeries(.stepCount, unit: .count(),
                                           options: .cumulativeSum,
                                           from: weekAgo, to: now)
        let dailyHRV = await dailySeries(.heartRateVariabilitySDNN,
                                         unit: HKUnit.secondUnit(with: .milli),
                                         options: .discreteAverage,
                                         from: weekAgo, to: now)
        let dailyResting = await dailySeries(
            .restingHeartRate,
            unit: HKUnit.count().unitDivided(by: .minute()),
            options: .discreteAverage, from: weekAgo, to: now)

        snapshot = HealthSnapshot(
            generatedAt: now, metrics: metrics, sleep: sleep,
            workouts: workouts, dailySteps: dailySteps,
            dailyHRV: dailyHRV, dailyRestingHeartRate: dailyResting)
        autoBackupIfEnabled()
    }

    // MARK: Queries

    /// Executes a query behind the gate and the NSException
    /// boundary. Returns false when blocked or rejected, so the
    /// caller resumes its continuation with an empty result
    /// instead of hanging or crashing.
    @discardableResult
    private func execute(_ query: HKQuery) -> Bool {
        guard let store = gatedStore() else { return false }
        let exception = GXEntitlementsReader.catchException {
            store.execute(query)
        }
        if let exception {
            errorText = HealthAccessGate.exceptionText(
                name: exception.name.rawValue, reason: exception.reason)
            return false
        }
        return true
    }


    private func todaySum(_ identifier: HKQuantityTypeIdentifier, unit: HKUnit,
                          from: Date, to: Date) async -> Double? {
        guard let type = HKObjectType.quantityType(forIdentifier: identifier) else {
            return nil
        }
        let predicate = HKQuery.predicateForSamples(withStart: from, end: to)
        return await withCheckedContinuation { continuation in
            let once = HealthResumeOnce<Double?> { continuation.resume(returning: $0) }
            let query = HKStatisticsQuery(
                quantityType: type, quantitySamplePredicate: predicate,
                options: .cumulativeSum) { _, statistics, _ in
                once.resume(statistics?.sumQuantity()?.doubleValue(for: unit))
            }
            if !execute(query) { once.resume(nil) }
        }
    }

    private func latest(_ kind: HealthMetricKind,
                        identifier: HKQuantityTypeIdentifier,
                        unit: HKUnit) async -> HealthMetricValue {
        guard let type = HKObjectType.quantityType(forIdentifier: identifier) else {
            return HealthMetricValue(kind: kind, value: nil)
        }
        let sample: HKQuantitySample? = await withCheckedContinuation { continuation in
            let once = HealthResumeOnce<HKQuantitySample?> { continuation.resume(returning: $0) }
            let sort = NSSortDescriptor(key: HKSampleSortIdentifierEndDate,
                                        ascending: false)
            let query = HKSampleQuery(sampleType: type, predicate: nil,
                                      limit: 1, sortDescriptors: [sort]) {
                _, samples, _ in
                once.resume(samples?.first as? HKQuantitySample)
            }
            if !execute(query) { once.resume(nil) }
        }
        guard let sample else { return HealthMetricValue(kind: kind, value: nil) }
        var value = sample.quantity.doubleValue(for: unit)
        if kind == .oxygenSaturation { value *= 100 }
        return HealthMetricValue(
            kind: kind, value: value, date: sample.endDate,
            sourceName: sample.sourceRevision.source.name,
            isWatchSource: HealthSourceAttribution.isWatchSource(
                sourceName: sample.sourceRevision.source.name,
                deviceModel: sample.device?.model,
                bundleIdentifier: sample.sourceRevision.source.bundleIdentifier))
    }

    private func latestBloodPressure() async -> HealthMetricValue {
        guard let type = HKObjectType.correlationType(forIdentifier: .bloodPressure)
        else { return HealthMetricValue(kind: .bloodPressure, value: nil) }
        let correlation: HKCorrelation? = await withCheckedContinuation { continuation in
            let once = HealthResumeOnce<HKCorrelation?> { continuation.resume(returning: $0) }
            let sort = NSSortDescriptor(key: HKSampleSortIdentifierEndDate,
                                        ascending: false)
            let query = HKSampleQuery(sampleType: type, predicate: nil,
                                      limit: 1, sortDescriptors: [sort]) {
                _, samples, _ in
                once.resume(samples?.first as? HKCorrelation)
            }
            if !execute(query) { once.resume(nil) }
        }
        guard let correlation else {
            return HealthMetricValue(kind: .bloodPressure, value: nil)
        }
        func component(_ identifier: HKQuantityTypeIdentifier) -> Double? {
            guard let quantityType = HKObjectType.quantityType(forIdentifier: identifier)
            else { return nil }
            return correlation.objects(for: quantityType)
                .compactMap { $0 as? HKQuantitySample }
                .first?.quantity.doubleValue(for: HKUnit.millimeterOfMercury())
        }
        return HealthMetricValue(
            kind: .bloodPressure,
            value: component(.bloodPressureSystolic),
            secondaryValue: component(.bloodPressureDiastolic),
            date: correlation.endDate,
            sourceName: correlation.sourceRevision.source.name,
            isWatchSource: HealthSourceAttribution.isWatchSource(
                sourceName: correlation.sourceRevision.source.name,
                deviceModel: correlation.device?.model,
                bundleIdentifier: correlation.sourceRevision.source.bundleIdentifier))
    }

    private func sleepStages(from: Date, to: Date) async -> HealthSleepStages {
        guard let type = HKObjectType.categoryType(forIdentifier: .sleepAnalysis)
        else { return HealthSleepStages() }
        let samples: [HKCategorySample] = await withCheckedContinuation { continuation in
            let once = HealthResumeOnce<[HKCategorySample]> { continuation.resume(returning: $0) }
            let predicate = HKQuery.predicateForSamples(withStart: from, end: to)
            let query = HKSampleQuery(sampleType: type, predicate: predicate,
                                      limit: HKObjectQueryNoLimit,
                                      sortDescriptors: nil) { _, samples, _ in
                once.resume((samples as? [HKCategorySample]) ?? [])
            }
            if !execute(query) { once.resume([]) }
        }
        var stages = HealthSleepStages()
        for sample in samples {
            let minutes = sample.endDate.timeIntervalSince(sample.startDate) / 60
            guard minutes > 0 else { continue }
            switch HKCategoryValueSleepAnalysis(rawValue: sample.value) {
            case .inBed: stages.inBedMinutes += minutes
            case .asleepCore: stages.coreMinutes += minutes
            case .asleepDeep: stages.deepMinutes += minutes
            case .asleepREM: stages.remMinutes += minutes
            case .awake: stages.awakeMinutes += minutes
            case .asleepUnspecified: stages.unspecifiedMinutes += minutes
            default: break
            }
        }
        return stages
    }

    private func recentWorkouts(from: Date) async -> [HealthWorkoutSummary] {
        let predicate = HKQuery.predicateForSamples(withStart: from, end: Date())
        let workouts: [HKWorkout] = await withCheckedContinuation { continuation in
            let once = HealthResumeOnce<[HKWorkout]> { continuation.resume(returning: $0) }
            let sort = NSSortDescriptor(key: HKSampleSortIdentifierStartDate,
                                        ascending: false)
            let query = HKSampleQuery(sampleType: HKObjectType.workoutType(),
                                      predicate: predicate, limit: 10,
                                      sortDescriptors: [sort]) { _, samples, _ in
                once.resume((samples as? [HKWorkout]) ?? [])
            }
            if !execute(query) { once.resume([]) }
        }
        return workouts.map { workout in
            HealthWorkoutSummary(
                activityName: Self.workoutName(workout.workoutActivityType),
                start: workout.startDate,
                durationMinutes: workout.duration / 60,
                energyKcal: workout.totalEnergyBurned?
                    .doubleValue(for: .kilocalorie()),
                distanceKm: workout.totalDistance.map {
                    $0.doubleValue(for: .meter()) / 1000
                },
                isWatchSource: HealthSourceAttribution.isWatchSource(
                    sourceName: workout.sourceRevision.source.name,
                    deviceModel: workout.device?.model,
                    bundleIdentifier: workout.sourceRevision.source.bundleIdentifier))
        }
    }

    private nonisolated static func workoutName(_ type: HKWorkoutActivityType) -> String {
        switch type {
        case .running: return LilaCopy.localized("跑步", "Running")
        case .walking: return LilaCopy.localized("步行", "Walking")
        case .cycling: return LilaCopy.localized("骑行", "Cycling")
        case .swimming: return LilaCopy.localized("游泳", "Swimming")
        case .traditionalStrengthTraining, .functionalStrengthTraining:
            return LilaCopy.localized("力量训练", "Strength Training")
        case .yoga: return LilaCopy.localized("瑜伽", "Yoga")
        case .hiking: return LilaCopy.localized("徒步", "Hiking")
        case .highIntensityIntervalTraining: return "HIIT"
        default: return LilaCopy.localized("锻炼", "Workout")
        }
    }

    private func dailySeries(_ identifier: HKQuantityTypeIdentifier, unit: HKUnit,
                             options: HKStatisticsOptions,
                             from: Date, to: Date) async -> [Double] {
        guard let type = HKObjectType.quantityType(forIdentifier: identifier) else {
            return []
        }
        let calendar = Calendar.current
        let anchor = calendar.startOfDay(for: from)
        var interval = DateComponents()
        interval.day = 1
        let predicate = HKQuery.predicateForSamples(withStart: anchor, end: to)
        let values: [Double] = await withCheckedContinuation { continuation in
            let once = HealthResumeOnce<[Double]> { continuation.resume(returning: $0) }
            let query = HKStatisticsCollectionQuery(
                quantityType: type, quantitySamplePredicate: predicate,
                options: options, anchorDate: anchor, intervalComponents: interval)
            query.initialResultsHandler = { _, collection, _ in
                var result: [Double] = []
                collection?.enumerateStatistics(from: anchor, to: to) { statistics, _ in
                    let quantity = options.contains(.cumulativeSum)
                        ? statistics.sumQuantity()
                        : statistics.averageQuantity()
                    // A missing day stays 0 and is filtered out by
                    // the baseline/trend rules, never averaged in.
                    result.append(quantity?.doubleValue(for: unit) ?? 0)
                }
                once.resume(result)
            }
            if !execute(query) { once.resume([]) }
        }
        return values
    }

    // MARK: Background sync (opt-in) + local auto-backup (opt-in)

    /// Registers observer queries + background delivery for the
    /// core types. Fails honestly when the certificate lacks the
    /// background-delivery entitlement — and REPORTS the failure
    /// through the return value so the caller can roll the
    /// toggle back (60000009: this used to only set errorText,
    /// leaving the switch and the persisted default ON while no
    /// observer query was ever registered — a fake switch that
    /// also retried, and failed, on every page entry).
    @discardableResult
    func setBackgroundSync(enabled: Bool) async -> Bool {
        UserDefaults.standard.set(enabled, forKey: HealthDefaultsKeys.backgroundSync)
        if let store = storeStorage {
            for query in observerQueries { store.stop(query) }
        }
        observerQueries = []
        guard enabled else { return true }
        guard HealthAccessGate.canUseBackgroundDelivery(
                healthDataAvailable: healthDataAvailable,
                entitlement: healthKitEntitlement,
                backgroundDelivery: backgroundDeliveryEntitlement),
              let store = gatedStore() else {
            errorText = LilaCopy.localized(
                "后台同步开启失败：证书无 HealthKit 或 background-delivery 权限（或无法确认），未调用健康数据",
                "Background sync failed: missing or unconfirmed HealthKit/background-delivery entitlement")
            UserDefaults.standard.set(false, forKey: HealthDefaultsKeys.backgroundSync)
            return false
        }
        var types: [HKSampleType] = [HKObjectType.workoutType()]
        if let heartRate = HKObjectType.quantityType(forIdentifier: .heartRate) {
            types.append(heartRate)
        }
        if let steps = HKObjectType.quantityType(forIdentifier: .stepCount) {
            types.append(steps)
        }
        if let sleep = HKObjectType.categoryType(forIdentifier: .sleepAnalysis) {
            types.append(sleep)
        }
        for type in types {
            let failure: String? = await withCheckedContinuation { continuation in
                let once = HealthResumeOnce<String?> { continuation.resume(returning: $0) }
                let exception = GXEntitlementsReader.catchException {
                    store.enableBackgroundDelivery(for: type, frequency: .hourly) {
                        _, error in once.resume(error?.localizedDescription)
                    }
                }
                if let exception {
                    once.resume(HealthAccessGate.exceptionText(
                        name: exception.name.rawValue, reason: exception.reason))
                }
            }
            if let failure {
                errorText = String(format: LilaCopy.localized(
                    "后台同步开启失败：%@（需要证书含 background-delivery 权限）",
                    "Background sync failed: %@ (needs background-delivery entitlement)"),
                    failure)
                // Roll the persisted state back too: some types
                // may already be registered, so stop them rather
                // than leave a half-on state behind.
                for query in observerQueries { store.stop(query) }
                observerQueries = []
                UserDefaults.standard.set(false, forKey: HealthDefaultsKeys.backgroundSync)
                return false
            }
            let query = HKObserverQuery(sampleType: type, predicate: nil) {
                [weak self] _, completion, _ in
                Task { @MainActor in
                    await self?.load()
                    completion()
                }
            }
            observerQueries.append(query)
            execute(query)
        }
        return true
    }

    /// Runs the auto-backup check immediately (used when the
    /// user flips the toggle on: it used to take effect only
    /// after the next full load).
    func autoBackupNow() { autoBackupIfEnabled() }

    private func autoBackupIfEnabled() {
        let enabled = UserDefaults.standard.bool(forKey: HealthDefaultsKeys.autoBackup)
        guard HealthExport.shouldAutoBackup(enabled: enabled,
                                            hasSnapshot: snapshot != nil),
              let snapshot,
              let data = try? HealthExport.jsonData(snapshot) else { return }
        do {
            let directory = try FileManager.default.url(
                for: .documentDirectory, in: .userDomainMask,
                appropriateFor: nil, create: true)
                .appendingPathComponent("HealthBackup", isDirectory: true)
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true)
            let file = directory.appendingPathComponent("health-latest.json")
            try data.write(to: file, options: .atomic)
            lastBackupText = String(format: LilaCopy.localized(
                "本机备份已更新：%@", "Local backup updated: %@"),
                snapshot.generatedAt.formatted(date: .abbreviated, time: .shortened))
        } catch {
            lastBackupText = String(format: LilaCopy.localized(
                "本机备份失败：%@", "Local backup failed: %@"),
                error.localizedDescription)
        }
    }
}

// MARK: - Page

private struct HealthExportDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json, .commaSeparatedText] }
    let data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

struct HealthCenterView: View {
    @StateObject private var model = HealthCenterModel()
    @AppStorage(HealthDefaultsKeys.autoBackup) private var autoBackup = false
    @AppStorage(HealthDefaultsKeys.backgroundSync) private var backgroundSync = false
    @State private var exporting = false
    @State private var exportDocument: HealthExportDocument?
    @State private var exportType: UTType = .json

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: LilaSpacing.large) {
                detectionCard
                if let recovery = model.recovery { recoveryCard(recovery) }
                ForEach(HealthMetricGroup.allCases, id: \.self) { group in
                    groupCard(group)
                }
                sleepCard
                workoutCard
                watchCard
                dataCard
                Text(HealthCopy.disclaimer)
                    .font(.footnote)
                    .foregroundStyle(LilaColors.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(LilaSpacing.large)
            .lilaContentWidth()
        }
        .lilaPageBackground()
        .navigationTitle(LilaCopy.localized("健康中心", "Health Center"))
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await model.detect()
            // Auto-load only behind the gate with authorization
            // already finished; opening the page otherwise makes
            // no HealthKit call at all (58000049 crash fix).
            if HealthAccessGate.shouldAutoLoad(
                healthDataAvailable: model.healthDataAvailable,
                entitlement: model.healthKitEntitlement,
                requestStatus: model.requestStatus) {
                await model.load()
            }
            if backgroundSync {
                // Same rollback as the toggle handler: a state
                // persisted by an older build must not keep
                // retrying (and showing ON) when it cannot work.
                let ok = await model.setBackgroundSync(enabled: true)
                if !ok { backgroundSync = false }
            }
        }
        .fileExporter(isPresented: $exporting, document: exportDocument,
                      contentType: exportType,
                      defaultFilename: "LilaShift-Health") { _ in
            exportDocument = nil
        }
    }

    // MARK: Cards

    private var detectionCard: some View {
        LilaGlassCard {
            VStack(alignment: .leading, spacing: LilaSpacing.small) {
                HStack {
                    LilaSectionHeader(title: LilaCopy.localized("自动检测", "Auto Check"))
                    Spacer()
                    if model.loading { ProgressView().controlSize(.small) }
                    Button {
                        Task {
                            await model.detect()
                            if HealthAccessGate.shouldAutoLoad(
                                healthDataAvailable: model.healthDataAvailable,
                                entitlement: model.healthKitEntitlement,
                                requestStatus: model.requestStatus) {
                                await model.load()
                            }
                        }
                    } label: {
                        Label(LilaCopy.localized("重新检测", "Re-check"),
                              systemImage: "arrow.clockwise")
                            .font(.subheadline)
                            .frame(minHeight: LilaSpacing.minTapTarget)
                    }
                    .accessibilityIdentifier("health-recheck")
                }
                row(LilaCopy.localized("HealthKit", "HealthKit"),
                    model.healthDataAvailable
                        ? LilaCopy.localized("本机可用", "Available")
                        : HealthItemStatus.unavailable.label)
                row(LilaCopy.localized("证书健康权限", "HealthKit Entitlement"),
                    entitlementText(model.healthKitEntitlement))
                row(LilaCopy.localized("后台投递权限", "Background Delivery"),
                    entitlementText(model.backgroundDeliveryEntitlement))
                row("Apple Watch", watchText)
                row(LilaCopy.localized("读取授权", "Read Authorization"),
                    authorizationText)
                if let errorText = model.errorText {
                    Text(errorText)
                        .font(.subheadline)
                        .foregroundStyle(LilaColors.error)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button {
                    Task { await model.requestAuthorizationAndLoad() }
                } label: {
                    Label(LilaCopy.localized("授权并读取健康数据",
                                             "Authorize and Read Health Data"),
                          systemImage: "heart.text.square.fill")
                        .frame(maxWidth: .infinity, minHeight: LilaSpacing.minTapTarget)
                }
                .buttonStyle(LilaAuroraPrimaryButtonStyle())
                .disabled(!model.healthDataAvailable
                          || model.healthKitEntitlement != true)
                .accessibilityIdentifier("health-authorize")
                if model.detected, model.healthKitEntitlement != true {
                    Text(HealthAccessGate.blockedText(
                        entitlement: model.healthKitEntitlement))
                        .font(.footnote)
                        .foregroundStyle(LilaColors.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .accessibilityIdentifier("health-detection-card")
    }

    private func recoveryCard(_ recovery: HealthRecoveryScore) -> some View {
        LilaGlassCard {
            VStack(alignment: .leading, spacing: LilaSpacing.small) {
                LilaSectionHeader(title: LilaCopy.localized(
                    "恢复趋势评分", "Recovery Trend Score"))
                HStack(alignment: .firstTextBaseline, spacing: LilaSpacing.small) {
                    Text("\(recovery.score)")
                        .font(.largeTitle.weight(.bold).monospacedDigit())
                        .foregroundStyle(LilaColors.ink)
                    Text("/ 100 · \(recovery.level)")
                        .font(.headline)
                        .foregroundStyle(LilaColors.muted)
                }
                ForEach(recovery.reasons, id: \.self) { reason in
                    Text(reason).font(.subheadline).foregroundStyle(LilaColors.muted)
                }
                if let snapshot = model.snapshot {
                    row(LilaCopy.localized("近 7 日步数趋势", "7-Day Steps Trend"),
                        HealthTrend.direction(snapshot.dailySteps).label)
                    row(LilaCopy.localized("近 7 日 HRV 趋势", "7-Day HRV Trend"),
                        HealthTrend.direction(snapshot.dailyHRV).label)
                }
            }
        }
    }

    private func groupCard(_ group: HealthMetricGroup) -> some View {
        LilaGlassCard {
            VStack(alignment: .leading, spacing: LilaSpacing.small) {
                LilaSectionHeader(title: group.title)
                ForEach(HealthMetricKind.allCases.filter { $0.group == group },
                        id: \.self) { kind in
                    metricRow(kind)
                }
            }
        }
    }

    private func metricRow(_ kind: HealthMetricKind) -> some View {
        let metric = model.snapshot?.value(for: kind)
        let status = model.status(for: kind)
        return HStack(alignment: .top, spacing: LilaSpacing.medium) {
            Image(systemName: kind.symbol)
                .foregroundStyle(LilaColors.brand)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(kind.title).font(.subheadline).foregroundStyle(LilaColors.ink)
                Text(status.label)
                    .font(.caption)
                    .foregroundStyle(status == .hasData
                                     ? LilaColors.success : LilaColors.muted)
                if let metric, metric.isWatchSource {
                    Text(LilaCopy.localized("来源：Apple Watch", "Source: Apple Watch"))
                        .font(.caption)
                        .foregroundStyle(LilaColors.muted)
                } else if let source = metric?.sourceName, metric?.value != nil {
                    Text(String(format: LilaCopy.localized("来源：%@", "Source: %@"),
                                source))
                        .font(.caption)
                        .foregroundStyle(LilaColors.muted)
                }
            }
            Spacer(minLength: 0)
            Text(metric?.displayText ?? LilaCopy.localized("未读取", "Not read"))
                .font(.subheadline.weight(.medium).monospacedDigit())
                .foregroundStyle(LilaColors.ink)
        }
        .accessibilityIdentifier("health-metric-\(kind.rawValue)")
    }

    private var sleepCard: some View {
        LilaGlassCard {
            VStack(alignment: .leading, spacing: LilaSpacing.small) {
                LilaSectionHeader(title: LilaCopy.localized(
                    "睡眠分期（近 24 小时）", "Sleep Stages (Last 24 h)"))
                if let sleep = model.snapshot?.sleep, sleep.hasData {
                    row(LilaCopy.localized("核心睡眠", "Core"), minutesText(sleep.coreMinutes))
                    row(LilaCopy.localized("深睡", "Deep"), minutesText(sleep.deepMinutes))
                    row("REM", minutesText(sleep.remMinutes))
                    row(LilaCopy.localized("清醒", "Awake"), minutesText(sleep.awakeMinutes))
                    row(LilaCopy.localized("卧床", "In Bed"), minutesText(sleep.inBedMinutes))
                } else {
                    Text(model.status(for: .sleep).label)
                        .font(.subheadline).foregroundStyle(LilaColors.muted)
                }
            }
        }
    }

    private var workoutCard: some View {
        LilaGlassCard {
            VStack(alignment: .leading, spacing: LilaSpacing.small) {
                LilaSectionHeader(title: LilaCopy.localized(
                    "锻炼（近 7 天）", "Workouts (Last 7 Days)"))
                if let workouts = model.snapshot?.workouts, !workouts.isEmpty {
                    ForEach(Array(workouts.enumerated()), id: \.offset) { _, workout in
                        HStack(alignment: .top, spacing: LilaSpacing.medium) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(workout.activityName)
                                    .font(.subheadline).foregroundStyle(LilaColors.ink)
                                Text(workout.start.formatted(
                                    date: .abbreviated, time: .shortened)
                                     + (workout.isWatchSource
                                        ? LilaCopy.localized(" · Apple Watch", " · Apple Watch")
                                        : ""))
                                    .font(.caption).foregroundStyle(LilaColors.muted)
                            }
                            Spacer(minLength: 0)
                            Text(workoutText(workout))
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(LilaColors.ink)
                        }
                    }
                } else {
                    Text(model.status(for: .workout).label)
                        .font(.subheadline).foregroundStyle(LilaColors.muted)
                }
            }
        }
    }

    private var watchCard: some View {
        LilaGlassCard {
            VStack(alignment: .leading, spacing: LilaSpacing.small) {
                LilaSectionHeader(title: LilaCopy.localized(
                    "Apple Watch 方案", "Apple Watch Plan"))
                row(LilaCopy.localized("配对状态", "Pairing"), watchText)
                ForEach(HealthWatchSchemes.all) { scheme in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: LilaSpacing.small) {
                            Text(scheme.title)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(LilaColors.ink)
                            Text(scheme.feasibility == .available
                                 ? LilaCopy.localized("可用", "Available")
                                 : LilaCopy.localized("签名受限", "Signing-limited"))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(scheme.feasibility == .available
                                                 ? LilaColors.success
                                                 : LilaColors.warning)
                        }
                        Text(scheme.detail)
                            .font(.footnote)
                            .foregroundStyle(LilaColors.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    private var dataCard: some View {
        LilaGlassCard {
            VStack(alignment: .leading, spacing: LilaSpacing.small) {
                LilaSectionHeader(title: LilaCopy.localized(
                    "数据导出与同步", "Export & Sync"))
                Toggle(LilaCopy.localized(
                    "本机自动备份（用户主动开启）", "Local auto-backup (opt-in)"),
                       isOn: $autoBackup)
                    .accessibilityIdentifier("health-auto-backup")
                    .onChange(of: autoBackup) { _, enabled in
                        if enabled { model.autoBackupNow() }
                    }
                if let lastBackupText = model.lastBackupText {
                    Text(lastBackupText).font(.footnote)
                        .foregroundStyle(LilaColors.muted)
                }
                Toggle(LilaCopy.localized(
                    "后台同步（用户主动开启）", "Background sync (opt-in)"),
                       isOn: $backgroundSync)
                    .accessibilityIdentifier("health-background-sync")
                    .onChange(of: backgroundSync) { _, enabled in
                        Task {
                            // Roll the switch back when enabling
                            // fails (60000009): the persisted
                            // default is already reverted by the
                            // model; without this the switch itself
                            // kept showing ON.
                            let ok = await model.setBackgroundSync(enabled: enabled)
                            if enabled && !ok { backgroundSync = false }
                        }
                    }
                Text(HealthCopy.backgroundSyncDeclaration)
                    .font(.footnote)
                    .foregroundStyle(LilaColors.muted)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: LilaSpacing.medium) {
                    Button(LilaCopy.localized("导出 JSON 备份", "Export JSON")) {
                        export(as: .json)
                    }
                    .buttonStyle(LilaAuroraSecondaryButtonStyle())
                    .disabled(model.snapshot == nil)
                    Button(LilaCopy.localized("导出 CSV", "Export CSV")) {
                        export(as: .commaSeparatedText)
                    }
                    .buttonStyle(LilaAuroraSecondaryButtonStyle())
                    .disabled(model.snapshot == nil)
                }
            }
        }
    }

    // MARK: Helpers

    private func export(as type: UTType) {
        guard let snapshot = model.snapshot else { return }
        let data: Data?
        if type == .json {
            data = try? HealthExport.jsonData(snapshot)
        } else {
            data = HealthExport.csvText(snapshot).data(using: .utf8)
        }
        guard let data else { return }
        exportDocument = HealthExportDocument(data: data)
        exportType = type
        exporting = true
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: LilaSpacing.medium) {
            Text(label)
                .font(.subheadline)
                .foregroundStyle(LilaColors.muted)
                .frame(width: 132, alignment: .leading)
            Text(value)
                .font(.subheadline)
                .foregroundStyle(LilaColors.ink)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }

    private func entitlementText(_ value: Bool?) -> String {
        switch value {
        case .some(true): return LilaCopy.localized("有", "Present")
        case .some(false): return LilaCopy.localized("无", "Missing")
        case .none: return LilaCopy.localized("无法确认（签名信息未读取到）", "Unknown")
        }
    }

    private var watchText: String {
        switch model.watchPaired {
        case .some(true):
            return LilaCopy.localized("已配对（数据经 HealthKit 读取）", "Paired")
        case .some(false): return LilaCopy.localized("未配对", "Not paired")
        case .none: return LilaCopy.localized("无法确认", "Unknown")
        }
    }

    private var authorizationText: String {
        switch model.requestStatus {
        case .shouldRequest:
            return LilaCopy.localized("尚未授权，点下方按钮授权", "Not yet authorized")
        case .unnecessary:
            return LilaCopy.localized("已完成授权流程（逐项状态见下）", "Authorization done")
        case .unknown, .none:
            return LilaCopy.localized("无法确认", "Unknown")
        }
    }

    private func minutesText(_ minutes: Double) -> String {
        String(format: LilaCopy.localized("%.0f 分钟", "%.0f min"), minutes)
    }

    private func workoutText(_ workout: HealthWorkoutSummary) -> String {
        var parts = [String(format: LilaCopy.localized("%.0f 分钟", "%.0f min"),
                            workout.durationMinutes)]
        if let energy = workout.energyKcal {
            parts.append(String(format: "%.0f kcal", energy))
        }
        if let distance = workout.distanceKm {
            parts.append(String(format: "%.1f km", distance))
        }
        return parts.joined(separator: " · ")
    }
}
