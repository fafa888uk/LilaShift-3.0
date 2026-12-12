// SPDX-License-Identifier: GPL-3.0-only
// Session-level effectiveness confirmation (audit U-14).
//
// THE RULE
// --------
// Tunnel up ≠ simulation working. A DVT `set` returning
// success only proves the DVT call succeeded; it does not
// prove `locationd` adopted the coordinate, and it certainly
// does not prove Apple Maps' blue dot moved (GeoPort Desktop
// has a public iOS 27 report of exactly that gap, issue #195).
//
// WHAT THIS DOES
// --------------
// After `set`, it asks the device's OWN CoreLocation for one
// reading and checks two things:
//   1. the reported coordinate is within 100 m of the requested
//      one, and
//   2. the reading is flagged `isSimulatedBySoftware`.
// Both must hold for `.confirmed`. Anything else is
// `.unconfirmed` with a specific reason — never a silent pass.
//
// WHAT IT DOES NOT PROVE
// ----------------------
// This confirms that `locationd` delivers the simulated
// coordinate to LilaShift's own `CLLocationManager`. It does
// NOT prove Apple Maps, Find My, or any other app follows it.
// Only the user seeing the blue dot move proves that, and the
// UI must say so (`DVTStrings.Honesty.mapNotProof`). A
// `.confirmed` result must never be rendered as "the map has
// moved".
//
// DEPENDENCY
// ----------
// Needs location permission (WhenInUse is enough for the
// one-shot read). The two `NSLocation*` descriptions are
// already in `Configuration/App-Info.plist` (they predate the
// DVT port); if the user denies permission the result is
// `.unconfirmed(.authorizationDenied)` — an honest state, not
// an error thrown at the session.
import Foundation
import CoreLocation

/// One location reading, as the confirmation needs it.
struct DVTLocationReading: Sendable {
    let latitude: Double
    let longitude: Double
    let isSimulatedBySoftware: Bool
    let timestamp: Date
}

/// Supplies one current reading. The live implementation wraps
/// `CLLocationManager`; tests substitute a fake.
protocol DVTLocationReadingProvider: Sendable {
    func currentReading(timeout: TimeInterval) async throws -> DVTLocationReading
}

/// Why a confirmation could not confirm.
enum DVTConfirmationFailure: String, Sendable {
    /// No reading arrived within the timeout.
    case timedOut
    /// CoreLocation returned an error (e.g. location services
    /// off, no fix available).
    case locationUnavailable
    /// A reading arrived, but it is NOT flagged simulated —
    /// the device is reporting its real position (or a stale
    /// fix) instead of the simulated one.
    case notSimulated
    /// A reading arrived and IS simulated, but its coordinate
    /// is further than the tolerance from the requested one.
    case coordinateMismatch
    /// Location permission denied / restricted.
    case authorizationDenied
}

/// The confirmation outcome. `.confirmed` means the device's
/// own location pipeline is delivering the simulated
/// coordinate right now. `.unconfirmed` means "not proven" —
/// the session may still be live; the UI must show the
/// distinction and offer a retry / Maps check.
enum DVTConfirmation: Sendable, Equatable {
    case confirmed
    case unconfirmed(DVTConfirmationFailure)
}

/// Confirms (or fails to confirm) that the simulated coordinate
/// is being delivered, using one own-app location reading.
enum DVTSessionConfirmation {
    /// Tolerance for "the reported coordinate is the requested
    /// one": 100 m. Simulated coordinates are normally exact;
    /// the tolerance absorbs fix noise, never a different place.
    static let coordinateToleranceMeters: Double = 100

    static func confirm(
        requestedLatitude: Double,
        requestedLongitude: Double,
        provider: any DVTLocationReadingProvider,
        timeout: TimeInterval = DVTTimeouts.confirmation
    ) async -> DVTConfirmation {
        let reading: DVTLocationReading
        do {
            reading = try await provider.currentReading(timeout: timeout)
        } catch let error as DVTConfirmationError {
            switch error {
            case .authorizationDenied: return .unconfirmed(.authorizationDenied)
            case .timedOut: return .unconfirmed(.timedOut)
            case .locationUnavailable: return .unconfirmed(.locationUnavailable)
            }
        } catch {
            return .unconfirmed(.locationUnavailable)
        }
        // Core Location can return a cached sample from before suspension.
        guard abs(reading.timestamp.timeIntervalSinceNow) <= 15 else {
            return .unconfirmed(.locationUnavailable)
        }
        guard reading.isSimulatedBySoftware else {
            return .unconfirmed(.notSimulated)
        }
        let distance = haversineMeters(
            fromLatitude: requestedLatitude, fromLongitude: requestedLongitude,
            toLatitude: reading.latitude, toLongitude: reading.longitude)
        guard distance <= coordinateToleranceMeters else {
            return .unconfirmed(.coordinateMismatch)
        }
        return .confirmed
    }

