import XCTest
@testable import PanuraPlayer

/// The one row on Home for what is being watched and what is finished.
@MainActor
final class HomeWatchTests: XCTestCase {
    private func shown(_ picked: LibraryTab?, watching: Int = 0, later: Int = 0, history: Int = 0) -> LibraryTab? {
        LibraryTab.onHome(picked: picked) {
            switch $0 {
            case .watching: return watching
            case .later: return later
            case .history: return history
            }
        }
    }

    func testTheFirstListWithSomethingInItIsShown() {
        XCTAssertNil(shown(nil))
        XCTAssertNil(shown(.history), "no section with nothing in either of them")
        XCTAssertEqual(shown(nil, watching: 1, later: 2, history: 3), .watching)
        XCTAssertEqual(shown(nil, history: 3), .history)
    }

    func testWatchLaterIsNotOneOfThem() {
        XCTAssertEqual(LibraryTab.tabs, [.watching, .history])
        XCTAssertNil(shown(nil, later: 2), "it has a section of its own")
        XCTAssertEqual(shown(nil, later: 2, history: 3), .history)
    }

    func testAPickedListStaysEmptyOrNot() {
        XCTAssertEqual(shown(.history, watching: 1, later: 2, history: 3), .history)
        XCTAssertEqual(shown(.watching, history: 3), .watching)
    }
}
