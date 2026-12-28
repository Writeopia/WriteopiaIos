import Foundation
import WrHTTPServer
#if os(macOS)
import Network
#endif

/// Shows the decks to the browser of this Mac, on 127.0.0.1 only:
/// `/<token>/<deck>/` with the framework's files, `deck.json` and `events`, which sends the deck
/// again at each change. The random token keeps other programs and web pages from finding a deck.
final class SlidesServer {
    static let port: UInt16 = 47616

    private let framework: SlidesFramework
    private let deck: (String) -> Deck?
    /// Reads an image of a deck.
    var asset: (_ name: String, _ deck: String) -> Data? = { _, _ in nil }
    /// Told when a page has loaded a deck and started to follow it.
    var onShown: (String) -> Void = { _ in }
    let token: String
    /// The port it listens on, once started.
    private(set) var port: UInt16?

    #if os(macOS)
    private var listener: NWListener?
    private var starting: Task<UInt16, Error>?
    /// The open `events` connections, by deck.
    private var watchers: [String: [ObjectIdentifier: NWConnection]] = [:]
    #endif

    init(framework: SlidesFramework, token: String = UUID().uuidString.lowercased(), deck: @escaping (String) -> Deck?) {
        self.framework = framework
        self.token = token
        self.deck = deck
    }

    enum Answer: Equatable {
        case data(Data)
        /// Keep the connection open and send the deck at each change.
        case events(deck: String)
    }

    /// The page may load its own files and nothing else.
    private static let headers = [
        "Cache-Control": "no-store",
        "Content-Security-Policy": "default-src 'none'; script-src 'self'; style-src 'self'; connect-src 'self'; img-src 'self' data:; base-uri 'none'; form-action 'none'; frame-ancestors 'none'",
        "Cross-Origin-Resource-Policy": "same-origin",
        "Referrer-Policy": "no-referrer",
        "X-Content-Type-Options": "nosniff",
    ]

    /// The answer to `request`, apart from the socket.
    func respond(to request: HTTPRequest) -> Answer {
        // A site that points its own name at 127.0.0.1 sends that name.
        guard let port, let host = request.headers["host"], ["127.0.0.1:\(port)", "localhost:\(port)"].contains(host) else {
            return .data(httpResponse(status: 403))
        }
        guard request.method == "GET" else { return .data(httpResponse(status: 405)) }
        // "/token/deck/file": only names known here are answered, so no path can lead elsewhere.
        let path = request.path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard path.count >= 4, path[0].isEmpty, path[1] == token, let deck = deck(path[2]) else {
            return .data(httpResponse(status: 404))
        }
        if path.count == 5, path[3] == "assets" {
            // Only the images the deck has now.
            guard let image = deck.slides.lazy.compactMap(\.image).first(where: { $0.name == path[4] }),
                  let data = asset(image.name, deck.id) else { return .data(httpResponse(status: 404)) }
            return .data(ok(data, SlideImageFile.type(of: image.name)))
        }
        guard path.count == 4 else { return .data(httpResponse(status: 404)) }
        switch path[3] {
        case "deck.json":
            return .data(ok(try? JSONEncoder().encode(deck), "application/json"))
        case "events":
            return .events(deck: path[2])
        case let name:
            let file = name.isEmpty ? "index.html" : name
            guard let type = SlidesFramework.served[file] else { return .data(httpResponse(status: 404)) }
            return .data(ok(try? framework.data(file), type))
        }
    }

    private func ok(_ body: Data?, _ type: String) -> Data {
        guard let body else { return httpResponse(status: 500) }
        return httpResponse(status: 200, body: body, contentType: type, headers: Self.headers)
    }

