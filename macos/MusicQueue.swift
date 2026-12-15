import AppKit
import ApplicationServices
import CoreFoundation

enum MusicQueueSnapshot: Equatable {
    case permissionRequired
    case sidebarClosed
    case unavailable
    case empty
    struct Item: Equatable {
        let title: String
        let trackID: UInt64?
        let playlistItemID: UInt64?
    }
    case saved([Item])
    case upcoming([String])

    var entries: [String] {
        if case .saved(let items) = self { return items.map(\.title) }
        if case .upcoming(let entries) = self { return entries }
        return []
    }
}

// Music writes shuffle and Play Next changes to its playback queue file.
// It advances the current item separately, so anchor each read to live playback.
struct SavedMusicQueue {
    private typealias Entry = MusicQueueSnapshot.Item

    private let playlistID: UInt64
    private let rows: [Entry]
    private let repeats: Bool

    init?(data: Data) {
        guard let root = (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) as? [String: Any],
              root["version"] as? Int == 1,
              let repeatMode = root["repeatMode"] as? String, ["off", "all"].contains(repeatMode),
              let segments = root["sega"] as? [[String: Any]], segments.count == 1, let segment = segments.first,
              let source = segment["tlSrc"] as? [String: Any],
              let playlist = source["conPlCD"] as? [String: Any],
              let identifiers = playlist["identifiers"] as? [String: Any],
              let libraryID = identifiers["libraryItemID"] as? String,
              let field = libraryID.split(separator: "-").first(where: { $0.hasPrefix("PID:0x") }),
              let playlistID = UInt64(field.dropFirst(6), radix: 16), playlistID != 0,
              let mode = root["shuffleMode"] as? String, ["off", "tracks", "albums"].contains(mode),
              let lists = segment["items"] as? [String: Any],
              let list = lists[mode == "off" ? "list" : "shuffledList"] as? [String: Any],
              let items = list["items"] as? [String: Any],
              let raw = items["iar"] as? [[String: Any]], (1...10_000).contains(raw.count) else { return nil }

        let rows = raw.compactMap { row -> Entry? in
            guard let item = row["pm"] as? [String: Any],
                  let title = item["name"] as? String, !title.isEmpty, title.count <= 400 else { return nil }
            let ids = item["piObjSpec"] as? [String: Any]
            return Entry(title: title, trackID: Self.id(ids?["tID"]), playlistItemID: Self.id(ids?["piID"]))
        }
        guard rows.count == raw.count else { return nil }
        self.playlistID = playlistID
        self.rows = rows
        repeats = repeatMode == "all"
    }

    func upcoming(for playback: MusicPlayback, limit: Int, minimumRepeatEntries: Int) -> MusicQueueSnapshot? {
        guard let source = playback.playlistID.flatMap({ UInt64($0, radix: 16) }), source == playlistID,
              let track = UInt64(playback.trackID, radix: 16), track != 0,
              !playback.title.isEmpty, limit > 0 else { return nil }
        let ids = rows.indices.filter { rows[$0].trackID == track || rows[$0].playlistItemID == track }
        let candidates = ids.isEmpty ? rows.indices.filter { rows[$0].title == playback.title } : ids
        guard candidates.count == 1, let index = candidates.first, rows[index].title == playback.title else { return nil }
        let next = Array(rows.dropFirst(index + 1).prefix(limit))
        // The live queue can include the next repeat beyond the saved segment.
        // Keep the fallback for short tails without discarding longer saved tails.
        if next.isEmpty { return repeats ? nil : .empty }
        return .saved(next)
    }

    private static func id(_ value: Any?) -> UInt64? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        let id = number.uint64Value
        return id == 0 ? nil : id
    }
}

// Fall back to Music's actual queue panel. An ordinary playlist isn't a queue.
final class MusicQueueReader {
    enum Row: Equatable {
        case upcomingHeader, historyHeader, track(String), other
    }

    private let worker = DispatchQueue(label: "local.codex.gptdragon.music-queue", qos: .utility)
    // The table includes playback history, even when the queue is scrolled to its beginning.
    private static let scanLimit = 640
    private static let savedLimit = 100
    private static let accessibilityLimit = 10
    private static let bundleID = "com.apple.Music"
    private static let maxFileBytes = 4 * 1024 * 1024
    private let queueFile = FileManager.default.urls(for: .musicDirectory, in: .userDomainMask).first?
        .appendingPathComponent("Music/Music Library.musiclibrary/Preferences/Queue.dat")

