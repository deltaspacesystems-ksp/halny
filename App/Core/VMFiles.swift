import Foundation

enum VMFiles {
    static let directory = URL.applicationSupportDirectory.appending(path: "vm", directoryHint: .isDirectory)
    static var disk: URL { directory.appending(path: "disk.qcow2") }
    static var firmware: URL { directory.appending(path: "efi.fd") }
    static var savedState: URL { directory.appending(path: "saved.json") }
    static var state: URL { directory.appending(path: "state.bin") }
    static var log: URL { URL.cachesDirectory.appending(path: "qemu.log") }

    /// Kopiuje dysk i firmware z aplikacji przy pierwszym uruchomieniu.
    static func installIfNeeded() throws {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        for url in [firmware, disk] where !fm.fileExists(atPath: url.path) {
            guard let source = Bundle.main.url(forResource: url.lastPathComponent, withExtension: nil, subdirectory: "vm") else {
                throw HalnyError("Brak pliku \(url.lastPathComponent) w aplikacji")
            }
            let temporary = directory.appending(path: url.lastPathComponent + ".part")
            try? fm.removeItem(at: temporary)
            try fm.copyItem(at: source, to: temporary)
            try fm.moveItem(at: temporary, to: url)
        }
        var folder = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? folder.setResourceValues(values)
    }

    static func reset() throws {
        let fm = FileManager.default
        for url in [savedState, state, disk, firmware] where fm.fileExists(atPath: url.path) { try fm.removeItem(at: url) }
    }

    static var diskBytes: Int64 {
        ((try? FileManager.default.attributesOfItem(atPath: disk.path))?[.size] as? NSNumber)?.int64Value ?? 0
    }

    static func readSaved() -> MachineConfig? {
        (try? Data(contentsOf: savedState)).flatMap { try? JSONDecoder().decode(MachineConfig.self, from: $0) }
    }
}