    static func event(_ deck: Deck) -> Data {
        // The JSON has no line breaks: those of the texts are escaped.
        let json = (try? JSONEncoder().encode(deck)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
        return Data("event: deck\ndata: \(json)\n\n".utf8)
    }

    #if os(macOS)
    /// Where the browser finds the deck; starts the server the first time.
    func url(for deck: String) async throws -> URL {
        let port = try await start()
        guard let url = URL(string: "http://127.0.0.1:\(port)/\(token)/\(deck)/") else { throw URLError(.badURL) }
        return url
    }

    func changed(_ deck: Deck) {
        for connection in (watchers[deck.id] ?? [:]).values { send(deck, on: connection) }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        starting = nil
        port = nil
        watchers.values.flatMap(\.values).forEach { $0.cancel() }
        watchers = [:]
    }

    private func start() async throws -> UInt16 {
        if let port { return port }
        if let starting { return try await starting.value }
        let task = Task {
            // Another port when that one is taken (another copy of the app).
            if let port = try? await listen(on: NWEndpoint.Port(rawValue: Self.port) ?? .any) { return port }
            return try await listen(on: .any)
        }
        starting = task
        defer { starting = nil }
        return try await task.value
    }

    private func listen(on port: NWEndpoint.Port) async throws -> UInt16 {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: port)
        parameters.allowLocalEndpointReuse = true
        let listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [weak self] connection in
            Task { @MainActor in
                guard let self else { return connection.cancel() }
                connection.start(queue: .main)
                self.receive(on: connection, buffer: Data())
            }
        }
        let states = AsyncStream<NWListener.State> { continuation in
            listener.stateUpdateHandler = { state in
                continuation.yield(state)
            }
        }
        listener.start(queue: .main)
        for await state in states {
            switch state {
            case .ready:
                guard let port = listener.port?.rawValue else { throw URLError(.cannotConnectToHost) }
                self.listener = listener
                self.port = port
                listener.stateUpdateHandler = { [weak self, weak listener] state in
                    guard case .failed = state else { return }
                    Task { @MainActor in
                        // The next deck opened starts it again.
                        guard let self, let listener, listener === self.listener else { return }
                        self.stop()
                    }
                }
                return port
            case .failed(let error), .waiting(let error):
                listener.cancel()
                throw error
            default:
                break
            }
        }
        throw CancellationError()
    }

    private func receive(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            Task { @MainActor in
                guard let self else { return connection.cancel() }
                let buffer = buffer + (data ?? Data())
                switch HTTPRequest.parse(buffer) {
                case .request(let request):
                    switch self.respond(to: request) {
                    case .data(let answer): self.finish(connection, with: answer)
                    case .events(let deck): self.watch(deck, on: connection)
                    }
                case .invalid:
                    self.finish(connection, with: httpResponse(status: 400))
                case .incomplete:
                    if isComplete || error != nil { connection.cancel() } else { self.receive(on: connection, buffer: buffer) }
                }
            }
        }
    }

    private func finish(_ connection: NWConnection, with answer: Data) {
        connection.send(content: answer, completion: .contentProcessed { _ in connection.cancel() })
    }

    private func watch(_ id: String, on connection: NWConnection) {
        let key = ObjectIdentifier(connection)
        watchers[id, default: [:]][key] = connection
        onShown(id)
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .cancelled, .failed: Task { @MainActor in self?.watchers[id]?[key] = nil }
            default: break
            }
        }
        var head = "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nConnection: close\r\n"
        for (name, value) in Self.headers { head += "\(name): \(value)\r\n" }
        connection.send(content: Data((head + "\r\n").utf8), completion: .contentProcessed { _ in })
        // What changed between reading deck.json and now.
        if let deck = deck(id) { send(deck, on: connection) }
        // The page sends nothing more: this ends when it closes.
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1024) { _, _, _, _ in connection.cancel() }
    }

    private func send(_ deck: Deck, on connection: NWConnection) {
        connection.send(content: Self.event(deck), completion: .contentProcessed { error in
            if error != nil { connection.cancel() }
        })
    }
    #else
    func changed(_ deck: Deck) {}
    #endif
}