    /// Haversine distance in metres. Pure function, unit-tested.
    static func haversineMeters(
        fromLatitude: Double, fromLongitude: Double,
        toLatitude: Double, toLongitude: Double
    ) -> Double {
        let earthRadius = 6_371_000.0
        let lat1 = fromLatitude * .pi / 180
        let lat2 = toLatitude * .pi / 180
        let dLat = (toLatitude - fromLatitude) * .pi / 180
        let dLon = (toLongitude - fromLongitude) * .pi / 180
        let a = sin(dLat / 2) * sin(dLat / 2)
            + cos(lat1) * cos(lat2) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * earthRadius * asin(min(1, sqrt(a)))
    }
}

/// Errors from the live location provider, mapped to
/// `DVTConfirmationFailure` by `confirm`.
enum DVTConfirmationError: Error, Sendable {
    case authorizationDenied
    case timedOut
    case locationUnavailable
}

// MARK: - Live provider (CoreLocation one-shot read)

/// One-shot `CLLocationManager` read. The manager and its
/// delegate are created and used on the main actor (CoreLocation
/// delivers delegate callbacks on the creating thread's run
/// loop); the timeout race runs outside it. If the authorization
/// dialog is showing and the user never answers, the timeout
/// wins and the continuation is abandoned (documented leak of
/// one continuation per abandoned request — the same trade-off
/// the FFI timeout has; the request itself is left to finish
/// harmlessly in the background).
final class DVTCoreLocationReadingProvider: DVTLocationReadingProvider {
    func currentReading(timeout: TimeInterval) async throws -> DVTLocationReading {
        // MECHANISM (Tests #564): the timeout is a dispatch
        // timer that resumes the continuation itself. A
        // task-group race against a sleep task does NOT bound
        // this call — the group waits for its stuck child even
        // after `cancelAll()`, and `readOnce()` can wait forever
        // (e.g. the user never answers the authorization
        // dialog, so `waitForAuthorizationChange()` never
        // resumes). The abandoned read keeps running detached;
        // its late result is discarded, and the delegate
        // continuation leak documented on the provider class
        // still applies to that abandoned request.
        try await withCheckedThrowingContinuation { continuation in
            let once = DVTResumeGuard()
            let task = Task {
                do {
                    let reading = try await self.readOnce()
                    if once.take() { continuation.resume(returning: reading) }
                } catch {
                    if once.take() { continuation.resume(throwing: error) }
                }
            }
            let timer = DispatchWorkItem {
                if once.take() {
                    task.cancel()
                    continuation.resume(throwing: DVTConfirmationError.timedOut)
                }
            }
            DispatchQueue.global(qos: .userInitiated).asyncAfter(
                deadline: .now() + timeout, execute: timer)
        }
    }

    @MainActor
    private func readOnce() async throws -> DVTLocationReading {
        let manager = CLLocationManager()
        let delegate = DVTLocationProbeDelegate()
        manager.delegate = delegate
        switch manager.authorizationStatus {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
            await delegate.waitForAuthorizationChange()
            guard manager.authorizationStatus == .authorizedWhenInUse
                || manager.authorizationStatus == .authorizedAlways else {
                throw DVTConfirmationError.authorizationDenied
            }
        case .authorizedWhenInUse, .authorizedAlways:
            break
        default:
            throw DVTConfirmationError.authorizationDenied
        }
        manager.desiredAccuracy = kCLLocationAccuracyBest
        let location = try await delegate.requestLocation(using: manager)
        let simulated = location.sourceInformation?.isSimulatedBySoftware ?? false
        return DVTLocationReading(
            latitude: location.coordinate.latitude,
            longitude: location.coordinate.longitude,
            isSimulatedBySoftware: simulated,
            timestamp: location.timestamp)
    }
}

/// The delegate that bridges CoreLocation callbacks to
/// continuations. Retained by the in-flight `readOnce` frame
/// (the manager holds it weakly, so the frame's strong
/// reference is what keeps it alive).
private final class DVTLocationProbeDelegate: NSObject, CLLocationManagerDelegate {
    private var locationContinuation: CheckedContinuation<CLLocation, Error>?
    private var authorizationContinuation: CheckedContinuation<Void, Never>?

    func requestLocation(using manager: CLLocationManager) async throws -> CLLocation {
        try await withCheckedThrowingContinuation { continuation in
            locationContinuation = continuation
            manager.requestLocation()
        }
    }

    func waitForAuthorizationChange() async {
        await withCheckedContinuation { continuation in
            authorizationContinuation = continuation
        }
    }

    func locationManager(
        _ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]
    ) {
        guard let location = locations.last else { return }
        locationContinuation?.resume(returning: location)
        locationContinuation = nil
    }

    func locationManager(
        _ manager: CLLocationManager, didFailWithError error: Error
    ) {
        locationContinuation?.resume(throwing: DVTConfirmationError.locationUnavailable)
        locationContinuation = nil
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        authorizationContinuation?.resume()
        authorizationContinuation = nil
    }
}
