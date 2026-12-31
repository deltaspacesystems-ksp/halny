import Foundation
import Observation
import UIKit

enum VMPhase: Equatable {
    case needsJIT, stopped, starting, running, paused, saving
    case failed(String)
}

struct GuestStats: Equatable {
    var cpu = 0
    var memoryUsedKB = 0, memoryTotalKB = 0
    var diskUsedKB = 0, diskTotalKB = 0
    var uptime = 0
    var load = "0.00"
}

@MainActor
@Observable
final class VMController {
    static let shared = VMController()
    static let consoleCount = 4

    private(set) var phase: VMPhase = .stopped
    private(set) var stats = GuestStats()
    private(set) var cpuHistory: [Int] = []
    private(set) var guestVersion: String?
    private(set) var agentReady = false
    private(set) var startedAt: Date?
    private(set) var sessions: [TerminalSession] = []
    private(set) var hasSavedState = VMFiles.readSaved() != nil
    var notice: String?

    @ObservationIgnored private var control: Channel?
    @ObservationIgnored private var controlLines = LineSplitter()
    @ObservationIgnored private var qmp: QMPClient?
    @ObservationIgnored private var launched = false
    @ObservationIgnored private var activeConfig: MachineConfig?
    @ObservationIgnored private var appliedForwards: Set<String> = []
    @ObservationIgnored private var backgroundTask: Task<Void, Never>?
    @ObservationIgnored private var suspendedForBackground = false
    @ObservationIgnored private var gpuReply: String?
    @ObservationIgnored private var backgroundTime = UIBackgroundTaskIdentifier.invalid

    private init() {}

    // MARK: Start

    var jitReady: Bool {
        #if targetEnvironment(simulator)
        true
        #else
        launched || (halny_is_debugged() && (!halny_needs_jit_script() || halny_is_traced()))
        #endif
    }

    /// Wołane przy starcie i po każdym powrocie na pierwszy plan.
    func refresh() {
        guard !launched else { return }
        if !jitReady {
            phase = .needsJIT
        } else if phase == .needsJIT || phase == .stopped {
            phase = .stopped
            if AppSettings.shared.autoStart { start() }
        }
    }

    func start() {
        switch phase {
        case .stopped where launched: restartInProcess()
        case .stopped: Task { await launch() }
        case .paused: resume()
        default: break
        }
    }

