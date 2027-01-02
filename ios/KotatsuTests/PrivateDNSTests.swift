import Network
import XCTest
@testable import Kotatsu

/// Whether connections use the provider is tried in `LiveSiteTests`, with real sites.
final class PrivateDNSTests: XCTestCase {
    func testEveryProviderCanBeReachedWithoutLookingItUp() throws {
        XCTAssertNil(PrivateDNS.off.server)
        for provider in PrivateDNS.allCases where provider != .off {
            let server = try XCTUnwrap(provider.server)
            XCTAssertEqual(URL(string: server.url)?.scheme, "https")
            for address in server.addresses {
                XCTAssertTrue(IPv4Address(address) != nil || IPv6Address(address) != nil, address)
            }
        }
    }
}
