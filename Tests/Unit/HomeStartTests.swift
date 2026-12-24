import XCTest
@testable import PanuraPlayer

final class HomeStartTests: XCTestCase {
    private func start(
        newcomer: Bool = true, filmClosed: Bool = false, toResume: Int = 0, finishedAny: Bool = false,
        everCast: Bool = false
    ) -> HomeStart {
        HomeStart(
            newcomer: newcomer, filmClosed: filmClosed, toResume: toResume, finishedAny: finishedAny,
            everCast: everCast
        )
    }

    func testSomebodyNewSeesEverything() {
        let home = start()
        XCTAssertTrue(home.film)
        XCTAssertTrue(home.phone)
        XCTAssertTrue(home.tv)
    }

    func testTheFilmGoesOnceClosedOrOnceSomethingPlayed() {
        XCTAssertFalse(start(filmClosed: true).film)
        XCTAssertFalse(start(toResume: 1).film)
        XCTAssertFalse(start(finishedAny: true).film)
        XCTAssertFalse(start(newcomer: false).film)
    }

    func testNothingIsOfferedToAFullHome() {
        let home = start(newcomer: false, toResume: 3)
        XCTAssertFalse(home.phone)
        XCTAssertFalse(home.tv)
        XCTAssertTrue(start(newcomer: false, toResume: 2).phone)
    }

    func testTheWayToATVGoesOnceItIsKnown() {
        XCTAssertFalse(start(everCast: true).tv)
        XCTAssertTrue(start(everCast: true).phone)
    }
}
