import AppKit

final class NoticeSounds: NSObject, NSSoundDelegate {
    enum Cue: String {
        case complete, approval, question
        case quotaReset = "quota-reset"
        case quotaLow = "quota-low"
        case quotaCritical = "quota-critical"
    }

    private let defaults: UserDefaults
    private let key = "noticeSoundsEnabled"
    private var current: NSSound?
    private var pending: [Cue] = []

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        super.init()
    }

    var enabled: Bool {
        get { defaults.object(forKey: key) as? Bool ?? true }
        set {
            defaults.set(newValue, forKey: key)
            if !newValue {
                pending.removeAll()
                current?.stop()
                current = nil
            }
        }
    }

    func play(_ cue: Cue) {
        guard enabled else { return }
        if !pending.contains(cue) { pending.append(cue) }
        playNext()
    }

    private func playNext() {
        guard current == nil else { return }
        while let cue = pending.first {
            pending.removeFirst()
            guard let url = Bundle.main.url(forResource: cue.rawValue, withExtension: "wav", subdirectory: "NoticeSounds"),
                  let sound = NSSound(contentsOf: url, byReference: false) else { continue }
            sound.delegate = self
            current = sound
            if sound.play() { return }
            current = nil
        }
    }

    func sound(_ sound: NSSound, didFinishPlaying finishedPlaying: Bool) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.current === sound else { return }
            self.current = nil
            self.playNext()
        }
    }
}
