import Foundation
import Swifter

/// The page this phone serves to a web browser, for one cast session.
///
/// The browser must load it from the phone rather than from cast.panura.app: a
/// page on HTTPS cannot play a video from an address on the Wi-Fi. The site
/// only introduces the two (see `WebPairing`) and sends the browser here.
///
/// `key` is what lets a screen in. It travels in the address the site hands
/// over; without it the page and its remote-control socket do not exist.
///
/// The page itself, in `Resources/webcast`, is the Android app's, byte for
/// byte. Change it there and copy it here.
final class WebReceiver: @unchecked Sendable {
    static let host = "cast.panura.app"
    static let site = "https://" + host

    let key: String
    /// Typed after the phone's address on a screen that cannot open the site.
    let pin: String
    private var wrongPins = 0
    private let lock = NSLock()

    init() {
        // The system generator, which is a cryptographic one on Apple platforms.
        key = (0..<16).map { _ in String(format: "%02x", UInt8.random(in: .min ... .max)) }.joined()
        pin = String(format: "%04d", Int.random(in: 0...9999))
    }

    /// Answers the receiver's own pages; nil for anything that is not one.
    func serve(_ path: String) -> HttpResponse? {
        if path == "/" {
            return Self.page("Type the whole address your phone shows, with the four digits after the slash.")
        }
        let parts = path.split(separator: "/")
        if parts.count == 1, parts[0].count == 4, parts[0].allSatisfy({ "0123456789".contains($0) }) {
            return enter(String(parts[0]))
        }
        guard parts.first == "w" else { return nil }
        guard parts.count >= 2, parts[1] == key[...] else { return .notFound }
        // Without the last slash the page would look for its files one level up.
        if parts.count == 2, !path.hasSuffix("/") { return Self.redirect(to: "/w/\(key)/") }
        let name = parts.count == 2 ? "index.html" : String(parts[2])
        guard parts.count <= 3, let mime = Self.files[name],
              let url = Bundle.main.url(forResource: name, withExtension: nil, subdirectory: "webcast"),
              var body = try? Data(contentsOf: url)
        else { return .notFound }
        if name == "index.html" {
            body = Data(String(decoding: body, as: UTF8.self)
                .replacingOccurrences(of: "{{SITE}}", with: Self.site).utf8)
        }
        return Self.response(body, type: mime)
    }

    /// Ten wrong guesses close this door for the session; the site still works.
    private func enter(_ typed: String) -> HttpResponse {
        lock.lock(); defer { lock.unlock() }
        guard wrongPins < 10, typed == pin else {
            wrongPins += 1
            return Self.page("That is not the number on your phone.")
        }
        return Self.redirect(to: "/w/\(key)/")
    }

    /// Not a 301: browsers keep those, and the key is new every session.
    private static func redirect(to path: String) -> HttpResponse {
        .raw(302, "Found", ["Location": path, "Content-Length": "0"], nil)
    }

    private static func page(_ text: String) -> HttpResponse {
        response(
            Data(("<!DOCTYPE html><meta name=viewport content='width=device-width'><title>Panura Cast</title>"
                + "<body style='background:#0b0b0a;color:#fff;font:28px sans-serif;padding:10%'>" + text).utf8),
            type: "text/html; charset=utf-8"
        )
    }

    private static func response(_ body: Data, type: String) -> HttpResponse {
        .raw(200, "OK", [
            "Content-Type": type, "Content-Length": "\(body.count)", "Cache-Control": "no-cache",
        ]) { try $0.write(body) }
    }

    private static let files = [
        "index.html": "text/html; charset=utf-8",
        "receiver.js": "application/javascript; charset=utf-8",
        "hls.js": "application/javascript; charset=utf-8",
        "icon.webp": "image/webp",
    ]

    /// `panura://cast/482913`, from the QR code on cast.panura.app.
    static func code(from url: URL) -> String? {
        guard url.scheme?.lowercased() == "panura", url.host?.lowercased() == "cast" else { return nil }
        let code = url.lastPathComponent
        return code.count == 6 && code.allSatisfy({ "0123456789".contains($0) }) ? code : nil
    }
}

/// A browser this phone has cast to before. `id` is the browser's own random name.
struct WebScreen: Codable, Identifiable, Equatable, Sendable {
    let id: String
    let name: String
}

/// Introduces this phone to a browser that is showing cast.panura.app.
///
/// All the site is told is where the phone is on the Wi-Fi, its name and the
/// session key. Never what is being watched.
enum WebPairing {
    struct Phone: Encodable, Sendable {
        let host: String
        let key: String
        let name: String
    }

    enum Outcome: Equatable, Sendable {
        /// `open` is false when the screen is not showing the site yet.
        case sent(WebScreen, open: Bool)
        case failed(String)
    }

    private struct Join: Encodable {
        let phone: Phone
        var code: String?
        var screen: String?
    }

    private struct Joined: Decodable {
        var screen: WebScreen?
        var waiting: Bool?
    }

    /// Replaced by the tests with a server of their own.
    static var api = URL(string: WebReceiver.site + "/api/join")!

    static func join(code: String, phone: Phone) async -> Outcome {
        await post(Join(phone: phone, code: code), known: nil)
    }

    static func call(_ screen: WebScreen, phone: Phone) async -> Outcome {
        await post(Join(phone: phone, screen: screen.id), known: screen)
    }

    private static func post(_ join: Join, known: WebScreen?) async -> Outcome {
        var request = URLRequest(url: api)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONEncoder().encode(join)
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let status = (response as? HTTPURLResponse)?.statusCode
        else {
            return .failed("Could not reach \(WebReceiver.host). Check this phone's internet connection.")
        }
        switch status {
        case 200:
            guard let joined = try? JSONDecoder().decode(Joined.self, from: data),
                  let screen = known ?? joined.screen
            else { return .failed("That did not work. Try again.") }
            remember(screen)
            return .sent(screen, open: joined.waiting ?? false)
        case 404: return .failed("No screen is showing that code. Check it and try again.")
        case 429: return .failed("Too many tries. Wait a minute, then try again.")
        default: return .failed("That did not work. Try again.")
        }
    }

    // MARK: screens used before

    private static let storeKey = "web_screens"

    static var screens: [WebScreen] {
        UserDefaults.standard.data(forKey: storeKey)
            .flatMap { try? JSONDecoder().decode([WebScreen].self, from: $0) } ?? []
    }

    private static func remember(_ screen: WebScreen) {
        save(Array(([screen] + screens.filter { $0.id != screen.id }).prefix(4)))
    }

    static func forget(_ screen: WebScreen) {
        save(screens.filter { $0.id != screen.id })
    }

    private static func save(_ list: [WebScreen]) {
        UserDefaults.standard.set(try? JSONEncoder().encode(list), forKey: storeKey)
    }
}