    private struct FileStamp: Equatable {
        let inode: UInt64
        let modified: Date
        let size: Int

        init?(at url: URL) {
            guard let info = try? FileManager.default.attributesOfItem(atPath: url.path),
                  info[.type] as? FileAttributeType == .typeRegular,
                  let inode = info[.systemFileNumber] as? NSNumber,
                  let modified = info[.modificationDate] as? Date,
                  let size = info[.size] as? Int, (1...MusicQueueReader.maxFileBytes).contains(size) else { return nil }
            self.inode = inode.uint64Value
            self.modified = modified
            self.size = size
        }
    }

    private var cachedQueue: (stamp: FileStamp, queue: SavedMusicQueue?)?

    private func readSavedQueue(for playback: MusicPlayback) -> MusicQueueSnapshot? {
        guard let queueFile, let stamp = FileStamp(at: queueFile) else { cachedQueue = nil; return nil }
        if cachedQueue?.stamp != stamp {
            guard let handle = try? FileHandle(forReadingFrom: queueFile) else { return nil }
            defer { try? handle.close() }
            guard let data = try? handle.read(upToCount: stamp.size + 1), data.count == stamp.size,
                  FileStamp(at: queueFile) == stamp else { return nil }
            guard let parsed = SavedMusicQueue(data: data) else { cachedQueue = nil; return nil }
            cachedQueue = (stamp, parsed)
        }
        return cachedQueue?.queue?.upcoming(for: playback, limit: Self.savedLimit,
                                           minimumRepeatEntries: Self.accessibilityLimit)
    }

