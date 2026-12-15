import Foundation
import IOKit.pwr_mgt

enum TaskCompletionNotice {
    static let visibleDuration: TimeInterval = 25
}

struct PendingTaskReminder: Equatable {
    struct ID: Hashable {
        let chatID: String
        let question: Bool
    }

    let id: ID
    let title: String
    let reason: String
    let canRespond: Bool
    var remindAt: Date?
    var unconfirmed = false
}

final class PendingTaskReminders {
    private var items: [PendingTaskReminder] = []
    private var missingSince: [PendingTaskReminder.ID: Date] = [:]
    private var deadlines: [PendingTaskReminder.ID: Date] = [:]

    var nextWake: Date? { deadlines.values.filter { $0 > Date() }.min() }
    func isSnoozed(_ id: PendingTaskReminder.ID) -> Bool { (deadlines[id] ?? .distantPast) > Date() }

    func snooze(_ id: PendingTaskReminder.ID, until date: Date) {
        guard items.contains(where: { $0.id == id }) else { return }
        deadlines[id] = date
    }

    func observe(_ current: [PendingTaskReminder], resolvedChats: Set<String>, reliable: (PendingTaskReminder.ID) -> Bool, at now: Date)
        -> (items: [PendingTaskReminder], alerts: [PendingTaskReminder]) {
        let previous = Set(items.map(\.id))
        let present = Set(current.map(\.id))
        var alerts = current.filter { !previous.contains($0.id) }
        let missing = items.filter { !present.contains($0.id) }.compactMap { entry -> PendingTaskReminder? in
            let canConfirm = reliable(entry.id)
            let firstMissing = missingSince[entry.id] ?? now
            missingSince[entry.id] = canConfirm ? firstMissing : nil
            guard (entry.id.question || !resolvedChats.contains(entry.id.chatID)),
                  !canConfirm || now.timeIntervalSince(firstMissing) < 5 else {
                missingSince.removeValue(forKey: entry.id)
                deadlines.removeValue(forKey: entry.id)
                return nil
            }
            return PendingTaskReminder(id: entry.id, title: entry.title, reason: entry.reason, canRespond: false,
                                       remindAt: nil, unconfirmed: true)
        }
        for item in current {
            missingSince.removeValue(forKey: item.id)
            if let expiry = deadlines[item.id], expiry <= now {
                deadlines.removeValue(forKey: item.id)
                if !alerts.contains(where: { $0.id == item.id }) { alerts.append(item) }
            }
        }
        items = (current + missing).map { entry in
            var item = entry
            item.remindAt = deadlines[entry.id].flatMap { $0 > now ? $0 : nil }
            return item
        }
        return (items, alerts)
    }

    func reset() {
        items.removeAll()
        missingSince.removeAll()
        deadlines.removeAll()
    }
}

struct FinishedTaskReminder: Codable, Equatable {
    let turnID: String
    let chatID: String
    let title: String
    let finishedAt: Date
    var files: [URL] = []
    var agent: String? = nil
}

final class TaskReminderInbox {
    private static let key = "taskReminderInboxV1"
    private var finished: [FinishedTaskReminder] = []

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let records = try? JSONDecoder().decode([FinishedTaskReminder].self, from: data) {
            finished = Array(records.prefix(12))
        }
    }

    var recent: [FinishedTaskReminder] { finished.filter { $0.finishedAt.timeIntervalSinceNow > -86_400 } }

    func record(_ reminder: FinishedTaskReminder) {
        guard !finished.contains(where: { $0.turnID == reminder.turnID }) else { return }
        finished = Array((recent + [reminder]).sorted { $0.finishedAt > $1.finishedAt }.prefix(12))
        save()
    }

    func setFiles(_ files: [URL], for turnID: String) {
        guard let index = finished.firstIndex(where: { $0.turnID == turnID }), finished[index].files != files else { return }
        finished[index].files = files
        save()
    }

    func reset() {
        finished.removeAll()
        UserDefaults.standard.removeObject(forKey: Self.key)
    }

    private func save() {
        if let data = try? JSONEncoder().encode(finished) { UserDefaults.standard.set(data, forKey: Self.key) }
    }
}

final class TaskKeepAwake {
    enum Session: Equatable {
        case timed(until: Date)
        case task(chatID: String, turnID: String)
    }
    private var assertion: IOPMAssertionID?
    private var deadline: Timer?
    private(set) var session: Session?
    var didChange: (() -> Void)?

    deinit {
        deadline?.invalidate()
        if let assertion { IOPMAssertionRelease(assertion) }
    }

    @discardableResult
    func start(_ session: Session) -> Bool {
        if assertion == nil {
            var id: IOPMAssertionID = 0
            let code = IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
                                                   IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                                   "GPTDragon Keep Awake" as CFString, &id)
            guard code == kIOReturnSuccess else { return false }
            assertion = id
        }
        deadline?.invalidate()
        self.session = session
        if case .timed(let end) = session {
            let timer = Timer(fire: end, interval: 0, repeats: false) { [weak self] _ in self?.stop() }
            deadline = timer
            RunLoop.main.add(timer, forMode: .common)
        }
        didChange?()
        return true
    }

    func stop() {
        guard session != nil else { return }
        deadline?.invalidate()
        deadline = nil
        if let assertion { IOPMAssertionRelease(assertion) }
        assertion = nil
        session = nil
        didChange?()
    }

    func observe(available: Bool, running: Bool, chats: [ChatActivity]) {
        guard case .task(let chatID, let turnID) = session else { return }
        guard running else { stop(); return }
        guard available, let turn = chats.first(where: { $0.id == chatID })?.turn else { return }
        if turn.id != turnID || turn.status != .inProgress { stop() }
    }
}