    private func launch() async {
        guard jitReady, !launched, phase == .stopped else { return }
        phase = .starting
        do {
            // Gdy StikDebug nie używa skryptu, odłącza się tuż po włączeniu JIT.
            // QEMU sprawdza obecność debuggera, więc dajemy mu czas na odłączenie.
            #if !targetEnvironment(simulator)
            try await Task.sleep(for: .seconds(1.5))
            // Debugger bez skryptu już się odłączył. Bez zatwierdzonego bufora procesor maszyny by nie ruszył.
            guard jitReady else {
                phase = .needsJIT
                return
            }
            #endif
            try await Task.detached(priority: .userInitiated) { try VMFiles.installIfNeeded() }.value

            let saved = VMFiles.readSaved()
            // Znacznik znika przed wczytaniem: nieudane wznowienie nie zapętli kolejnych startów.
            try? FileManager.default.removeItem(at: VMFiles.savedState)
            hasSavedState = false
            let config = saved ?? AppSettings.shared.machine
            activeConfig = config

            let boot = try Channel(label: "boot")
            let consoles = try (0..<Self.consoleCount).map { try Channel(label: "hvc\($0)") }
            let control = try Channel(label: "ctl")
            let monitor = try Channel(label: "qmp")
            self.control = control
            control.onData(queue: .main) { [weak self] data in
                MainActor.assumeIsolated { self?.receiveControl(data) }
            }
            sessions = consoles.enumerated().map { index, channel in
                TerminalSession(id: index, title: "hvc\(index)", channel: channel) { [weak self] cols, rows in
                    self?.sendControl("size \(index) \(cols) \(rows)")
                }
            } + [TerminalSession(id: Self.consoleCount, title: "Rozruch", channel: boot, onResize: nil)]

            halny_redirect_stderr(VMFiles.log.path)
            if config.usesGPU { try Self.prepareGPU(config.gpu ?? .off) }
            let args = Self.arguments(config: config, boot: boot, consoles: consoles, control: control, monitor: monitor,
                                      resume: saved != nil)
            let library = Bundle.main.bundlePath + "/Frameworks/qemu-aarch64-softmmu.framework/qemu-aarch64-softmmu"
            var error = [CChar](repeating: 0, count: 1024)
            let cArgs = args.map { strdup($0) }
            defer { cArgs.forEach { free($0) } }
            var pointers = cArgs.map { UnsafePointer($0) }
            let rc = pointers.withUnsafeMutableBufferPointer {
                halny_qemu_launch(library, Int32(args.count), $0.baseAddress, { code in
                    DispatchQueue.main.async { VMController.shared.qemuExited(code: code) }
                }, &error, error.count)
            }
            guard rc == 0 else { throw HalnyError(String(cString: error)) }
            launched = true

            let qmp = QMPClient(channel: monitor)
            qmp.onEvent = { [weak self] name, data in self?.handleEvent(name, data) }
            self.qmp = qmp
            try await qmp.execute("query-status")
            if saved != nil {
                while try await qmp.status("query-status") == "inmigrate" { try await Task.sleep(for: .milliseconds(50)) }
                try? FileManager.default.removeItem(at: VMFiles.state)
                try await qmp.execute("cont")
                sendControl("gpu on")
                sendControl("ping")
            }
            startedAt = .now
            if phase == .starting { phase = .running }
            await applyForwards()
            #if !targetEnvironment(simulator)
            if saved == nil { warnIfSilent() }
            #endif
        } catch {
            fail(error.localizedDescription)
        }
    }

    /// Firmware pisze na konsolę w pierwszych sekundach. Cisza oznacza, że procesor maszyny nie wykonuje kodu.
    private func warnIfSilent() {
        Task {
            try? await Task.sleep(for: .seconds(60))
            guard phase == .running, !sessions.contains(where: \.hasOutput) else { return }
            let log = (try? String(contentsOf: VMFiles.log, encoding: .utf8))?.suffix(400) ?? ""
            notice = "Maszyna nie ruszyła. Najczęściej oznacza to, że StikDebug nie użył skryptu legacy.js. "
                + "Zamknij aplikację i włącz JIT jeszcze raz.\n\n\(log)"
        }
    }

    private static let spiceSocket = "halny.spice"

    /// Ustawia sterownik Vulkan i ANGLE. Musi się wykonać przed wczytaniem QEMU.
    private static func prepareGPU(_ driver: GPUDriver) throws {
        guard let icd = Bundle.main.url(forResource: driver.rawValue, withExtension: "json", subdirectory: "vulkan") else {
            throw HalnyError("Brak sterownika \(driver.name) w aplikacji")
        }
        let directory = FileManager.default.temporaryDirectory
        setenv("VK_DRIVER_FILES", icd.path, 1)
        setenv("ANGLE_DEFAULT_PLATFORM", "metal", 1)
        setenv("XDG_RUNTIME_DIR", directory.path, 1)
        #if targetEnvironment(simulator)
        // SimMetalHost pada przy buforach argumentów. To ograniczenie symulatora, na telefonie zostają włączone.
        setenv("MVK_CONFIG_USE_METAL_ARGUMENT_BUFFERS", "0", 1)
        setenv("VK_LOADER_DEBUG", "error,warn,driver", 1)
        setenv("VIRGL_LOG_LEVEL", "debug", 1)
        #endif
        // Ścieżka gniazda uniksowego ma limit 104 bajtów, więc podajemy ją względnie.
        FileManager.default.changeCurrentDirectoryPath(directory.path)
        try? FileManager.default.removeItem(at: directory.appending(path: spiceSocket))
    }

