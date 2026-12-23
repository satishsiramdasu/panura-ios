import XCTest
@testable import PanuraPlayer

/// What is a site worth a tile. Android's `MostVisitedTest`.
@MainActor
final class MostVisitedTests: XCTestCase {
    private func hosts(_ visits: HostVisit...) -> [String] { MostVisited.sites(visits).map(\.host) }

    func testFailedPagesLocalAddressesAndSearchEnginesAreLeftOut() {
        XCTAssertEqual(hosts(
            HostVisit(host: "gone.example", label: "Site not found", visits: 1),
            HostVisit(host: "192.168.1.20", label: "Router", visits: 80),
            HostVisit(host: "nas", label: "NAS", visits: 70),
            HostVisit(host: "nas.local", label: "NAS", visits: 60),
            HostVisit(host: "google.com", label: "Google", visits: 50),
            HostVisit(host: "archive.org", label: "Internet Archive", visits: 1)
        ), ["archive.org"])
    }

    /// Named after the day it was down, by an earlier version.
    func testASiteThatWasDownOnceGetsItsNameBack() {
        let sites = MostVisited.sites([HostVisit(host: "archive.org", label: "The site took too long", visits: 9)])
        XCTAssertEqual(sites.map(\.label), ["archive.org"])
    }

    func testAPhoneTwinCountsWithItsSite() {
        let sites = MostVisited.sites([
            HostVisit(host: "other.example", label: "Other", visits: 5),
            HostVisit(host: "example.com", label: "Example", visits: 2),
            HostVisit(host: "m.example.com", label: "Example", visits: 4),
        ])
        XCTAssertEqual(sites.map(\.host), ["m.example.com", "other.example"])
        XCTAssertEqual(sites.first?.visits, 6)
    }

    func testOnlyRealNetworkNamesAreLocal() {
        XCTAssertTrue(MostVisited.isLocal("10.0.0.4"))
        XCTAssertTrue(MostVisited.isLocal("fe80::1"))
        XCTAssertTrue(MostVisited.isLocal("tv.home.arpa"))
        XCTAssertFalse(MostVisited.isLocal("1.1.1.1.example"))
        XCTAssertFalse(MostVisited.isLocal("locals.com"))
    }

    /// The address is written down as the page starts to load, and taken back
    /// when it turns out not to answer.
    func testAPageThatWouldNotLoadIsNotAVisit() throws {
        let store = BrowsingStore.shared
        let url = try XCTUnwrap(URL(string: "https://gone-\(UUID().uuidString.lowercased()).example/film"))
        store.recordVisit(url: url, title: "")
        XCTAssertTrue(store.mostVisited.contains { $0.host == url.host })
        store.visitFailed(url: url)
        XCTAssertFalse(store.mostVisited.contains { $0.host == url.host })
        XCTAssertFalse(store.recentlyVisited.contains { $0.url == url.absoluteString })
    }
}
