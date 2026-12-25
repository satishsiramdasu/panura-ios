import Foundation

/// The sign-in inside a file server's address.
///
/// libVLC wants the password in the address it opens. Everything else that holds
/// one (Continue Watching, Watch Later, history, recent links) is written to the
/// disk in plain text, so addresses go about without it, `sftp://me@nas/film.mkv`,
/// and it is put back from the Keychain when libVLC is given one.
@MainActor
enum FileSignIn {
    /// As it may be written down: who signs in, and never their password.
    static func bare(_ url: URL) -> URL {
        guard let address = Address(url) else { return url }
        // Some of libVLC's listings leave out who asked.
        let user = address.user.isEmpty ? server(for: address).map { NetworkServer.escape($0.user) } : address.user
        return address.url(user: user ?? "") ?? url
    }

    /// As libVLC opens it.
    static func signed(_ url: URL) -> URL {
        guard let address = Address(url), address.password.isEmpty else { return url }
        if let server = server(for: address) {
            return address.url(
                user: NetworkServer.escape(server.user),
                password: NetworkServer.escape(NetworkServerStore.shared.password(for: server))
            ) ?? url
        }
        return address.url(user: address.user, password: Keychain.get(address.account)) ?? url
    }

    /// `bare`, for an address that brought its own password: typed in, or saved
    /// before they were taken out. Kept when no server on the list has it.
    static func keeping(_ url: URL) -> URL {
        if let address = Address(url), !address.password.isEmpty, server(for: address) == nil {
            Keychain.set(address.password, for: address.account)
        }
        return bare(url)
    }

    static func keeping(_ text: String) -> String {
        guard let url = URL(string: text), Address(url) != nil else { return text }
        return keeping(url).absoluteString
    }

    /// Drops the password `keeping` put away for this address.
    static func forget(_ text: String) {
        if let address = URL(string: text).flatMap(Address.init) { Keychain.remove(address.account) }
    }

    private static func server(for address: Address) -> NetworkServer? {
        NetworkServerStore.shared.servers.first {
            $0.scheme.signsIn && !$0.user.isEmpty
                && $0.scheme.rawValue == address.scheme
                && $0.host.caseInsensitiveCompare(address.host) == .orderedSame
                && ($0.port ?? $0.scheme.defaultPort) == (address.port ?? $0.scheme.defaultPort)
                && (address.user.isEmpty || $0.user == address.user.removingPercentEncoding)
        }
    }

    /// Taken apart by hand: `URLComponents` turns down addresses libVLC opens.
    private struct Address {
        let scheme: String
        /// Percent-encoded, like the password.
        var user = ""
        var password = ""
        let host: String
        let port: Int?
        /// The server and everything behind it.
        let rest: String

        init?(_ url: URL) {
            let text = url.absoluteString
            guard let mark = text.range(of: "://") else { return nil }
            scheme = text[..<mark.lowerBound].lowercased()
            guard ["smb", "sftp", "ftp", "ftps"].contains(scheme) else { return nil }
            let after = text[mark.upperBound...]
            let authority = after.prefix { !"/?#".contains($0) }
            var place = authority
            if let at = authority.lastIndex(of: "@") {
                let signIn = authority[..<at].split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
                user = String(signIn[0])
                if signIn.count > 1 { password = String(signIn[1]) }
                place = authority[authority.index(after: at)...]
            }
            rest = String(after[place.startIndex...])
            let colon = place.lastIndex(of: ":").flatMap { place[$0...].contains("]") ? nil : $0 }
            host = String(colon.map { place[..<$0] } ?? place)
            port = colon.flatMap { Int(place[place.index(after: $0)...]) }
        }

        /// Where the Keychain has the password of an address no server on the list is for.
        var account: String { "address.\(scheme)://\(user)@\(host.lowercased()):\(port ?? 0)" }

        func url(user: String, password: String = "") -> URL? {
            let signIn = user.isEmpty ? "" : user + (password.isEmpty ? "" : ":" + password) + "@"
            return URL(string: scheme + "://" + signIn + rest)
        }
    }
}
