import SwiftUI

struct SettingsScreen: View {
    @Bindable private var settings = AppSettings.shared
    private let vm = VMController.shared
    @State private var confirmReset = false
    @State private var resetError: String?

    private var canReset: Bool { vm.phase == .needsJIT || (vm.phase == .stopped && vm.sessions.isEmpty) }

    var body: some View {
        NavigationStack {
            Form {
                machine
                background
                terminal
                ports
                Section {
                    Button("Przywróć czysty system", role: .destructive) { confirmReset = true }.disabled(!canReset)
                } footer: {
                    Text("Dostępne, zanim maszyna wystartuje. Wyłącz automatyczne uruchamianie i otwórz aplikację ponownie.")
                }
                Section("Informacje") {
                    Link("Kod źródłowy (GPL-2.0)", destination: URL(string: "https://github.com/deltaspacesystems-ksp/halny")!)
                    LabeledContent("Silnik", value: "QEMU 10.0 · TCG JIT")
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Ustawienia")
            .onDisappear { Task { await vm.applyForwards() } }
            .confirmationDialog("Usunąć cały system?", isPresented: $confirmReset, titleVisibility: .visible) {
                Button("Usuń pliki i programy", role: .destructive) {
                    do { try VMFiles.reset() } catch { resetError = error.localizedDescription }
                }
            } message: { Text("Wszystkie pliki i pakiety w Alpine zostaną trwale usunięte.") }
            .alert("Nie udało się", isPresented: Binding(get: { resetError != nil }, set: { if !$0 { resetError = nil } })) {
                Button("OK") {}
            } message: { Text(resetError ?? "") }
        }
    }

    private var machine: some View {
        Section {
            Picker("Pamięć RAM", selection: $settings.memoryMB) {
                ForEach(Array(Set(AppSettings.memoryChoices + [settings.memoryMB])).sorted(), id: \.self) { Text("\($0) MB").tag($0) }
            }
            Stepper("Rdzenie: \(settings.cpus)", value: $settings.cpus, in: 1...AppSettings.maxCPUs)
            Toggle("Uruchamiaj po otwarciu", isOn: $settings.autoStart)
            Picker("GPU w Alpine", selection: $settings.gpu) {
                ForEach(GPUDriver.allCases) { Text($0.name).tag($0) }
            }
        } header: { Text("Maszyna") } footer: {
            Text("""
            Zmiany działają po wyłączeniu maszyny i ponownym otwarciu aplikacji.

            GPU w Alpine jest eksperymentalne i udostępnia programom Vulkan. Z włączonym GPU nie da się zapisać stanu, \
            więc gdy iOS zamknie aplikację, Alpine uruchomi się od nowa.
            """)
        }
    }

    private var background: some View {
        Section {
            Toggle("Działaj w tle", isOn: $settings.keepAlive)
            Toggle("Zapisuj stan przy wyjściu", isOn: $settings.autoSave).disabled(settings.keepAlive || settings.gpu != .off)
            Toggle("Live Activity", isOn: $settings.liveActivity)
        } header: { Text("Praca w tle") } footer: {
            Text("Działanie w tle utrzymuje maszynę przy życiu kosztem baterii. Model AI działa tylko na pierwszym planie.")
        }
    }

    private var terminal: some View {
        Section("Terminal") {
            ScrollView(.horizontal) {
                HStack(spacing: 12) { ForEach(TerminalTheme.all) { swatch($0) } }.padding(.vertical, 4)
            }
            .scrollIndicators(.hidden)
            Stepper("Rozmiar czcionki: \(Int(settings.fontSize))", value: $settings.fontSize, in: 8...28)
        }
    }

    private var ports: some View {
        Section {
            ForEach($settings.forwards) { $rule in
                HStack {
                    TextField("Telefon", value: $rule.host, format: .number.grouping(.never))
                    Image(systemName: "arrow.right").foregroundStyle(.secondary)
                    TextField("Alpine", value: $rule.guest, format: .number.grouping(.never))
                }
                .keyboardType(.numberPad).monospacedDigit()
            }
            .onDelete { settings.forwards.remove(atOffsets: $0) }
            Button("Dodaj port", systemImage: "plus") { settings.forwards.append(PortForward(host: 8080, guest: 80)) }
        } header: { Text("Porty") } footer: {
            Text("Port telefonu (od 1024) prowadzi do portu w Alpine. Jest dostępny tylko na tym telefonie, np. w Safari pod 127.0.0.1.")
        }
    }

    private func swatch(_ theme: TerminalTheme) -> some View {
        let active = settings.theme.id == theme.id
        return Button { settings.themeID = theme.id } label: {
            VStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 3) {
                        ForEach(1..<7, id: \.self) { Circle().fill(Color(uiColor: TerminalTheme.ui(theme.ansi[$0]))).frame(width: 7) }
                    }
                    Text("~ ❯ ls").font(.caption.monospaced()).foregroundStyle(Color(uiColor: TerminalTheme.ui(theme.foreground)))
                }
                .frame(width: 92, height: 58)
                .background(theme.backgroundColor, in: .rect(cornerRadius: 14))
                .overlay { RoundedRectangle(cornerRadius: 14).stroke(active ? Color.cyan : .gray.opacity(0.3), lineWidth: active ? 3 : 1) }
                Text(theme.name).font(.caption)
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}
