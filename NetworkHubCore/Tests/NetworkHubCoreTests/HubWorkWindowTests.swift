// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import XCTest
@testable import NetworkHubCore

final class HubWorkWindowTests: XCTestCase {
    private actor Activity {
        private var active = 0
        private var peak = 0
        private var started: [Int] = []

        func enter(_ input: Int) {
            started.append(input)
            active += 1
            peak = max(peak, active)
        }
        func leave() { active -= 1 }
        func snapshot() -> (peak: Int, active: Int, started: [Int]) { (peak, active, started) }
    }

    func testSlidingWindowRunsAllInputsWithinTheLimit() async {
        let activity = Activity()
        let inputs = Array(0..<40)
        let results = await HubWorkWindow.collect(inputs[...], limit: 3) { input in
            await activity.enter(input)
            await Task.yield()
            await activity.leave()
            return input
        }
        let observed = await activity.snapshot()
        XCTAssertEqual(results.sorted(), inputs)
        XCTAssertEqual(observed.started.count, inputs.count)
        XCTAssertLessThanOrEqual(observed.peak, 3)
        XCTAssertEqual(observed.active, 0)
    }

    func testFastCompletionRefillsSlotWithoutWaitingForSlowPeer() async {
        let peerStarted = expectation(description: "A replacement starts while its slow peer is pending")
        let inputs = [0, 1, 2]
        let task = Task {
            await HubWorkWindow.collect(inputs[...], limit: 2) { input in
                if input == 0 { try? await Task.sleep(for: .seconds(30)) }
                if input == 2 { peerStarted.fulfill() }
                return input
            }
        }
        await fulfillment(of: [peerStarted], timeout: 3)
        task.cancel()
        _ = await task.value
    }

    func testMidFlightCancellationCancelsChildrenAndDoesNotRefill() async {
        let activity = Activity()
        let running = expectation(description: "Initial window starts")
        running.expectedFulfillmentCount = 2
        let inputs = [0, 1, 2, 3]
        let task = Task {
            await HubWorkWindow.collect(inputs[...], limit: 2) { input in
                await activity.enter(input)
                if input < 2 { running.fulfill() }
                try? await Task.sleep(for: .seconds(30))
                await activity.leave()
                return input
            }
        }
        await fulfillment(of: [running], timeout: 3)
        task.cancel()
        _ = await task.value
        let observed = await activity.snapshot()
        XCTAssertEqual(observed.started.sorted(), [0, 1])
        XCTAssertEqual(observed.active, 0)
    }

    func testParsingAlreadyCanceledDoesNotAcceptData() async {
        let fixture = Data("trojan://fixture-password@node.example.test:443#Fixture".utf8)
        let caughtCancellation = await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            do {
                _ = try HubSubscriptionParser.parse(fixture)
                return false
            } catch is CancellationError {
                return true
            } catch {
                return false
            }
        }.value
        XCTAssertTrue(caughtCancellation)
    }
}
