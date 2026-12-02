// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import XCTest
@testable import NetworkHubCore

final class DNSMessageTests: XCTestCase {
    func testCompressedAddressAnswer() throws {
        let question = try HubDNSQuestion(domain: "Example.Test.", type: .a)
        var response = question.wire
        response[2] = 0x81
        response[3] = 0x80
        response[7] = 1
        response.append(contentsOf: [0xc0, 12, 0, 1, 0, 1, 0, 0, 1, 44, 0, 4, 192, 0, 2, 1])
        let reply = try question.response(response)
        XCTAssertEqual(reply.code, 0)
        XCTAssertEqual(reply.addresses, ["192.0.2.1"])
    }

    func testNegativeResponseAndMismatchedQuestion() throws {
        let question = try HubDNSQuestion(domain: "example.test", type: .aaaa)
        var response = question.wire
        response[2] = 0x81
        response[3] = 0x83
        XCTAssertEqual(try question.response(response).code, 3)
        response[13] = 65
        XCTAssertThrowsError(try question.response(response))
    }

    func testRejectsInvalidHostsAndCompressionCycles() throws {
        for host in ["", "a..test", "-x.test", "valid.test/path", "abc\n.test"] {
            XCTAssertThrowsError(try HubDNSQuestion(domain: host, type: .a))
        }
        let question = try HubDNSQuestion(domain: "example.test", type: .a)
        var response = Data([0, 0, 0x81, 0x80, 0, 1, 0, 0, 0, 0, 0, 0, 0xc0, 12, 0, 1, 0, 1])
        XCTAssertThrowsError(try question.response(response))
        response[2] |= 2
        XCTAssertThrowsError(try question.response(response))
    }
}