    private static func arguments(config: MachineConfig, boot: Channel, consoles: [Channel], control: Channel,
                                  monitor: Channel, resume: Bool) -> [String] {
        #if targetEnvironment(simulator)
        let accel = "tcg,thread=multi,tb-size=128"
        #else
        // Bez uprawnienia dynamic-codesigning bufor JIT musi mieć osobne widoki RW i RX.
        let accel = "tcg,thread=multi,tb-size=128,split-wx=on"
        #endif
        var args = [
            "qemu-system-aarch64", "-nodefaults", "-no-user-config", "-display", "none", "-no-shutdown",
            "-L", VMFiles.directory.path,
            "-machine", "virt-10.0,gic-version=3", "-cpu", "cortex-a76", "-accel", accel,
            "-smp", "\(config.cpus)", "-m", "\(config.memoryMB)",
            "-bios", VMFiles.firmware.path,
            "-drive", "if=none,id=hd0,file=\(VMFiles.disk.path),format=qcow2,discard=unmap,detect-zeroes=unmap",
            "-device", "virtio-blk-pci,drive=hd0",
            "-netdev", "user,id=n0", "-device", "virtio-net-pci,netdev=n0,romfile=",
            "-device", "virtio-rng-pci",
            "-chardev", "socket,id=boot,fd=\(boot.guestFD)", "-serial", "chardev:boot",
            "-device", "virtio-serial-pci",
        ]
        for (i, console) in consoles.enumerated() {
            args += ["-chardev", "socket,id=con\(i),fd=\(console.guestFD)", "-device", "virtconsole,chardev=con\(i)"]
        }
        args += [
            "-chardev", "socket,id=ctl,fd=\(control.guestFD)",
            "-device", "virtserialport,chardev=ctl,name=halny.ctl",
            "-chardev", "socket,id=mon,fd=\(monitor.guestFD)", "-mon", "chardev=mon,mode=control",
        ]
        if config.usesGPU {
            // Karta wymaga wyjścia z OpenGL. Do gniazda SPICE nikt się nie łączy, służy tylko temu wyjściu.
            args += ["-spice", "unix=on,addr=\(spiceSocket),disable-ticketing=on,gl=on",
                     "-device", "virtio-gpu-gl-pci,hostmem=4G,blob=true,venus=true"]
        }
        if resume { args += ["-incoming", "file:\(VMFiles.state.path)", "-S"] }
        return args
    }

    // MARK: Sterowanie

    func pause() {
        guard phase == .running else { return }
        Task { await run { try await $0.execute("stop") } }
    }

    func resume() {
        guard phase == .paused else { return }
        Task {
            await run { try await $0.execute("cont") }
            sendControl("time \(Int(Date.now.timeIntervalSince1970))")
        }
    }

    func powerOff() {
        guard phase == .running else { return }
        guard agentReady else { forceOff(); return }
        sendControl("poweroff")
    }

    func forceOff() {
        Task {
            await run {
                try await $0.execute("stop")
                try await $0.execute("system_reset")
            }
            markStopped()
        }
    }

    func reboot() {
        guard phase == .running || phase == .paused else { return }
        Task {
            await run {
                try await $0.execute("system_reset")
                try await $0.execute("cont")
            }
            agentReady = false
            startedAt = .now
        }
    }

    private func restartInProcess() {
        phase = .starting
        Task {
            await run {
                try await $0.execute("system_reset")
                try await $0.execute("cont")
            }
            startedAt = .now
            if phase == .starting { phase = .running }
        }
    }

    private func run(_ body: (QMPClient) async throws -> Void) async {
        guard let qmp else { return }
        do { try await body(qmp) } catch { notice = error.localizedDescription }
    }

    // MARK: Tło i zapis stanu

