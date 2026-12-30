import Foundation
import Network

/// Minimalne API zgodne z OpenAI na 127.0.0.1. Gość widzi je pod adresem 10.0.2.2.
final class AIServer: @unchecked Sendable {
    static let shared = AIServer()
    static let port: UInt16 = 18434
    private let queue = DispatchQueue(label: "halny.api")
    private var listener: NWListener?
    private var token = ""

    @MainActor
    func start() {
        let token = AppSettings.shared.apiToken
        queue.async {
            self.token = token
            // Po uśpieniu aplikacji system może zamknąć gniazdo, więc przy powrocie tworzymy je od nowa.
            self.listener?.cancel()
            let parameters = NWParameters.tcp
            parameters.allowLocalEndpointReuse = true
            parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: Self.port)!)
            guard let listener = try? NWListener(using: parameters) else { return }
            listener.newConnectionHandler = { connection in
                connection.start(queue: self.queue)
                self.receive(connection, Data())
            }
            listener.start(queue: self.queue)
            self.listener = listener
        }
    }

    private func receive(_ connection: NWConnection, _ buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { data, _, done, error in
            var buffer = buffer
            if let data { buffer.append(data) }
            if let request = Request(buffer) {
                Task { await self.handle(request, connection) }
            } else if done || error != nil || buffer.count > 4 << 20 {
                connection.cancel()
            } else {
                self.receive(connection, buffer)
            }
        }
    }

    private struct Request {
        var method = "", path = ""
        var headers: [String: String] = [:]
        var body = Data()

        init?(_ data: Data) {
            guard let end = data.range(of: Data("\r\n\r\n".utf8)) else { return nil }
            var lines = String(decoding: data[..<end.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
            let first = lines.removeFirst().split(separator: " ")
            guard first.count >= 2 else { return nil }
            method = String(first[0])
            path = String(first[1])
            for line in lines {
                guard let colon = line.firstIndex(of: ":") else { continue }
                headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            }
            let length = max(0, Int(headers["content-length"] ?? "0") ?? 0)
            guard data.count - end.upperBound >= length else { return nil }
            body = data[end.upperBound..<(end.upperBound + length)]
        }
    }

    private struct ChatRequest: Decodable {
        var messages: [ChatMessage]
        var stream: Bool?
        var temperature: Float?
        var max_tokens: Int?
    }

    private func handle(_ request: Request, _ connection: NWConnection) async {
        guard request.headers["authorization"] == "Bearer \(token)" else {
            return await reply(connection, 401, ["error": ["message": "Zły token"]])
        }
        let model = await ModelStore.shared.selected
        switch (request.method, request.path) {
        case ("GET", "/v1/models"):
            let data = model.map { [["id": $0.id, "object": "model", "owned_by": "halny"]] } ?? []
            await reply(connection, 200, ["object": "list", "data": data])
        case ("POST", "/v1/chat/completions"):
            guard let chat = try? JSONDecoder().decode(ChatRequest.self, from: request.body), !chat.messages.isEmpty else {
                return await reply(connection, 400, ["error": ["message": "Nieprawidłowe zapytanie"]])
            }
            guard let model else {
                return await reply(connection, 503, ["error": ["message": "Najpierw pobierz model w zakładce AI"]])
            }
            await complete(chat, model, connection)
        default:
            await reply(connection, 404, ["error": ["message": "Nie ma takiego adresu"]])
        }
    }

    private func complete(_ chat: ChatRequest, _ model: ModelInfo, _ connection: NWConnection) async {
        let output = LlamaEngine.shared.generate(path: model.file.path, messages: chat.messages,
                                                 maxTokens: max(1, chat.max_tokens ?? 2048), temperature: chat.temperature ?? 0.7)
        let id = "chatcmpl-" + UUID().uuidString
        let created = Int(Date.now.timeIntervalSince1970)
        func chunk(_ delta: [String: Any], _ finish: Any) -> Data {
            let object: [String: Any] = ["id": id, "object": "chat.completion.chunk", "created": created, "model": model.id,
                                         "choices": [["index": 0, "delta": delta, "finish_reason": finish] as [String: Any]]]
            return Data("data: ".utf8) + Self.json(object) + Data("\n\n".utf8)
        }
        if chat.stream == true {
            let head = "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nCache-Control: no-cache\r\nConnection: close\r\n\r\n"
            guard await send(connection, Data(head.utf8)) else { return }
            do {
                for try await text in output {
                    // Rozłączony klient kończy pętlę, a to zatrzymuje generowanie.
                    guard await send(connection, chunk(["content": text], NSNull())) else { return }
                }
                _ = await send(connection, chunk([:], "stop"))
            } catch {
                let object = ["error": ["message": error.localizedDescription]]
                _ = await send(connection, Data("data: ".utf8) + Self.json(object) + Data("\n\n".utf8))
            }
            _ = await send(connection, Data("data: [DONE]\n\n".utf8))
            close(connection)
        } else {
            do {
                var text = ""
                for try await part in output { text += part }
                let message: [String: Any] = ["role": "assistant", "content": text]
                await reply(connection, 200, ["id": id, "object": "chat.completion", "created": created, "model": model.id,
                                              "choices": [["index": 0, "message": message, "finish_reason": "stop"] as [String: Any]]])
            } catch {
                await reply(connection, 503, ["error": ["message": error.localizedDescription]])
            }
        }
    }

    private static func json(_ object: Any) -> Data { (try? JSONSerialization.data(withJSONObject: object)) ?? Data() }

    private func send(_ connection: NWConnection, _ data: Data) async -> Bool {
        await withCheckedContinuation { continuation in
            connection.send(content: data, completion: .contentProcessed { continuation.resume(returning: $0 == nil) })
        }
    }

    private func reply(_ connection: NWConnection, _ status: Int, _ object: [String: Any]) async {
        let body = Self.json(object)
        let head = "HTTP/1.1 \(status) \(HTTPURLResponse.localizedString(forStatusCode: status))\r\n"
            + "Content-Type: application/json\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        _ = await send(connection, Data(head.utf8) + body)
        close(connection)
    }

    private func close(_ connection: NWConnection) {
        connection.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }
}
