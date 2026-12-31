// SPDX-License-Identifier: AGPL-3.0-only
// `TargetLocation` kept for the DVT virtual-location page
// (GPX waypoint export). Ported verbatim from Reukix/Reloc
// v1.0.6 (`GestaltX/RelocPort/Core/NMEAGenerator.swift`);
// moved to `LilaShift/LocationShared/` when the Reloc MFi route
// retired (LilaShift 5.1.2 stage 2). The NMEA sentence
// generator itself (iAP2 accessory-GPS semantics) is deleted
// with the Reloc route.
import CoreLocation
import Foundation

public struct TargetLocation: Equatable, Sendable {
    public var latitude: Double
    public var longitude: Double
    public var altitude: Double
    public var speedKnots: Double
    public var courseDegrees: Double

    public init(
        latitude: Double,
        longitude: Double,
        altitude: Double = 10.0,
        speedKnots: Double = 0.0,
        courseDegrees: Double = 0.0
    ) {
        self.latitude = latitude
        self.longitude = longitude
        self.altitude = altitude
        self.speedKnots = speedKnots
        self.courseDegrees = courseDegrees
    }
}
