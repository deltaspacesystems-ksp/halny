import AVFoundation

/// Cisza odtwarzana w tle, dzięki której iOS nie usypia maszyny. Zużywa baterię, więc jest opcjonalna.
@MainActor
final class KeepAlive {
    static let shared = KeepAlive()
    private var engine: AVAudioEngine?

    func set(_ active: Bool) {
        if !active {
            engine?.stop()
            engine = nil
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            return
        }
        guard engine?.isRunning != true else { return }
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, options: .mixWithOthers)
            try AVAudioSession.sharedInstance().setActive(true)
            let engine = AVAudioEngine()
            let format = engine.outputNode.inputFormat(forBus: 0)
            let node = AVAudioSourceNode(format: format) { silence, _, _, buffers in
                for buffer in UnsafeMutableAudioBufferListPointer(buffers) {
                    if let data = buffer.mData { memset(data, 0, Int(buffer.mDataByteSize)) }
                }
                silence.pointee = true
                return noErr
            }
            engine.attach(node)
            engine.connect(node, to: engine.mainMixerNode, format: format)
            try engine.start()
            self.engine = engine
        } catch {
            VMController.shared.notice = "Praca w tle: \(error.localizedDescription)"
        }
    }
}
