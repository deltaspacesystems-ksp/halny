import SwiftTerm
import SwiftUI
import UIKit

/// Jedna konsola gościa. Widok żyje cały czas, więc historia nie ginie przy przełączaniu kart.
@MainActor
final class TerminalSession: NSObject, Identifiable, @preconcurrency TerminalViewDelegate {
    let id: Int
    let title: String
    let view: TerminalView
    let keys: KeyBarModel
    var tap: ((ArraySlice<UInt8>) -> Void)?
    private(set) var hasOutput = false
    private let channel: Channel
    private let onResize: ((Int, Int) -> Void)?
    private var size: (Int, Int)?

    init(id: Int, title: String, channel: Channel, onResize: ((Int, Int) -> Void)?) {
        self.id = id
        self.title = title
        self.channel = channel
        self.onResize = onResize
        let settings = AppSettings.shared
        let terminal = TerminalView(frame: CGRect(x: 0, y: 0, width: 390, height: 600),
                                    font: UIFont.monospacedSystemFont(ofSize: settings.fontSize, weight: .regular))
        view = terminal
        keys = KeyBarModel(view: terminal)
        super.init()
        view.terminalDelegate = self
        view.changeScrollback(5000)
        view.contentInsetAdjustmentBehavior = .never
        let bar = UIInputView(frame: CGRect(x: 0, y: 0, width: 390, height: 54), inputViewStyle: .default)
        bar.backgroundColor = .clear
        let host = UIHostingController(rootView: KeyBar(model: keys))
        host.view.backgroundColor = .clear
        host.view.frame = bar.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.safeAreaRegions = []
        bar.addSubview(host.view)
        keys.host = host
        view.inputAccessoryView = bar
        settings.theme.apply(to: view, fontSize: settings.fontSize)
        channel.onData(queue: .main) { [weak self] data in
            MainActor.assumeIsolated {
                self?.hasOutput = true
                self?.view.feed(byteArray: data)
                self?.tap?(data)
            }
        }
    }

    func type(_ text: String) { channel.send(text) }

    func reportSize() {
        if let size { onResize?(size.0, size.1) }
    }

    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
        guard newCols > 1, newRows > 1 else { return }
        size = (newCols, newRows)
        onResize?(newCols, newRows)
    }

    func send(source: TerminalView, data: ArraySlice<UInt8>) { channel.send(Array(data)) }
    func setTerminalTitle(source: TerminalView, title: String) {}
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
    func scrolled(source: TerminalView, position: Double) {}
    func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
    func bell(source: TerminalView) { UIImpactFeedbackGenerator(style: .light).impactOccurred() }

    func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {
        guard let url = URL(string: link), ["http", "https"].contains(url.scheme?.lowercased()) else { return }
        UIApplication.shared.open(url)
    }

    func clipboardCopy(source: TerminalView, content: Data) {
        UIPasteboard.general.string = String(decoding: content, as: UTF8.self)
    }

    /// Programy w VM nie mogą czytać schowka telefonu (OSC 52).
    func clipboardRead(source: TerminalView) -> Data? { nil }
}

struct TerminalHost: UIViewRepresentable {
    let session: TerminalSession
    let theme: TerminalTheme
    let fontSize: Double

    func makeUIView(context: Context) -> UIView { UIView() }

    func updateUIView(_ container: UIView, context: Context) {
        if session.view.superview !== container {
            container.subviews.forEach { $0.removeFromSuperview() }
            session.view.frame = container.bounds
            session.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            container.addSubview(session.view)
        }
        theme.apply(to: session.view, fontSize: fontSize)
    }
}