    /// Zapisuje RAM i stan urządzeń do pliku mechanizmem migracji QEMU. Maszyna zostaje wstrzymana.
    private func saveState() async -> Bool {
        guard let qmp, let activeConfig else { return false }
        phase = .saving
        // W tle SwiftUI nie zgłasza zmian fazy, więc Live Activity odświeżamy sami.
        defer { LiveActivityManager.shared.update() }
        do {
            try await qmp.execute("stop")
            Autotest.shared.log("save: stop")
            try await qmp.execute("migrate-set-parameters", ["max-bandwidth": 1 << 40])
            try await qmp.execute("migrate", ["uri": "file:\(VMFiles.state.path)"])
            while true {
                let status = try await qmp.status("query-migrate")
                if status == "completed" { break }
                if status == "failed" || status == "cancelled" { throw HalnyError("QEMU przerwało zapis") }
                try await Task.sleep(for: .milliseconds(50))
            }
            Autotest.shared.log("save: gotowe")
            try JSONEncoder().encode(activeConfig).write(to: VMFiles.savedState, options: .atomic)
            hasSavedState = true
            phase = .paused
            return true
        } catch {
            try? FileManager.default.removeItem(at: VMFiles.state)
            Autotest.shared.log("save: \(error.localizedDescription)")
            notice = "Nie udało się zapisać stanu: \(error.localizedDescription)"
            phase = .paused
            return false
        }
    }

    /// Po wznowieniu dysk się zmienia, więc stary zapis nie może już zostać użyty.
    private func discardSavedState() {
        guard hasSavedState else { return }
        try? FileManager.default.removeItem(at: VMFiles.savedState)
        try? FileManager.default.removeItem(at: VMFiles.state)
        hasSavedState = false
    }

    /// Prosi agenta o odłączenie karty. Zwraca false, gdy jakiś program jej używa: wtedy zapis zabiłby jego obliczenia.
    private func detachGPU() async -> Bool {
        guard agentReady else { return false }
        gpuReply = nil
        sendControl("gpu off")
        for _ in 0..<60 where gpuReply == nil { try? await Task.sleep(for: .milliseconds(100)) }
        Autotest.shared.log("gpu: \(gpuReply ?? "brak odpowiedzi")")
        return gpuReply == "off"
    }

    /// Wołane, gdy aplikacja traci aktywność, czyli jeszcze przed przejściem do tła.
    /// Apple zaleca prosić o czas w tle jak najwcześniej.
    func prepareForBackground() {
        guard phase == .running, !AppSettings.shared.keepAlive else { return }
        requestBackgroundTime()
    }

    private func requestBackgroundTime() {
        guard backgroundTime == .invalid else { return }
        backgroundTime = UIApplication.shared.beginBackgroundTask(withName: "Zapis stanu VM") { [weak self] in
            Autotest.shared.log("save: koniec czasu w tle")
            self?.releaseBackgroundTime()
        }
    }

