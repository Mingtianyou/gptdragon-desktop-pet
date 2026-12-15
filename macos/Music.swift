import AppKit
import ImageIO

struct MusicPlayback {
    let trackID: String
    let playlistID: String?
    let title: String
    let duration: Double
    let position: Double
    let volume: Int
    let bpm: Int?
    let playing: Bool
    let sampledAt: TimeInterval
    var performer: String = ""

    func elapsed(at time: TimeInterval) -> Double {
        min(duration, max(0, position + (playing ? max(0, time - sampledAt) : 0)))
    }
}

struct MusicPlaylist {
    struct Track: Equatable {
        let id: String
        let name: String
    }
    let id: String
    let tracks: [Track]
}

// Keep Apple Events and image decoding off the UI thread. Never open Music.
protocol LyricsMetadataSource: AnyObject {
    func fetchLyrics(_ id: String, completion: @escaping (String,String) -> Void)
}

final class MusicMonitor: LyricsMetadataSource {
    enum State { case stopped, playingSong, unavailable }
    enum Sample { case playback(MusicPlayback), other, failure(Int?) }
    enum Command {
        case previous, next, toggle, seek(String, Double), volume(Int)
    }

    var didChange: ((State) -> Void)?
    var didUpdate: (() -> Void)?
    private let queue = DispatchQueue(label: "local.codex.gptdragon.music", qos: .utility)
    private let isMusicRunning: () -> Bool
    private let readSample: () -> Sample
    private var timer: Timer?
    private var pauseTimer: Timer?
    private var pausedSince: TimeInterval?
    private var observers: [NSObjectProtocol] = []
    private var musicObserver: NSObjectProtocol?
    private var refreshPending = false
    private var generation = 0
    private var lifecycle = 0
    private var busy = false
    private var commandPending = false
    private var interruptedAt: TimeInterval?
    private var denied = false
    var automationDenied: Bool { denied }
    private(set) var lastSuccessfulRead: Date?

    func retryAutomation() {
        denied = false
        refresh()
    }
    private(set) var enabled = false
    private(set) var state: State = .stopped
    private(set) var playback: MusicPlayback?