    func read(playback: MusicPlayback, openIfNeeded: Bool = false, _ completion: @escaping (MusicQueueSnapshot) -> Void) {
        guard let player = NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleID).first
              else { completion(.unavailable); return }
        let pid = player.processIdentifier
        worker.async {
            if let snapshot = self.readSavedQueue(for: playback) {
                DispatchQueue.main.async { completion(snapshot) }
                return
            }
            guard AXIsProcessTrusted() else {
                DispatchQueue.main.async { completion(.permissionRequired) }
                return
            }
            let app = Self.accessibleApp(pid)
            let snapshot = Self.read(from: app)
            if snapshot == .sidebarClosed, openIfNeeded,
               Self.openQueue(in: Self.windows(of: app)) {
                // The explicit queue click can reveal Music's sidebar while
                // leaving its window in the background. Give AppKit one turn.
                self.worker.asyncAfter(deadline: .now() + 0.18) {
                    let next = Self.read(from: app)
                    DispatchQueue.main.async { completion(next) }
                }
                return
            }
            DispatchQueue.main.async { completion(snapshot) }
        }
    }

    // The Music queue is an ordered AX table. Only confirm a row in that
    // table, after checking the live player, the item and the focused window.
    func choose(_ index: Int, snapshot: MusicQueueSnapshot, playback: MusicPlayback,
                completion: @escaping (Bool) -> Void) {
        guard snapshot.entries.indices.contains(index), AXIsProcessTrusted(),
              let player = NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleID).first
        else { completion(false); return }
        let pid = player.processIdentifier
        worker.async {
            let app = Self.accessibleApp(pid)
            if Self.queuePanel(in: Self.windows(of: app)) == nil,
               Self.openQueue(in: Self.windows(of: app)) { Thread.sleep(forTimeInterval: 0.35) }
            let ok = self.selectRow(app: app, pid: pid, index: index, snapshot: snapshot, playback: playback)
            DispatchQueue.main.async { completion(ok) }
        }
    }

    private func selectRow(app: AXUIElement, pid: pid_t, index: Int, snapshot: MusicQueueSnapshot,
                           playback: MusicPlayback) -> Bool {
        guard let window = Self.windows(of: app).first(where: { Self.queuePanel(in: [$0]) != nil }),
              Self.attribute(window, kAXMinimizedAttribute) as? Bool != true,
              let panel = Self.queuePanel(in: [window]),
              let table = Self.find(in: Self.children(panel), matching: { Self.string($0,kAXRoleAttribute) == kAXTableRole }),
              let rows = Self.attribute(table, kAXRowsAttribute) as? [AXUIElement], rows.count <= Self.scanLimit else { return false }
        let titles = snapshot.entries
        let name = titles[index]
        guard titles.filter({ $0 == name }).count == 1 else { return false }
        let targetID: UInt64?
        if case .saved(let items) = snapshot {
            guard let id = items[index].trackID, id != UInt64(playback.trackID, radix: 16),
                  items.filter({ $0.trackID == id }).count == 1 else { return false }
            targetID = id
        } else { targetID = nil }
        let deadline = ProcessInfo.processInfo.systemUptime + 2
        var offset = -1
        for row in rows {
            guard ProcessInfo.processInfo.systemUptime < deadline else { return false }
            switch Self.classify(row, includeTrackTitle: offset >= 0) {
            case .upcomingHeader: offset = 0
            case .track(let label) where offset >= 0:
                let expected = titles[offset].split(whereSeparator: \.isWhitespace).joined(separator: " ")
                guard !expected.isEmpty, label == expected || label.hasPrefix(expected + " ") else { return false }
                if offset < index { offset += 1; continue }
                guard case .playback(let live) = MusicMonitor.readMusic(), live.trackID == playback.trackID,
                      live.playlistID == playback.playlistID else { return false }
                if targetID != nil && readSavedQueue(for: live) != snapshot { return false }
                guard AXUIElementSetAttributeValue(table,kAXSelectedRowsAttribute as CFString,[row] as CFArray) == .success,
                      AXUIElementSetAttributeValue(table,kAXFocusedAttribute as CFString,kCFBooleanTrue) == .success else { return false }
                Thread.sleep(forTimeInterval: 0.08)
                guard Self.classify(row,includeTrackTitle:true) == .track(label),
                      Self.attribute(row,kAXSelectedAttribute) as? Bool == true,
                      let selected = Self.attribute(table,kAXSelectedRowsAttribute) as? [AXUIElement],
                      selected.count == 1, CFEqual(selected[0],row),
                      NSRunningApplication(processIdentifier:pid)?.bundleIdentifier == Self.bundleID,
                      let down = CGEvent(keyboardEventSource:nil,virtualKey:36,keyDown:true),
                      let up = CGEvent(keyboardEventSource:nil,virtualKey:36,keyDown:false),
                      let focused = Self.attribute(app,kAXFocusedUIElementAttribute), CFEqual(focused,table) else { return false }
                down.flags = []; up.flags = []
                down.postToPid(pid); up.postToPid(pid)
                for delay in [0.22, 0.38, 0.7, 1.0] {
                    Thread.sleep(forTimeInterval: delay)
                    guard case .playback(let after) = MusicMonitor.readMusic(), after.trackID != live.trackID else { continue }
                    if let targetID { return UInt64(after.trackID, radix:16) == targetID }
                    return name == after.title || name.hasPrefix(after.title + " ")
                }
                return false
            case .historyHeader, .other: if offset >= 0 { return false }
            default: break
            }
        }
        return false
    }

    func showAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    // Only an explicit click on the fallback raises Music's window.
    func showInMusic() {
        guard let player = NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleID).first else { return }
        player.activate(options: [])
        guard AXIsProcessTrusted() else { return }
        let pid = player.processIdentifier
        worker.async {
            let app = Self.accessibleApp(pid)
            let roots = Self.windows(of: app)
            if let window = roots.first { AXUIElementPerformAction(window, kAXRaiseAction as CFString) }
            guard Self.queuePanel(in: roots) == nil else { return }
            _ = Self.openQueue(in: roots)
        }
    }

    private static func openQueue(in roots: [AXUIElement]) -> Bool {
        guard let button = find(in: roots, matching: {
            string($0, "AXIdentifier") == "Music.miniPlayer.queueButton"
        }) else { return false }
        return AXUIElementPerformAction(button, kAXPressAction as CFString) == .success
    }

    private static func accessibleApp(_ pid: pid_t) -> AXUIElement {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.12)
        return app
    }

    private static func read(from app: AXUIElement) -> MusicQueueSnapshot {
        let roots = windows(of: app)
        guard let panel = queuePanel(in: roots) else { return roots.isEmpty ? .unavailable : .sidebarClosed }
        guard let table = find(in: children(panel), matching: { string($0, kAXRoleAttribute) == kAXTableRole })
            else { return .unavailable }
        if let parent = attribute(table, kAXParentAttribute), CFGetTypeID(parent) == AXUIElementGetTypeID(),
           children(parent as! AXUIElement).contains(where: { labels(of: $0).contains(where: historyHeaders.contains) }) {
            // The sticky History header proves the viewport starts in
            // history. If the start of the queue and all requested rows follow
            // within the viewport, there is no need to scan offscreen rows.
            let visible = attribute(table, kAXVisibleRowsAttribute) as? [AXUIElement] ?? children(table)
            var visibleParser = Parser()
            for row in visible.prefix(26) {
                visibleParser.consume(classify(row, includeTrackTitle: visibleParser.started))
                if visibleParser.finished { break }
            }
            if visibleParser.result.entries.count == accessibilityLimit { return visibleParser.result }
        }
        var count: CFIndex = 0
        guard AXUIElementGetAttributeValueCount(table, kAXRowsAttribute as CFString, &count) == .success,
              count > 0 else { return .unavailable }
        // AXRows is the data order; AXVisibleRows can start halfway through
        // history or the queue and is deliberately never used as a substitute.
        if let reportedCount = attribute(table, "AXRowCount") as? NSNumber, reportedCount.intValue != count {
            return .unavailable
        }
        let deadline = ProcessInfo.processInfo.systemUptime + 1.15
        var parser = Parser()
        let scanCount = min(count, scanLimit)
        for start in stride(from: 0, to: scanCount, by: 40) {
            guard ProcessInfo.processInfo.systemUptime < deadline else { return .unavailable }
            var batch: CFArray?
            let length = min(scanCount - start, 40)
            guard AXUIElementCopyAttributeValues(table, kAXRowsAttribute as CFString, start, length, &batch) == .success,
                  let rows = batch as? [AXUIElement], rows.count == length else { return .unavailable }
            for row in rows {
                guard ProcessInfo.processInfo.systemUptime < deadline else { return .unavailable }
                parser.consume(classify(row, includeTrackTitle: parser.started))
                if parser.finished { return parser.result }
            }
        }
        return scanCount == count ? parser.result : .unavailable
    }

    struct Parser {
        private(set) var finished = false
        private(set) var started = false
        private var valid = true
        private var entries: [String] = []

        mutating func consume(_ row: Row) {
            guard !finished else { return }
            switch row {
            case .upcomingHeader:
                started = true
            case .historyHeader where started:
                finished = true
            case .track(let label) where started:
                entries.append(label)
                finished = entries.count == MusicQueueReader.accessibilityLimit
            case .other where started:
                valid = false
                finished = true
            default:
                break
            }
        }

        var result: MusicQueueSnapshot {
            guard started, valid else { return .unavailable }
            return entries.isEmpty ? .empty : .upcoming(entries)
        }
    }

    private static let queueDescriptions: Set<String> = [
        "播放队列", "播放佇列", "待播清单", "待播清單", "Play Queue", "Playback Queue", "Playing Next", "Up Next"
    ]
    private static let queueHeaders: Set<String> = [
        "继续播放", "繼續播放", "待播清单", "待播清單", "待播列表", "队列", "佇列", "接下来播放", "接下來播放",
        "接下来", "接下來", "自动连播", "自動連播", "Continue Playing", "Playing Next", "Up Next", "Queue",
        "Play Next", "Next in Queue", "Autoplay"
    ]
    private static let historyHeaders: Set<String> = ["历史记录", "歷史記錄", "播放历史", "播放記錄", "History"]
    private static let removeActions: Set<String> = ["AXRemove", "Remove", "Remove from Queue", "移除", "从队列中移除", "從佇列中移除"]
    private static let moreLabels: Set<String> = ["More", "More Actions", "更多", "更多操作"]
    private static let labelsKeys = [kAXTitleAttribute, kAXValueAttribute, kAXDescriptionAttribute, "AXLabel"]

    static func row(labels: [String], hasMoreButton: Bool) -> Row {
        let cleaned = labels.map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }.filter { !$0.isEmpty }
        if !hasMoreButton {
            if cleaned.contains(where: historyHeaders.contains) { return .historyHeader }
            if cleaned.contains(where: queueHeaders.contains) { return .upcomingHeader }
            return .other
        }
        guard let title = cleaned.first, title.count <= 400 else { return .other }
        return .track(title)
    }

    private static func classify(_ rowElement: AXUIElement, includeTrackTitle: Bool) -> Row {
        var actions: CFArray?
        var isTrack = AXUIElementCopyActionNames(rowElement, &actions) == .success &&
            (actions as? [String])?.contains(where: removeActions.contains) == true
        // Most rows are history. Skip their metadata when locating the first
        // upcoming section, and read song labels only after that boundary.
        if isTrack, !includeTrackTitle { return .track("") }
        var meaningful: [String] = []
        var walk = [(rowElement, 0)]
        var visits = 0
        let keys = [kAXRoleAttribute, "AXIdentifier", kAXChildrenAttribute] + labelsKeys
        while !walk.isEmpty, visits < 26 {
            let (item, depth) = walk.removeLast()
            visits += 1
            var values: CFArray?
            guard AXUIElementCopyMultipleAttributeValues(item, keys as CFArray, [], &values) == .success,
                  let fields = values as? [Any], fields.count == keys.count, let role = fields[0] as? String
                  else { continue }
            let id = fields[1] as? String
            let labels = fields.dropFirst(3).compactMap { ($0 as? String) ?? ($0 as? NSAttributedString)?.string }
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            if [kAXButtonRole, kAXMenuButtonRole, "AXPopUpButton"].contains(role) {
                if id == "actionButton" || labels.contains(where: moreLabels.contains) { isTrack = true }
                continue
            }
            guard ![kAXImageRole, kAXMenuRole].contains(role) else { continue }
            let children = fields[2] as? [AXUIElement] ?? []
            if depth < 4 { walk.append(contentsOf: children.prefix(12).reversed().map { ($0, depth + 1) }) }
            if let title = labels.first, children.isEmpty || [kAXStaticTextRole, kAXHeadingRole, "AXText"].contains(role) {
                let details = labels.dropFirst().first { $0.contains(" — ") && !title.contains($0) }
                meaningful.append(details.map { title + " " + $0 } ?? title)
            }
        }
        if !isTrack { isTrack = meaningful.contains { $0.contains(" — ") } }
        return row(labels: meaningful, hasMoreButton: isTrack)
    }

    private static func windows(of app: AXUIElement) -> [AXUIElement] {
        let windows = attribute(app, kAXWindowsAttribute) as? [AXUIElement] ?? []
        return Array(windows.prefix(4))
    }

    private static func queuePanel(in roots: [AXUIElement]) -> AXUIElement? {
        find(in: roots) { element in
            guard string(element, "AXIdentifier") == "headerContainer" else { return false }
            return labels(of: element).contains(where: queueDescriptions.contains) ||
                children(element).contains(where: { string($0, "AXIdentifier") == "autoplay" })
        }
    }

    private static func find(in roots: [AXUIElement], matching: (AXUIElement) -> Bool) -> AXUIElement? {
        var level = roots
        var remaining = 96
        for _ in 0..<7 {
            var next: [AXUIElement] = []
            for element in level {
                guard remaining > 0 else { return nil }
                remaining -= 1
                if matching(element) { return element }
                if let role = string(element, kAXRoleAttribute),
                   [kAXTableRole, kAXOutlineRole, "AXWebArea"].contains(role) { continue }
                next.append(contentsOf: children(element).prefix(24))
            }
            if next.isEmpty { return nil }
            level = next
        }
        return nil
    }

    private static func children(_ element: AXUIElement) -> [AXUIElement] {
        attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
    }

    private static func string(_ element: AXUIElement, _ key: String) -> String? {
        attribute(element, key) as? String
    }

    private static func labels(of element: AXUIElement) -> [String] {
        var result: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(element, labelsKeys as CFArray, [], &result) == .success,
              let fields = result as? [Any] else { return [] }
        return fields.compactMap { ($0 as? String) ?? ($0 as? NSAttributedString)?.string }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    private static func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success ? value : nil
    }
}
