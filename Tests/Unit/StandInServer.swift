import Foundation
import Network

/// A small HTTP server playing the part of a video site or of cast.panura.app.
final class StandInServer: @unchecked Sendable {
    struct Request {
        var method = ""
        var path = ""
        var headers: [String: String] = [:]
        var body = Data()
    }

    struct Reply {
        var status = 200
        var headers: [String: String] = [:]
        var body = Data()
    }

    private let listener: NWListener
    private let queue = DispatchQueue(label: "stand-in")
    private let answer: (Request) -> Reply

    init(_ answer: @escaping (Request) -> Reply) throws {
        self.answer = answer
        listener = try NWListener(using: .tcp)
    }

    /// Starts on a free port and returns its address.
    func start() async throws -> URL {
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { return }
            connection.start(queue: self.queue)
            self.read(connection, Data())
        }
        listener.start(queue: queue)
        for _ in 0..<100 {
            if let port = listener.port?.rawValue, port != 0 {
                return URL(string: "http://127.0.0.1:\(port)")!
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw URLError(.cannotConnectToHost)
    }

    func stop() { listener.cancel() }

    private func read(_ connection: NWConnection, _ soFar: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, error in
            guard let self else { return }
            let all = soFar + (data ?? Data())
            if let request = Self.parse(all) {
                self.send(self.answer(request), on: connection)
            } else if done || error != nil {
                connection.cancel()
            } else {
                self.read(connection, all)
            }
        }
    }

    /// Nil until the whole request has arrived.
    private static func parse(_ data: Data) -> Request? {
        guard let end = data.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let lines = String(decoding: data[..<end.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
        let first = lines[0].components(separatedBy: " ")
        guard first.count == 3 else { return nil }
        var request = Request(method: first[0], path: first[1])
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            request.headers[line[..<colon].lowercased()] =
                line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        request.body = Data(data[end.upperBound...])
        let length = Int(request.headers["content-length"] ?? "0") ?? 0
        return request.body.count >= length ? request : nil
    }

    private func send(_ reply: Reply, on connection: NWConnection) {
        var head = "HTTP/1.1 \(reply.status) Status\r\nContent-Length: \(reply.body.count)\r\nConnection: close\r\n"
        for (name, value) in reply.headers { head += "\(name): \(value)\r\n" }
        connection.send(content: Data((head + "\r\n").utf8) + reply.body, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }
}