    init(isMusicRunning: @escaping () -> Bool = { !NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Music").isEmpty },
         readSample: @escaping () -> Sample = MusicMonitor.readMusic) {
        self.isMusicRunning = isMusicRunning
        self.readSample = readSample
    }

    func start() {
        stop()
        enabled = true
        denied = false
        musicObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.Music.playerInfo"), object: nil, queue: .main
        ) { [weak self] _ in self?.playbackDidChange() }
        let notifications = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            observers.append(notifications.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                guard (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?
                    .bundleIdentifier == "com.apple.Music" else { return }
                if name == NSWorkspace.didTerminateApplicationNotification { self?.invalidatePlayer() }
                else { self?.playbackDidChange() }
            })
        }
        // Notifications cover normal track changes. Avoid fast background polling.
        let t = Timer(timeInterval: 5, repeats: true) { [weak self] _ in self?.refresh() }
        t.tolerance = 0.8
        RunLoop.main.add(t, forMode: .common)
        timer = t
        refresh()
    }

    func stop() {
        enabled = false
        lastSuccessfulRead = nil
        timer?.invalidate()
        timer = nil
        if let musicObserver { DistributedNotificationCenter.default().removeObserver(musicObserver) }
        musicObserver = nil
        let notifications = NSWorkspace.shared.notificationCenter
        for observer in observers { notifications.removeObserver(observer) }
        observers.removeAll()
        invalidatePlayer()
    }

    private func invalidatePlayer() {
        lifecycle += 1
        generation += 1
        busy = false
        commandPending = false
        refreshPending = false
        clearPause()
        publish(nil, state: .stopped)
    }

    func playbackDidChange() {
        guard enabled, !denied else { return }
        if busy { refreshPending = true } else { refresh() }
    }

    func refresh() {
        guard enabled else { return }
        guard isMusicRunning() else {
            if busy || playback != nil || pausedSince != nil || state != .stopped { invalidatePlayer() }
            return
        }
        guard !busy, !denied, !commandPending else { return }
        generation += 1
        busy = true
        let request = generation, read = readSample
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self, self.busy, self.generation == request, self.playback == nil else { return }
            // Keep the request in flight if macOS is asking for Automation consent.
            self.publish(nil, state: .unavailable)
        }
        queue.async { [weak self] in
            let sample = read()
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == request, self.enabled else { return }
                self.busy = false
                guard self.isMusicRunning() else { self.invalidatePlayer(); return }
                if case .failure(-1743) = sample {
                    self.denied = true
                    self.clearPause()
                    self.publish(nil, state: .unavailable)
                    return
                }
                if case .failure = sample {} else { self.lastSuccessfulRead = Date() }
                if self.commandPending { return }
                if self.refreshPending {
                    self.refreshPending = false
                    self.refresh()
                    return
                }
                self.apply(sample)
            }
        }
    }

    private func apply(_ sample: Sample) {
        if case .playback = sample { interruptedAt = nil }
        else if playback != nil {
            let now = ProcessInfo.processInfo.systemUptime
            if interruptedAt == nil { interruptedAt = now }
            if now - (interruptedAt ?? now) < 1.4 {
                let token = generation
                DispatchQueue.main.asyncAfter(deadline:.now() + 0.38) { [weak self] in
                    if self?.generation == token { self?.refresh() }
                }
                return
            }
        }
        switch sample {
        case .playback(let snapshot) where snapshot.playing:
            clearPause()
            publish(snapshot, state: .playingSong)
        case .playback(let snapshot):
            guard playback != nil || pausedSince != nil else {
                publish(nil, state: .stopped)
                return
            }
            if pausedSince == nil {
                pausedSince = snapshot.sampledAt
                let remaining = max(0, 300 - (ProcessInfo.processInfo.systemUptime - snapshot.sampledAt))
                let timer = Timer(timeInterval: remaining, repeats: false) { [weak self] _ in
                    guard let self, self.pausedSince != nil else { return }
                    self.publish(nil, state: .stopped)
                }
                timer.tolerance = 1
                RunLoop.main.add(timer, forMode: .common)
                pauseTimer = timer
            }
            let elapsed = ProcessInfo.processInfo.systemUptime - (pausedSince ?? snapshot.sampledAt)
            publish(elapsed < 300 ? snapshot : nil, state: .stopped)
        case .other:
            clearPause()
            publish(nil, state: .stopped)
        case .failure:
            publish(nil, state: .unavailable)
        }
    }

    private func clearPause() {
        pausedSince = nil
        pauseTimer?.invalidate()
        pauseTimer = nil
    }

    private func publish(_ next: MusicPlayback?, state value: State) {
        let stateChanged = state != value
        let hadPlayback = playback != nil
        state = value
        playback = next
        if stateChanged { didChange?(value) }
        if hadPlayback || next != nil { didUpdate?() }
    }

    func perform(_ command: Command, completion: @escaping (Bool) -> Void = { _ in }) {
        guard enabled, !denied, !commandPending, playback != nil,
              let source = Self.commandSource(command), isMusicRunning() else { completion(false); return }
        commandPending = true
        let current = lifecycle
        queue.async { [weak self] in
            let (value, _) = Self.evaluate(source)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.lifecycle == current else { completion(false); return }
                self.commandPending = false
                self.refreshPending = false
                completion(value?.booleanValue == true)
                self.refresh()
            }
        }
    }

    func fetchPlaylist(id: String, around trackID: String, completion: @escaping (MusicPlaylist?) -> Void) {
        guard enabled, !denied, isMusicRunning(), Self.validID(id), Self.validID(trackID) else { completion(nil); return }
        let current = lifecycle
        queue.async { [weak self] in
            let list = Self.readPlaylist(id: id, around: trackID)
            DispatchQueue.main.async { [weak self] in
                guard self?.lifecycle == current else { completion(nil); return }
                completion(list)
            }
        }
    }

    func fetchArtwork(trackIDs: [String], playlistID: String?, completion: @escaping ([String: NSImage]) -> Void) {
        let keys = Array(trackIDs.filter(Self.validID).prefix(6))
        guard enabled, !denied, isMusicRunning(), !keys.isEmpty,
              playlistID.map(Self.validID) ?? true else { completion([:]); return }
        let current = lifecycle
        queue.async { [weak self] in
            let decoded = Self.readArtwork(keys, playlistID: playlistID)
            DispatchQueue.main.async { [weak self] in
                guard self?.lifecycle == current else { completion([:]); return }
                completion(decoded.mapValues { NSImage(cgImage: $0, size: .zero) })
            }
        }
    }

    func fetchLyrics(_ id: String, completion: @escaping (String,String) -> Void) {
        guard enabled, !denied, isMusicRunning(), Self.validID(id) else { completion("",""); return }
        let token = lifecycle
        queue.async { [weak self] in
            let (value, _) = Self.evaluate("""
            tell application "/System/Applications/Music.app"
                with timeout of 3 seconds
                    set itemRef to current track
                    if persistent ID of itemRef is not "\(id)" then return missing value
                    set bodyText to ""
                    try
                        set bodyText to lyrics of itemRef
                    end try
                    if bodyText is missing value then set bodyText to ""
                    set artistText to artist of itemRef
                    if artistText is missing value then set artistText to ""
                    if persistent ID of current track is not "\(id)" then return missing value
                    return {artistText, bodyText}
                end timeout
            end tell
            """)
            let artist = value?.atIndex(1)?.stringValue ?? ""
            let raw = value?.atIndex(2)?.stringValue ?? ""
            DispatchQueue.main.async { [weak self] in
                guard self?.lifecycle == token else {return}
                completion(artist,raw)
            }
        }
    }

    private static func validID(_ id: String) -> Bool {
        !id.isEmpty && id.utf8.count <= 32 &&
            id.utf8.allSatisfy { (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) }
    }

    private static func evaluate(_ source: String) -> (NSAppleEventDescriptor?, Int?) {
        var error: NSDictionary?
        let guarded = "if application \"/System/Applications/Music.app\" is not running then return missing value\n" +
            "with timeout of 3 seconds\n" + source + "\nend timeout"
        let result = NSAppleScript(source: guarded)?.executeAndReturnError(&error)
        if let error { return (nil, error[NSAppleScript.errorNumber] as? Int) }
        return (result, nil)
    }

    static func readMusic() -> Sample {
        let (value, error) = evaluate("""
        tell application "/System/Applications/Music.app"
            set playbackState to player state
            if playbackState is not playing and playbackState is not paused then return false
            set activeTrack to current track
            if media kind of activeTrack is not song then return false
            set sourceID to ""
            try
                set sourceID to persistent ID of current playlist
            end try
            set tempoValue to 0
            try
                set tempoValue to bpm of activeTrack
            end try
            set performerText to ""
            try
                if artist of activeTrack is not missing value then set performerText to artist of activeTrack
            end try
            return {persistent ID of activeTrack, sourceID, name of activeTrack, duration of activeTrack, player position, sound volume, tempoValue, playbackState is playing, performerText}
        end tell
        """)
        guard let value else { return .failure(error) }
        if value.numberOfItems == 0 { return .other }
        guard value.numberOfItems >= 8, let trackID = value.atIndex(1)?.stringValue, validID(trackID),
              let duration = value.atIndex(4)?.doubleValue, duration.isFinite, duration > 0,
              let position = value.atIndex(5)?.doubleValue, position.isFinite else { return .other }
        let source = value.atIndex(2)?.stringValue
        let bpm = Int(value.atIndex(7)?.int32Value ?? 0)
        return .playback(MusicPlayback(trackID: trackID, playlistID: source.flatMap { validID($0) ? $0 : nil },
            title: value.atIndex(3)?.stringValue ?? "Apple Music", duration: duration, position: position,
            volume: min(100, max(0, Int(value.atIndex(6)?.int32Value ?? 0))),
            bpm: (30...300).contains(bpm) ? bpm : nil, playing: value.atIndex(8)?.booleanValue ?? false,
            sampledAt: ProcessInfo.processInfo.systemUptime, performer:value.atIndex(9)?.stringValue ?? ""))
    }

    private static func commandSource(_ command: Command) -> String? {
        let script: String
        switch command {
        case .previous: script = "previous track"
        case .next: script = "next track"
        case .toggle: script = "playpause"
        case .seek(let id, let position):
            guard validID(id), position.isFinite, (0...86400).contains(position) else { return nil }
            script = """
            if persistent ID of current track is not "\(id)" then return false
            set player position to \(position)
            """
        case .volume(let volume): script = "set sound volume to \(min(100, max(0, volume)))"
        }
        return "tell application \"/System/Applications/Music.app\"\n\(script)\nreturn true\nend tell"
    }

    private static func readPlaylist(id: String, around trackID: String) -> MusicPlaylist? {
        let (list, _) = evaluate("""
        tell application "/System/Applications/Music.app"
            set sourceList to current playlist
            if persistent ID of sourceList is not "\(id)" then return missing value
            set itemCount to count of tracks of sourceList
            if itemCount is 0 then return missing value
            set firstIndex to 1
            if itemCount > 100 then
                try
                    set trackIndex to index of (first track of sourceList whose persistent ID is "\(trackID)")
                    if trackIndex > 20 and trackIndex <= itemCount then set firstIndex to trackIndex - 20
                end try
            end if
            set lastIndex to firstIndex + 99
            if lastIndex > itemCount then set lastIndex to itemCount
            set sourceItems to a reference to (tracks firstIndex thru lastIndex of sourceList)
            return {persistent ID of sourceItems, name of sourceItems, media kind of sourceItems}
        end tell
        """)
        guard let list, let ids = list.atIndex(1), let names = list.atIndex(2), let kinds = list.atIndex(3),
              ids.numberOfItems > 0 else { return nil }
        var seen = Set<String>()
        let tracks: [MusicPlaylist.Track] = (1...ids.numberOfItems).compactMap { index in
            // Compare the four-character "song" enumerator from Music's scripting dictionary.
            guard kinds.atIndex(index)?.enumCodeValue == 0x6B4D6453,
                  let key = ids.atIndex(index)?.stringValue, validID(key), seen.insert(key).inserted,
                  let name = names.atIndex(index)?.stringValue else { return nil }
            return .init(id: key, name: name)
        }
        return tracks.isEmpty ? nil : MusicPlaylist(id: id, tracks: tracks)
    }

    private static func readArtwork(_ ids: [String], playlistID: String?) -> [String: CGImage] {
        let keys = ids.map { "\"\($0)\"" }.joined(separator: ", ")
        let lookup = playlistID.map { id in
            """
            if persistent ID of activeTrack is not wantedID then
                if persistent ID of current playlist is not "\(id)" then return outputList
                set activeTrack to first track of current playlist whose persistent ID is wantedID
            end if
            """
        } ?? "if persistent ID of activeTrack is not wantedID then return outputList"
        let (items, _) = evaluate("""
        tell application "/System/Applications/Music.app"
            set outputList to {}
            repeat with itemID in {\(keys)}
                try
                    set wantedID to contents of itemID
                    set activeTrack to current track
                    \(lookup)
                    set end of outputList to {wantedID, raw data of artwork 1 of activeTrack}
                end try
            end repeat
            return outputList
        end tell
        """)
        guard let items, items.numberOfItems > 0 else { return [:] }
        var images: [String: CGImage] = [:]
        for index in 1...items.numberOfItems {
            guard let item = items.atIndex(index), let id = item.atIndex(1)?.stringValue,
                  let data = item.atIndex(2)?.data, !data.isEmpty, data.count <= 16 * 1024 * 1024,
                  let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 96
                  ] as CFDictionary) else { continue }
            images[id] = thumbnail
        }
        return images
    }
}
