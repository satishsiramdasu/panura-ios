import XCTest
@testable import PanuraPlayer

@MainActor
final class SearchEngineTests: XCTestCase {
    private func with(_ engine: SearchEngine?, _ body: () -> Void) {
        let before = UserDefaults.standard.string(forKey: SearchEngine.key)
        UserDefaults.standard.set(engine?.rawValue, forKey: SearchEngine.key)
        body()
        UserDefaults.standard.set(before, forKey: SearchEngine.key)
    }

    func testBraveUnlessSomebodyChoosesAnother() {
        with(nil) { XCTAssertEqual(SearchEngine.current, .brave) }
        with(.google) { XCTAssertEqual(SearchEngine.current, .google) }
    }

    func testAnAddressIsOpenedAndWordsAreSearched() {
        for (typed, opened) in [
            ("example.com", "https://example.com"), (" www.example.com/a?b=c ", "https://www.example.com/a?b=c"),
            ("httpbin.org/get", "https://httpbin.org/get"), ("192.168.1.5:8080", "https://192.168.1.5:8080"),
            ("http://nas:8096/web", "http://nas:8096/web"), ("http://localhost:3000", "http://localhost:3000"),
            ("HTTPS://Example.com", "HTTPS://Example.com"),
        ] { XCTAssertEqual(BrowserModel.normalize(typed).absoluteString, opened, typed) }
        for words in ["big buck bunny", "nas", "http", "http://", "what is example.com"] {
            XCTAssertEqual(BrowserModel.normalize(words), SearchEngine.current.results(for: words), words)
        }
    }

    func testAFrontPageIsNoPageToGoBackTo() {
        for engine in SearchEngine.allCases { XCTAssertTrue(SearchEngine.isFrontPage(engine.home), engine.label) }
        for address in [
            "https://www.google.com", "https://www.google.com/?gws_rd=ssl", "https://google.co.in/?zx=1",
            "https://www.google.com/webhp?hl=en", "https://search.brave.com", "https://bing.com/",
        ] { XCTAssertTrue(SearchEngine.isFrontPage(URL(string: address)!), address) }
        for address in [
            "https://www.google.com/search?q=film", "https://maps.google.com/", "https://example.com/",
            "https://notgoogle.com/", "https://duckduckgo.com/?q=film", "https://brave.com/",
        ] { XCTAssertFalse(SearchEngine.isFrontPage(URL(string: address)!), address) }
    }

    func testEveryEnginesResultsGiveBackTheWords() {
        for words in ["big buck bunny", "रामायण", "c++ & more?"] {
            for engine in SearchEngine.allCases {
                let url = engine.results(for: words)
                XCTAssertEqual(SearchEngine.words(of: url), words, url.absoluteString)
                XCTAssertFalse(SearchEngine.isFrontPage(url), url.absoluteString)
                XCTAssertTrue(engine.completions(for: words).absoluteString.allSatisfy(\.isASCII))
            }
        }
        let next = URL(string: "https://www.google.co.in/search?hl=en&q=big+buck&start=10")!
        XCTAssertEqual(SearchEngine.words(of: next), "big buck")
        XCTAssertNil(SearchEngine.words(of: URL(string: "https://www.google.com/maps?q=park")!))
        XCTAssertNil(SearchEngine.words(of: URL(string: "https://example.com/search?q=film")!))
    }

    func testAnAddressIsOpenedAndAnythingElseLookedUp() {
        with(.duckduckgo) {
            XCTAssertEqual(BrowserModel.normalize(" panura.app ").absoluteString, "https://panura.app")
            XCTAssertEqual(BrowserModel.normalize("film").absoluteString, "https://duckduckgo.com/?q=film")
        }
        with(.brave) {
            XCTAssertEqual(
                BrowserModel.normalize("what is 3.5").absoluteString,
                "https://search.brave.com/search?q=what%20is%203.5"
            )
        }
    }
}
