import Foundation
import UIKit
import llama

struct ChatMessage: Codable, Identifiable, Hashable {
    var id = UUID()
    var role: String
    var content: String
    private enum CodingKeys: String, CodingKey { case role, content }
}

/// Model GGUF liczony na GPU przez Metal. Jedno zapytanie naraz, na własnej kolejce.
final class LlamaEngine: @unchecked Sendable {
    static let shared = LlamaEngine()
    private let queue = DispatchQueue(label: "halny.llama", qos: .userInitiated)
    private var model: OpaquePointer?
    private var context: OpaquePointer?
    private var loadedPath: String?
    private static let contextSize: UInt32 = 8192
    private static let batchSize = 512

    /// iOS odrzuca polecenia Metala z tła, więc przerywamy generowanie, gdy aplikacja znika z ekranu.
    private let lock = NSLock()
    private var foreground = true
    var isForeground: Bool {
        get { lock.withLock { foreground } }
        set { lock.withLock { foreground = newValue } }
    }

    private init() { llama_backend_init() }

    func unload() {
        queue.async { self.free() }
    }

    private func free() {
        if let context { llama_free(context) }
        if let model { llama_model_free(model) }
        context = nil
        model = nil
        loadedPath = nil
    }

    private func load(_ path: String) throws {
        if loadedPath == path { return }
        free()
        var mp = llama_model_default_params()
        #if targetEnvironment(simulator)
        mp.n_gpu_layers = 0
        #else
        mp.n_gpu_layers = -1
        #endif
        guard let model = llama_model_load_from_file(path, mp) else { throw HalnyError("Nie udało się wczytać modelu") }
        var cp = llama_context_default_params()
        cp.n_ctx = Self.contextSize
        cp.n_batch = UInt32(Self.batchSize)
        let threads = Int32(max(1, min(4, ProcessInfo.processInfo.activeProcessorCount - 2)))
        cp.n_threads = threads
        cp.n_threads_batch = threads
        #if targetEnvironment(simulator)
        cp.offload_kqv = false
        cp.op_offload = false
        #endif
        guard let context = llama_init_from_model(model, cp) else {
            llama_model_free(model)
            throw HalnyError("Za mało pamięci na ten model")
        }
        self.model = model
        self.context = context
        loadedPath = path
    }

    func generate(path: String, messages: [ChatMessage], maxTokens: Int = 2048, temperature: Float = 0.7)
        -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let cancelled = Flag()
            continuation.onTermination = { _ in cancelled.set() }
            queue.async {
                do {
                    try self.load(path)
                    try self.run(messages, maxTokens: maxTokens, temperature: temperature, cancelled: cancelled) {
                        continuation.yield($0)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
        }
    }

    private func run(_ messages: [ChatMessage], maxTokens: Int, temperature: Float, cancelled: Flag,
                     emit: (String) -> Void) throws {
        guard let model, let context, let vocab = llama_model_get_vocab(model) else { throw HalnyError("Brak modelu") }
        var tokens = try tokenize(try prompt(messages, model: model), vocab: vocab)
        let limit = Int(llama_n_ctx(context))
        guard tokens.count < limit - 16 else {
            throw HalnyError("Rozmowa jest za długa (\(tokens.count) tokenów z \(limit))")
        }
        llama_memory_clear(llama_get_memory(context), true)

        let sampler = llama_sampler_chain_init(llama_sampler_chain_default_params())
        defer { llama_sampler_free(sampler) }
        if temperature <= 0 {
            llama_sampler_chain_add(sampler, llama_sampler_init_greedy())
        } else {
            llama_sampler_chain_add(sampler, llama_sampler_init_top_k(20))
            llama_sampler_chain_add(sampler, llama_sampler_init_top_p(0.8, 1))
            llama_sampler_chain_add(sampler, llama_sampler_init_temp(temperature))
            llama_sampler_chain_add(sampler, llama_sampler_init_dist(UInt32.random(in: 0..<UInt32.max)))
        }

        func decode(_ chunk: inout [llama_token]) throws {
            guard isForeground else { throw HalnyError("Model działa tylko, gdy Halny jest na ekranie") }
            let rc = chunk.withUnsafeMutableBufferPointer {
                llama_decode(context, llama_batch_get_one($0.baseAddress, Int32($0.count)))
            }
            guard rc == 0 else { throw HalnyError("Błąd obliczeń modelu (\(rc))") }
        }

        var position = 0
        while position < tokens.count {
            if cancelled.value { return }
            let end = min(position + Self.batchSize, tokens.count)
            var chunk = Array(tokens[position..<end])
            try decode(&chunk)
            position = end
        }

        var pendingBytes: [UInt8] = []
        for _ in 0..<min(maxTokens, limit - tokens.count) {
            if cancelled.value { return }
            let token = llama_sampler_sample(sampler, context, -1)
            if llama_vocab_is_eog(vocab, token) { break }
            var piece = [CChar](repeating: 0, count: 256)
            let n = llama_token_to_piece(vocab, token, &piece, Int32(piece.count), 0, false)
            if n > 0 { pendingBytes += piece[0..<Int(n)].map { UInt8(bitPattern: $0) } }
            // Znak UTF-8 może być rozbity na kilka tokenów.
            if let text = String(validating: pendingBytes, as: UTF8.self), !text.isEmpty {
                emit(text)
                pendingBytes = []
            }
            var next = [token]
            try decode(&next)
        }
        if !pendingBytes.isEmpty { emit(String(decoding: pendingBytes, as: UTF8.self)) }
        tokens.removeAll()
    }

    private func prompt(_ messages: [ChatMessage], model: OpaquePointer) throws -> String {
        let template = llama_model_chat_template(model, nil)
        var allocated: [UnsafeMutablePointer<CChar>] = []
        defer { allocated.forEach { Foundation.free($0) } }
        let chat = messages.map { message -> llama_chat_message in
            let role = strdup(message.role)!, content = strdup(message.content)!
            allocated += [role, content]
            return llama_chat_message(role: role, content: content)
        }
        var buffer = [CChar](repeating: 0, count: messages.reduce(1024) { $0 + $1.content.utf8.count * 2 + 64 })
        var n = llama_chat_apply_template(template, chat, chat.count, true, &buffer, Int32(buffer.count))
        if n > Int32(buffer.count) {
            buffer = [CChar](repeating: 0, count: Int(n) + 1)
            n = llama_chat_apply_template(template, chat, chat.count, true, &buffer, Int32(buffer.count))
        }
        guard n > 0 else { throw HalnyError("Nieobsługiwany szablon rozmowy modelu") }
        var text = String(decoding: buffer[0..<Int(n)].map { UInt8(bitPattern: $0) }, as: UTF8.self)
        // Modele Qwen domyślnie długo "myślą"; pusty blok wyłącza ten tryb.
        if let template, String(cString: template).contains("<think>") { text += "<think>\n\n</think>\n\n" }
        return text
    }

    private func tokenize(_ text: String, vocab: OpaquePointer) throws -> [llama_token] {
        let length = Int32(text.utf8.count)
        var tokens = [llama_token](repeating: 0, count: Int(length) + 16)
        let n = llama_tokenize(vocab, text, length, &tokens, Int32(tokens.count), true, true)
        guard n > 0 else { throw HalnyError("Błąd tokenizacji") }
        return Array(tokens[0..<Int(n)])
    }
}

final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var raised = false
    var value: Bool { lock.withLock { raised } }
    func set() { lock.withLock { raised = true } }
}
