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
        XCTAssertEqual(LibraryTab.watched, [.watching, .history])
        XCTAssertNil(shown(nil, later: 2), "it is in the row of what was kept")
        XCTAssertEqual(shown(nil, later: 2, history: 3), .history)
    }

    func testTheSecondRowHasTheListsWithSomethingInThem() {
        XCTAssertEqual(KeptList.filled(later: 0, saved: 0), [])
        XCTAssertEqual(KeptList.filled(later: 2, saved: 0), [.later])
        XCTAssertEqual(KeptList.filled(later: 0, saved: 1), [.saved])
        XCTAssertEqual(KeptList.filled(later: 2, saved: 1), [.later, .saved])
    }

    func testAPickedListStaysEmptyOrNot() {
        XCTAssertEqual(shown(.history, watching: 1, later: 2, history: 3), .history)
        XCTAssertEqual(shown(.watching, history: 3), .watching)
    }
}
