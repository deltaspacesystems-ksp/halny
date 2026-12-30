import Foundation

/// Dwukierunkowy kanał do urządzenia QEMU oparty na socketpair.
/// Nie używamy gniazd sieciowych, żeby inne aplikacje nie miały dostępu do konsoli roota.
final class Channel: @unchecked Sendable {
    let guestFD: Int32
    private let hostFD: Int32
    private let writeQueue: DispatchQueue
    private var source: DispatchSourceRead?

    init(label: String) throws {
        var host: Int32 = -1, guest: Int32 = -1
        guard halny_socketpair(&host, &guest) == 0 else {
            throw HalnyError("Nie udało się utworzyć kanału \(label)")
        }
        hostFD = host
        guestFD = guest
        writeQueue = DispatchQueue(label: "halny.write.\(label)")
    }

    /// Czytanie na kolejce odbiorcy daje naturalne hamowanie, gdy gość zalewa konsolę danymi.
    func onData(queue: DispatchQueue, _ handler: @escaping (ArraySlice<UInt8>) -> Void) {
        let fd = hostFD
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak source] in
            var buffer = [UInt8](repeating: 0, count: 32 * 1024)
            let n = read(fd, &buffer, buffer.count)
            if n > 0 {
                handler(buffer[0..<n])
            } else if n == 0 || (errno != EINTR && errno != EAGAIN) {
                source?.cancel()
            }
        }
        self.source = source
        source.resume()
    }

    func send(_ bytes: [UInt8]) {
        let fd = hostFD
        writeQueue.async {
            var offset = 0
            while offset < bytes.count {
                let n = bytes.withUnsafeBytes { write(fd, $0.baseAddress! + offset, bytes.count - offset) }
                if n > 0 { offset += n } else if n < 0 && errno == EINTR { continue } else { return }
            }
        }
    }

    func send(_ text: String) { send(Array(text.utf8)) }
}

struct HalnyError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// Dzieli strumień bajtów na linie.
struct LineSplitter {
    private var buffer: [UInt8] = []

    mutating func push(_ data: ArraySlice<UInt8>) -> [String] {
        buffer.append(contentsOf: data)
        var lines: [String] = []
        var start = 0
        while let end = buffer[start...].firstIndex(of: 10) {
            lines.append(String(decoding: buffer[start..<end], as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
            start = end + 1
        }
        buffer.removeFirst(start)
        return lines
    }
}
