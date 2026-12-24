import XCTest
@testable import PanuraPlayer

final class SettingsSearchTests: XCTestCase {
    private func titles(_ query: String) -> [String] { SettingsIndex.matching(query).map(\.title) }

    func testAPageComesBeforeWhatIsOnIt() {
        XCTAssertEqual(titles("subtitles").first, "Subtitles")
        XCTAssertTrue(titles("subtitles").contains("Bold subtitles"))
    }

    func testEveryWordHasToBeThereInAnyOrder() {
        XCTAssertEqual(titles("skip double"), ["Double tap to skip"])
        XCTAssertTrue(titles("double nothing").isEmpty)
        XCTAssertTrue(titles("  ").isEmpty)
    }

    /// Found by what the answer says, and opened at that question.
    func testHelpIsSearchedByItsAnswers() throws {
        let hit = try XCTUnwrap(SettingsIndex.matching("dolby vision").first)
        XCTAssertEqual(hit.screen, .help)
        XCTAssertEqual(HelpEntry.all[try XCTUnwrap(hit.question)].question, hit.title)
    }

    /// Two of one name would be one row to SwiftUI.
    func testNothingIsListedTwice() {
        XCTAssertEqual(Set(SettingsIndex.hits.map(\.id)).count, SettingsIndex.hits.count)
    }
}
