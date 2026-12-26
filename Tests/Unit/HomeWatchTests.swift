import XCTest
@testable import PanuraPlayer

/// The one row on Home for what is being watched, put aside and finished.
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
        XCTAssertNil(shown(.later), "no section with nothing in any of them")
        XCTAssertEqual(shown(nil, watching: 1, later: 2, history: 3), .watching)
        XCTAssertEqual(shown(nil, later: 2, history: 3), .later)
        XCTAssertEqual(shown(nil, history: 3), .history)
    }

    func testAPickedListStaysEmptyOrNot() {
        XCTAssertEqual(shown(.history, watching: 1, later: 2, history: 3), .history)
        XCTAssertEqual(shown(.watching, history: 3), .watching)
    }
}
