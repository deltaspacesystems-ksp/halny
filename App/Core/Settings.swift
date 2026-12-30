import Foundation
import Observation

struct PortForward: Codable, Identifiable, Hashable {
    var id = UUID()
    var host: Int
    var guest: Int
}

/// Parametry, które muszą być identyczne przy wznawianiu zapisanego stanu.
struct MachineConfig: Codable, Equatable {
    var memoryMB: Int
    var cpus: Int
    /// Brak pola w starszym zapisie oznacza wyłączone GPU.
    var gpu: GPUDriver?
    var usesGPU: Bool { gpu != nil && gpu != .off }
}

/// Sterownik, który zamienia polecenia Vulkana z Alpine na Metal.
enum GPUDriver: String, Codable, CaseIterable, Identifiable {
    case off, moltenVK, kosmicKrisp
    var id: String { rawValue }
    var name: String {
        switch self {
        case .off: "Wyłączone"
        case .moltenVK: "MoltenVK"
        case .kosmicKrisp: "KosmicKrisp"
        }
    }
}

@MainActor
@Observable
final class AppSettings {
    static let shared = AppSettings()
    private let defaults = UserDefaults.standard

    var memoryMB: Int { didSet { defaults.set(memoryMB, forKey: "memoryMB") } }
    var cpus: Int { didSet { defaults.set(cpus, forKey: "cpus") } }
    var gpu: GPUDriver { didSet { defaults.set(gpu.rawValue, forKey: "gpu") } }
    var autoStart: Bool { didSet { defaults.set(autoStart, forKey: "autoStart") } }
    var keepAlive: Bool { didSet { defaults.set(keepAlive, forKey: "keepAlive") } }
    var autoSave: Bool { didSet { defaults.set(autoSave, forKey: "autoSave") } }
    var liveActivity: Bool { didSet { defaults.set(liveActivity, forKey: "liveActivity") } }
    var fontSize: Double { didSet { defaults.set(fontSize, forKey: "fontSize") } }
    var themeID: String { didSet { defaults.set(themeID, forKey: "theme") } }
    var modelID: String? { didSet { defaults.set(modelID, forKey: "model") } }
    var forwards: [PortForward] {
        didSet { defaults.set(try? JSONEncoder().encode(forwards), forKey: "forwards") }
    }
    /// Token chroni API modelu przed innymi aplikacjami na telefonie.
    let apiToken: String

    static let maxCPUs = max(1, min(8, ProcessInfo.processInfo.activeProcessorCount))
    static var deviceMemoryMB: Int { Int(ProcessInfo.processInfo.physicalMemory >> 20) }
    static var memoryChoices: [Int] { [512, 768, 1024, 1536, 2048, 3072, 4096].filter { $0 <= max(512, deviceMemoryMB / 2) } }

    var machine: MachineConfig { MachineConfig(memoryMB: memoryMB, cpus: cpus, gpu: gpu) }
    var theme: TerminalTheme { TerminalTheme.all.first { $0.id == themeID } ?? TerminalTheme.all[0] }

    private init() {
        let d = UserDefaults.standard
        d.register(defaults: [
            "memoryMB": Self.deviceMemoryMB >= 7000 ? 1024 : 768, "cpus": max(1, min(4, Self.maxCPUs - 1)),
            "autoStart": true, "keepAlive": false, "autoSave": true, "liveActivity": true,
            "fontSize": 13.0, "theme": TerminalTheme.all[0].id,
        ])
        memoryMB = d.integer(forKey: "memoryMB")
        cpus = d.integer(forKey: "cpus")
        gpu = GPUDriver(rawValue: d.string(forKey: "gpu") ?? "") ?? .off
        #if targetEnvironment(simulator)
        if let forced = ProcessInfo.processInfo.environment["HALNY_GPU"].flatMap(GPUDriver.init) { gpu = forced }
        #endif
        autoStart = d.bool(forKey: "autoStart")
        keepAlive = d.bool(forKey: "keepAlive")
        autoSave = d.bool(forKey: "autoSave")
        liveActivity = d.bool(forKey: "liveActivity")
        fontSize = d.double(forKey: "fontSize")
        themeID = d.string(forKey: "theme") ?? ""
        modelID = d.string(forKey: "model")
        forwards = d.data(forKey: "forwards").flatMap { try? JSONDecoder().decode([PortForward].self, from: $0) } ?? []
        if let token = d.string(forKey: "apiToken") {
            apiToken = token
        } else {
            apiToken = (0..<32).map { _ in String(format: "%x", Int.random(in: 0..<16)) }.joined()
            d.set(apiToken, forKey: "apiToken")
        }
    }
}
