import CryptoKit
import Foundation
import Observation

struct ModelInfo: Identifiable, Hashable {
    let id: String
    let name: String
    let detail: String
    let url: URL
    let size: Int64
    let sha256: String

    static let catalog: [ModelInfo] = [
        ModelInfo(id: "qwen3.5-0.8b", name: "Qwen3.5 0.8B", detail: "Najszybszy, do prostych poleceń",
                  url: hf("Qwen3.5-0.8B"), size: 532_517_120,
                  sha256: "bd258782e35f7f458f8aced1adc053e6e92e89bc735ba3be89d38a06121dc517"),
        ModelInfo(id: "qwen3.5-2b", name: "Qwen3.5 2B", detail: "Dobry kompromis",
                  url: hf("Qwen3.5-2B"), size: 1_280_835_840,
                  sha256: "aaf42c8b7c3cab2bf3d69c355048d4a0ee9973d48f16c731c0520ee914699223"),
        ModelInfo(id: "qwen3.5-4b", name: "Qwen3.5 4B", detail: "Najlepszy, wymaga 8 GB RAM w telefonie",
                  url: hf("Qwen3.5-4B"), size: 2_740_937_888,
                  sha256: "00fe7986ff5f6b463e62455821146049db6f9313603938a70800d1fb69ef11a4"),
    ]

    private static func hf(_ name: String) -> URL {
        URL(string: "https://huggingface.co/unsloth/\(name)-GGUF/resolve/main/\(name)-Q4_K_M.gguf")!
    }

    var file: URL { ModelStore.directory.appending(path: id + ".gguf") }
}

@MainActor
@Observable
final class ModelStore: NSObject {
    static let shared = ModelStore()
    nonisolated static let directory = URL.applicationSupportDirectory.appending(path: "models", directoryHint: .isDirectory)

    private(set) var installed: Set<String> = []
    private(set) var progress: [String: Double] = [:]
    var error: String?
    @ObservationIgnored private var tasks: [String: URLSessionDownloadTask] = [:]
    @ObservationIgnored private lazy var session = URLSession(configuration: .default, delegate: self, delegateQueue: nil)

    private override init() {
        super.init()
        var folder = Self.directory
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? folder.setResourceValues(values)
        rescan()
    }

    func rescan() {
        installed = Set(ModelInfo.catalog.filter { FileManager.default.fileExists(atPath: $0.file.path) }.map(\.id))
        let settings = AppSettings.shared
        if settings.modelID.map({ !installed.contains($0) }) ?? true {
            settings.modelID = ModelInfo.catalog.first { installed.contains($0.id) }?.id
        }
    }

    var selected: ModelInfo? { ModelInfo.catalog.first { $0.id == AppSettings.shared.modelID && installed.contains($0.id) } }

    func download(_ model: ModelInfo) {
        guard tasks[model.id] == nil else { return }
        let free = (try? Self.directory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
            .volumeAvailableCapacityForImportantUsage ?? .max
        guard free > model.size + 500_000_000 else {
            error = "Za mało miejsca na model \(model.name)"
            return
        }
        let task = session.downloadTask(with: model.url)
        task.taskDescription = model.id
        tasks[model.id] = task
        progress[model.id] = 0
        task.resume()
    }

    func cancel(_ model: ModelInfo) {
        tasks[model.id]?.cancel()
        finish(model.id, error: nil)
    }

    func delete(_ model: ModelInfo) {
        LlamaEngine.shared.unload()
        try? FileManager.default.removeItem(at: model.file)
        rescan()
    }

    private func finish(_ id: String, error: String?) {
        tasks[id] = nil
        progress[id] = nil
        if let error { self.error = error }
        rescan()
    }

    nonisolated private static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hash = SHA256()
        while try autoreleasepool(invoking: {
            guard let data = try handle.read(upToCount: 4 << 20), !data.isEmpty else { return false }
            hash.update(data: data)
            return true
        }) {}
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

extension ModelStore: URLSessionDownloadDelegate {
    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData: Int64,
                                totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard let id = downloadTask.taskDescription, let model = ModelInfo.catalog.first(where: { $0.id == id }) else { return }
        let value = Double(totalBytesWritten) / Double(model.size)
        Task { @MainActor in if self.tasks[id] != nil { self.progress[id] = min(value, 1) } }
    }

    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let id = downloadTask.taskDescription, let model = ModelInfo.catalog.first(where: { $0.id == id }) else { return }
        var message: String?
        do {
            guard (downloadTask.response as? HTTPURLResponse)?.statusCode == 200 else { throw HalnyError("Serwer odrzucił pobieranie") }
            guard try Self.sha256(of: location) == model.sha256 else { throw HalnyError("Plik modelu ma złą sumę kontrolną") }
            try? FileManager.default.removeItem(at: model.file)
            try FileManager.default.moveItem(at: location, to: model.file)
        } catch {
            message = error.localizedDescription
        }
        let result = message
        Task { @MainActor in self.finish(id, error: result) }
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error, let id = task.taskDescription, (error as? URLError)?.code != .cancelled else { return }
        let message = error.localizedDescription
        Task { @MainActor in self.finish(id, error: message) }
    }
}
