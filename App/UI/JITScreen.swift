import SwiftUI

struct JITScreen: View {
    @Environment(\.openURL) private var openURL
    @State private var missing = false

    /// Skrypt legacy.js obsługuje "brk 0x69", którym QEMU z UTM prosi o strony wykonywalne.
    private var jitURL: URL {
        var parts = URLComponents(string: "stikjit://enable-jit")!
        parts.queryItems = [
            URLQueryItem(name: "pid", value: "\(ProcessInfo.processInfo.processIdentifier)"),
            URLQueryItem(name: "bundle-id", value: Bundle.main.bundleIdentifier),
            URLQueryItem(name: "script-name", value: "legacy.js"),
        ]
        return parts.url!
    }

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.04, green: 0.06, blue: 0.13), Color(red: 0.07, green: 0.3, blue: 0.38)],
                           startPoint: .top, endPoint: .bottom).ignoresSafeArea()
            ScrollView {
                VStack(spacing: 22) {
                    Image(systemName: "bolt.fill").font(.system(size: 54)).foregroundStyle(.cyan.gradient).padding(.top, 50)
                        .accessibilityHidden(true)
                    Text("Włącz JIT").font(.largeTitle.bold())
                    Text("Halny tłumaczy kod Alpine na kod telefonu w locie. iOS wymaga, żeby po każdym otwarciu aplikacji odblokował to StikDebug.")
                        .foregroundStyle(.secondary).multilineTextAlignment(.center)
                    VStack(alignment: .leading, spacing: 16) {
                        step(1, "Zainstaluj StikDebug i dodaj w nim plik parowania.")
                        step(2, "Włącz VPN, którego wymaga StikDebug.")
                        step(3, "Stuknij poniżej, a potem wróć tutaj.")
                    }
                    .padding(22).frame(maxWidth: .infinity, alignment: .leading)
                    .glassEffect(.regular, in: .rect(cornerRadius: 28))
                    if halny_is_debugged() {
                        Label("JIT jest włączony, ale brakuje skryptu legacy.js. Bez niego maszyna nie ruszy.",
                              systemImage: "exclamationmark.triangle.fill")
                            .font(.subheadline).foregroundStyle(.orange)
                    }
                    Text("W LiveContainer włącz w ustawieniach Halnego „Launch with JIT” i zaimportuj skrypt legacy.js ze StikDebug. Po włączeniu ekran może na chwilę zamarznąć.")
                        .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    Button {
                        openURL(jitURL) { accepted in missing = !accepted }
                    } label: {
                        Label("Włącz przez StikDebug", systemImage: "bolt.fill").font(.headline).frame(maxWidth: .infinity, minHeight: 38)
                    }
                    .buttonStyle(.glassProminent).tint(.cyan)
                    Link("Pobierz StikDebug", destination: URL(string: "https://github.com/StikDebug/StikDebug/releases/latest")!)
                        .buttonStyle(.glass)
                }
                .padding(24).frame(maxWidth: 520).frame(maxWidth: .infinity)
            }
        }
        .environment(\.colorScheme, .dark)
        .alert("Nie znaleziono StikDebug", isPresented: $missing) { Button("OK") {} } message: {
            Text("Zainstaluj StikDebug i spróbuj ponownie.")
        }
        .task {
            // Debugger może się podłączyć, gdy ten ekran jest już widoczny.
            while !Task.isCancelled {
                VMController.shared.refresh()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func step(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(n)").font(.headline.monospacedDigit()).foregroundStyle(.cyan)
            Text(text)
        }
    }
}