    private func releaseBackgroundTime() {
        guard backgroundTime != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTime)
        backgroundTime = .invalid
    }

    func enterBackground() {
        guard phase == .running, !AppSettings.shared.keepAlive else { return releaseBackgroundTime() }
        // iOS odrzuca polecenia GPU z tła, więc z kartą zawsze wstrzymujemy maszynę.
        let usesGPU = activeConfig?.usesGPU ?? false
        let autoSave = AppSettings.shared.autoSave
        guard usesGPU || autoSave else { return releaseBackgroundTime() }
        suspendedForBackground = true
        requestBackgroundTime()
        Autotest.shared.heartbeat()
        Autotest.shared.log("save: start, zadanie \(backgroundTime != .invalid)")
        backgroundTask = Task {
            var canSave = autoSave
            if canSave, usesGPU { canSave = await detachGPU() }
            if canSave { _ = await saveState() } else { await run { try await $0.execute("stop") } }
            releaseBackgroundTime()
        }
    }

    func enterForeground() {
        refresh()
        guard launched else { return }
        Task {
            if suspendedForBackground {
                await backgroundTask?.value
                suspendedForBackground = false
                discardSavedState()
                await run { try await $0.execute("cont") }
                if activeConfig?.usesGPU == true { sendControl("gpu on") }
            }
            if UIApplication.shared.applicationState == .active { releaseBackgroundTime() }
            sendControl("time \(Int(Date.now.timeIntervalSince1970))")
        }
    }

    // MARK: Przekierowania portów

    func applyForwards() async {
        guard let qmp else { return }
        let wanted = Set(AppSettings.shared.forwards
            .filter { (1024...65535).contains($0.host) && (1...65535).contains($0.guest) }
            .map { "\($0.host)|\($0.guest)" })
        for rule in appliedForwards.subtracting(wanted) {
            let host = rule.split(separator: "|")[0]
            // hostfwd_remove zawsze coś wypisuje, więc nie traktujemy tego jako błędu.
            _ = try? await qmp.execute("human-monitor-command", ["command-line": "hostfwd_remove n0 tcp:127.0.0.1:\(host)"])
            appliedForwards.remove(rule)
        }
        for rule in wanted.subtracting(appliedForwards) {
            let parts = rule.split(separator: "|")
            do {
                try await qmp.monitor("hostfwd_add n0 tcp:127.0.0.1:\(parts[0])-:\(parts[1])")
                appliedForwards.insert(rule)
            } catch {
                notice = "Port \(parts[0]): \(error.localizedDescription)"
            }
        }
    }

    // MARK: Zdarzenia

    private func handleEvent(_ name: String, _ data: [String: Any]) {
        switch name {
        case "SHUTDOWN": markStopped()
        case "RESET": agentReady = false
        case "STOP": if phase == .running { phase = .paused }
        case "RESUME": phase = .running
        default: break
        }
    }

    private func markStopped() {
        phase = .stopped
        agentReady = false
        startedAt = nil
        stats = GuestStats()
        cpuHistory = []
    }

    private func qemuExited(code: Int32) {
        let log = (try? String(contentsOf: VMFiles.log, encoding: .utf8)) ?? ""
        let tail = log.split(separator: "\n").suffix(4).joined(separator: "\n")
        fail(tail.isEmpty ? "QEMU zakończyło pracę (kod \(code))" : tail)
    }

    private func fail(_ message: String) {
        phase = .failed(message)
        agentReady = false
        startedAt = nil
        qmp?.failAll(HalnyError(message))
        qmp = nil
    }

    private func sendControl(_ line: String) { control?.send(line + "\n") }

    private func receiveControl(_ data: ArraySlice<UInt8>) {
        for line in controlLines.push(data) {
            let parts = line.split(separator: " ").map(String.init)
            if parts.first == "hello", parts.count >= 3 {
                guestVersion = "Alpine \(parts[1]) · Linux \(parts[2])"
                agentReady = true
                sendControl("time \(Int(Date.now.timeIntervalSince1970))")
                sendControl("ai \(AIServer.port) \(AppSettings.shared.apiToken)")
                sessions.forEach { $0.reportSize() }
                Autotest.shared.agentReady()
            } else if parts.first == "gpu", parts.count == 2 {
                gpuReply = parts[1]
            } else if parts.first == "stat", parts.count >= 8 {
                stats = GuestStats(cpu: Int(parts[1]) ?? 0, memoryUsedKB: Int(parts[2]) ?? 0, memoryTotalKB: Int(parts[3]) ?? 0,
                                   diskUsedKB: Int(parts[4]) ?? 0, diskTotalKB: Int(parts[5]) ?? 0,
                                   uptime: Int(parts[6]) ?? 0, load: parts[7])
                cpuHistory = Array((cpuHistory + [stats.cpu]).suffix(40))
                LiveActivityManager.shared.update()
            }
        }
    }
}
