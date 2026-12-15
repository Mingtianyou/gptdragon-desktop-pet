import AppKit
import QuickLookThumbnailing
import QuickLookUI
import UniformTypeIdentifiers

struct ShelfFile: Equatable {
    let id: UUID
    let url: URL
    let added: Date

    var name: String { url.lastPathComponent }
}

enum ShelfDelivery {
    enum Action: Int { case copyToDownloads, zip, share, airDrop }
    static let worker = DispatchQueue(label: "local.codex.gptdragon.shelf-delivery", qos: .utility)

    static func copy(_ files: [ShelfFile], to folder: URL) throws -> Int {
        let manager = FileManager.default
        let normalize = { (name: String) in name.precomposedStringWithCanonicalMapping.lowercased() }
        var used = Set(try manager.contentsOfDirectory(atPath: folder.path).map(normalize))
        let staging = folder.appendingPathComponent(".gptdragon-copy-" + UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? manager.removeItem(at: staging) }
        return files.reduce(into: 0) { count, file in
            guard FileShelfStorage.isFile(file.url) else { return }
            let name = TaskHandoff.uniqueName(file.name, used: &used)
            let local = staging.appendingPathComponent(name)
            do {
                try manager.copyItem(at: file.url, to: local)
                try manager.moveItem(at: local, to: folder.appendingPathComponent(name))
                count += 1
            } catch { try? manager.removeItem(at: local) }
        }
    }

    static func zip(_ files: [ShelfFile], to destination: URL, replacing: Bool) throws {
        let staging = try ShelfReceiveFolder()
        var used = Set<String>()
        let names = try files.map { file in
            guard FileShelfStorage.isFile(file.url) else { throw TaskHandoff.ExportError.unavailable(file.name) }
            let name = TaskHandoff.uniqueName(TaskHandoff.safeName(file.name, fallback: "文件"), used: &used)
            try FileManager.default.copyItem(at: file.url, to: staging.url.appendingPathComponent(name))
            return name
        }
        guard !names.isEmpty else { throw TaskHandoff.ExportError.noContent }
        try TaskHandoff.writeZIP(from: staging.url, items: names, to: destination, replacing: replacing)
    }
}

struct FileShelfStorage {
    let directory: URL

    static let local = FileShelfStorage(directory: FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent(AppEdition.supportFolder, isDirectory: true)
        .appendingPathComponent("FileShelf", isDirectory: true))

    func load() -> [ShelfFile] {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .creationDateKey]
        guard let folders = try? FileManager.default.contentsOfDirectory(at: directory,
                includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles) else { return [] }
        return folders.compactMap { folder -> ShelfFile? in
            guard let id = UUID(uuidString: folder.lastPathComponent),
                  let values = try? folder.resourceValues(forKeys: keys), values.isDirectory == true,
                  values.isSymbolicLink != true,
                  let urls = try? FileManager.default.contentsOfDirectory(at: folder,
                      includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
                  let file = urls.first(where: Self.isFile) else { return nil }
            return ShelfFile(id: id, url: file, added: values.creationDate ?? .distantPast)
        }.sorted { ($0.added, $0.id.uuidString) > ($1.added, $1.id.uuidString) }
    }

    func importFile(_ source: URL) throws -> ShelfFile {
        let manager = FileManager.default
        guard Self.isFile(source) else { throw CocoaError(.fileReadUnsupportedScheme) }
        try manager.createDirectory(at: directory, withIntermediateDirectories: true,
                                    attributes: [.posixPermissions: 0o700])
        let id = UUID()
        let staging = directory.appendingPathComponent(".import-" + id.uuidString, isDirectory: true)
        let stored = directory.appendingPathComponent(id.uuidString, isDirectory: true)
        try manager.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: staging) }
        let target = staging.appendingPathComponent(source.lastPathComponent)
        try manager.copyItem(at: source, to: target)
        guard Self.isFile(target) else { throw CocoaError(.fileReadCorruptFile) }
        let added = Date()
        try manager.setAttributes([.creationDate: added], ofItemAtPath: staging.path)
        try manager.moveItem(at: staging, to: stored)
        return ShelfFile(id: id, url: stored.appendingPathComponent(source.lastPathComponent), added: added)
    }

    func remove(_ file: ShelfFile) throws {
        let folder = directory.appendingPathComponent(file.id.uuidString, isDirectory: true)
        guard file.url.deletingLastPathComponent().standardizedFileURL == folder.standardizedFileURL else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        let manager = FileManager.default
        try manager.trashItem(at: file.url, resultingItemURL: nil)
        if (try? manager.contentsOfDirectory(atPath: folder.path).isEmpty) == true {
            try? manager.removeItem(at: folder)
        }
    }

    func recoveryFolder(_ batch: UUID) -> URL {
        directory.appendingPathComponent(".taken-" + batch.uuidString, isDirectory: true)
    }

    func take(_ file: ShelfFile, batch: UUID) throws {
        let source = directory.appendingPathComponent(file.id.uuidString, isDirectory: true)
        guard file.url.deletingLastPathComponent().standardizedFileURL == source.standardizedFileURL,
              Self.isFile(file.url) else { throw CocoaError(.fileReadNoSuchFile) }
        let folder = recoveryFolder(batch)
        let manager = FileManager.default
        try manager.createDirectory(at: folder, withIntermediateDirectories: true,
                                    attributes: [.posixPermissions: 0o700])
        try manager.moveItem(at: source, to: folder.appendingPathComponent(file.id.uuidString, isDirectory: true))
    }

    func restore(_ file: ShelfFile, batch: UUID) throws {
        let folder = recoveryFolder(batch).appendingPathComponent(file.id.uuidString, isDirectory: true)
        try FileManager.default.moveItem(at: folder, to: directory.appendingPathComponent(file.id.uuidString, isDirectory: true))
    }

    func cleanExpiredRecovery() {
        let manager = FileManager.default
        guard let folders = try? manager.contentsOfDirectory(at: directory,
                includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        for folder in folders where folder.lastPathComponent.hasPrefix(".taken-") {
            guard UUID(uuidString: String(folder.lastPathComponent.dropFirst(7))) != nil,
                  let modified = try? folder.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                  Date().timeIntervalSince(modified) > 30 else { continue }
            try? manager.removeItem(at: folder)
        }
    }

    static func isFile(_ url: URL) -> Bool {
        guard url.isFileURL,
              let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]) else { return false }
        guard values.isSymbolicLink != true else { return false }
        if values.isRegularFile == true { return true }
        guard ["pages","key"].contains(url.pathExtension.lowercased()),
              (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { return false }
        return FileManager.default.fileExists(atPath: url.appendingPathComponent("Index/Document.iwa").path)
    }

    static func droppedURLs(_ pasteboard: NSPasteboard) -> [URL] {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        return pasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL] ?? []
    }
}

final class ShelfReceiveFolder {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory.appendingPathComponent(
            "gptdragon-shelf-receive-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
    }

    deinit { try? FileManager.default.removeItem(at: url) }
}

final class FileShelfExportBatch {
    let id = UUID()
    let started = Date()
    // Accessed only by the shelf's I/O queue.
    fileprivate var files: [ShelfFile] = []
    fileprivate var expires: Date?
    fileprivate var undid = false
}

final class FileShelfStore {
    private let storage: FileShelfStorage
    private let queue = DispatchQueue(label: "local.codex.gptdragon.file-shelf", qos: .utility)
    private let receipts: OperationQueue = {
        let queue = OperationQueue()
        queue.qualityOfService = .utility
        queue.maxConcurrentOperationCount = 2
        return queue
    }()
    private(set) var files: [ShelfFile] = []
    private var latestExport: FileShelfExportBatch?
    private(set) var undoCount = 0
    private var offeredUndo: FileShelfExportBatch?
    var didChange: ((Bool) -> Void)?
    var didFail: ((String) -> Void)?
    var didImport: ((Int) -> Void)?

    init(storage: FileShelfStorage = .local) { self.storage = storage }

    func load() {
        queue.async { [weak self, storage] in
            storage.cleanExpiredRecovery()
            let files = storage.load()
            DispatchQueue.main.async { [weak self] in
                self?.files = files
                self?.didChange?(false)
            }
        }
    }

    func add(_ urls: [URL], completion: ((Set<URL>) -> Void)? = nil) {
        queue.async { [weak self, storage] in
            let copies = urls.compactMap { source -> (URL, ShelfFile)? in
                guard let imported = try? storage.importFile(source) else { return nil }
                return (source, imported)
            }
            let imported = copies.reversed().map(\.1)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.files.insert(contentsOf: imported, at: 0)
                if !imported.isEmpty { self.didChange?(true); self.didImport?(imported.count) }
                if let completion { completion(Set(copies.map(\.0))) }
                else if imported.count != urls.count {
                    self.didFail?(imported.isEmpty ? "未能暂存文件" : "部分文件未能暂存")
                }
            }
        }
    }

    func receive(_ pasteboard: NSPasteboard, didReceive: @escaping (Int) -> Void) -> Bool {
        let urls = FileShelfStorage.droppedURLs(pasteboard)
        if !urls.isEmpty {
            add(urls) { [weak self] saved in
                if !saved.isEmpty { didReceive(saved.count) }
                if saved.count != urls.count { self?.didFail?(saved.isEmpty ? "未能暂存文件" : "部分文件未能暂存") }
            }
            return true
        }
        let promised = pasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self]) as? [NSFilePromiseReceiver] ?? []
        if !promised.isEmpty {
            guard let staging = try? ShelfReceiveFolder() else { return false }
            for receiver in promised {
                receiver.receivePromisedFiles(atDestination: staging.url, options: [:], operationQueue: receipts) { [weak self] url, error in
                    guard let self else { return }
                    if error == nil, url.deletingLastPathComponent().standardizedFileURL == staging.url.standardizedFileURL {
                        // Copy while AppKit still coordinates access to the promised file.
                        self.storeTemporaryFile(url) { _ in didReceive(1) }
                    } else {
                        DispatchQueue.main.async { [weak self] in self?.didFail?("未能接收拖入文件") }
                    }
                }
            }
            return true
        }
        let imageTypes: [(NSPasteboard.PasteboardType, String)] = [(.png, "png"), (.tiff, "tiff")]
        guard let (type, ext) = imageTypes.first(where: { pasteboard.types?.contains($0.0) == true }),
              let data = pasteboard.data(forType: type), !data.isEmpty, let staging = try? ShelfReceiveFolder() else { return false }
        queue.async { [weak self] in
            guard let self else { return }
            let file = staging.url.appendingPathComponent("拖入图片-\(UUID().uuidString.prefix(6)).\(ext)")
            do {
                try data.write(to: file, options: .atomic)
                self.storeTemporaryFile(file) { _ in didReceive(1) }
            } catch {
                DispatchQueue.main.async { [weak self] in self?.didFail?("未能暂存拖入图片") }
            }
        }
        return true
    }

    func renameCopies(_ changes:[(ShelfFile,String)], completion:@escaping(Int)->Void) {
        let valid=changes.filter { file,name in
            files.contains(file) && !files.contains(where:{$0.name.localizedCaseInsensitiveCompare(name) == .orderedSame})
        }
        queue.async { [weak self,storage] in
            let moved=valid.compactMap { file,name -> ShelfFile? in
                let dir=storage.directory.appendingPathComponent(file.id.uuidString,isDirectory:true)
                guard file.url.deletingLastPathComponent().standardizedFileURL==dir.standardizedFileURL,
                      FileShelfStorage.isFile(file.url), !name.isEmpty, !name.hasPrefix("."),
                      !name.contains("/"), !name.contains(":"), (name as NSString).pathExtension==file.url.pathExtension else {return nil}
                let target=dir.appendingPathComponent(name)
                do {
                    try FileManager.default.moveItem(at:file.url,to:target)
                    return ShelfFile(id:file.id,url:target,added:file.added)
                } catch {return nil}
            }
            DispatchQueue.main.async {
                guard let self else{return}
                for item in moved {
                    if let i=self.files.firstIndex(where:{$0.id==item.id}) {self.files[i]=item}
                }
                if !moved.isEmpty {self.didChange?(false)}
                completion(moved.count)
            }
        }
    }

    func addClipboardItem(_ item: ClipboardShelfItem, completion: ((ShelfFile) -> Void)? = nil) {
        queue.async { [weak self] in
            guard let self else { return }
            do {
                let staging = try ShelfReceiveFolder()
                let url = try item.write(to: staging.url)
                self.storeTemporaryFile(url, completion: completion)
            } catch {
                DispatchQueue.main.async { [weak self] in self?.didFail?("未能暂存剪贴板内容") }
            }
        }
    }

    private func storeTemporaryFile(_ url: URL, completion: ((ShelfFile) -> Void)? = nil) {
        let file = try? storage.importFile(url)
        try? FileManager.default.removeItem(at: url)
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            guard let file else { self.didFail?("未能暂存拖入文件"); return }
            self.files.insert(file, at: 0)
            self.didChange?(true)
            self.didImport?(1)
            completion?(file)
        }
    }

    func remove(_ file: ShelfFile) {
        queue.async { [weak self, storage] in
            let removed = (try? storage.remove(file)) != nil
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if removed {
                    self.files.removeAll { $0.id == file.id }
                    self.didChange?(false)
                } else if self.files.contains(where: { $0.id == file.id }) {
                    self.didFail?("未能移除暂存副本")
                }
            }
        }
    }

    func take(_ file: ShelfFile, batch: FileShelfExportBatch) {
        queue.async { [weak self, storage] in
            guard let self, !batch.undid else { return }
            do {
                try storage.take(file, batch: batch.id)
            } catch {
                DispatchQueue.main.async { [weak self] in self?.didFail?("文件已送达，暂存副本未移除") }
                return
            }
            batch.files.append(file)
            let expires = Date().addingTimeInterval(30)
            batch.expires = expires
            if self.latestExport.map({ $0.started <= batch.started }) ?? true { self.latestExport = batch }
            let offer = self.latestExport === batch
            let count = batch.files.count
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.files.removeAll { $0.id == file.id }
                if offer {
                    self.offeredUndo = batch
                    self.undoCount = count
                }
                self.didChange?(false)
            }
            self.queue.asyncAfter(deadline: .now() + 30) { [weak self] in
                guard batch.expires == expires else { return }
                try? FileManager.default.removeItem(at: storage.recoveryFolder(batch.id))
                batch.files.removeAll()
                batch.expires = nil
                DispatchQueue.main.async { [weak self] in self?.clearUndo(batch) }
            }
        }
    }

    func undoTake() {
        guard let batch = offeredUndo else { return }
        queue.async { [weak self, storage] in
            guard !batch.undid, let expires = batch.expires, expires > Date() else { return }
            let restored = batch.files.filter { (try? storage.restore($0, batch: batch.id)) != nil }
            let ids = Set(restored.map(\.id))
            batch.files.removeAll { ids.contains($0.id) }
            let remaining = batch.files.count
            if remaining == 0 { batch.undid = true }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.files.append(contentsOf: restored)
                self.files.sort { ($0.added, $0.id.uuidString) > ($1.added, $1.id.uuidString) }
                if self.offeredUndo === batch {
                    if remaining == 0 { self.clearUndo(batch, notify: false) }
                    else { self.undoCount = remaining }
                }
                self.didChange?(false)
                if remaining > 0 { self.didFail?("部分文件未能撤销取出") }
            }
        }
    }

    private func clearUndo(_ batch: FileShelfExportBatch, notify: Bool = true) {
        guard offeredUndo === batch else { return }
        offeredUndo = nil
        undoCount = 0
        if notify { didChange?(false) }
    }
}

final class FileShelfDrag: NSObject, NSDraggingSource, NSFilePromiseProviderDelegate {
    private static let writes: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "local.codex.gptdragon.file-export"
        queue.qualityOfService = .utility
        queue.maxConcurrentOperationCount = 2
        return queue
    }()
    let file: ShelfFile
    var completed: ((ShelfFile) -> Void)?
    var ended: (() -> Void)?
    private var accepted = false
    private var written = false

    init(file: ShelfFile) { self.file = file }

    func provider() -> NSFilePromiseProvider {
        let type = UTType(filenameExtension: file.url.pathExtension).flatMap { $0.conforms(to: .data) ? $0 : nil }
        let provider = ShelfFilePromise(fileType: (type ?? .data).identifier, delegate: self)
        provider.fileURL = file.url
        provider.userInfo = self
        return provider
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? .copy : []
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        dropEnded(operation)
    }

    func dropEnded(_ operation: NSDragOperation) {
        ended?()
        ended = nil
        accepted = operation.contains(.copy)
        if !accepted { completed = nil }
        completeIfDelivered()
    }

    func filePromiseProvider(_ filePromiseProvider: NSFilePromiseProvider, fileNameForType fileType: String) -> String {
        file.name
    }

    func operationQueue(for filePromiseProvider: NSFilePromiseProvider) -> OperationQueue { Self.writes }

    func filePromiseProvider(_ filePromiseProvider: NSFilePromiseProvider, writePromiseTo url: URL,
                             completionHandler: @escaping (Error?) -> Void) {
        let result = Result { try FileManager.default.copyItem(at: file.url, to: url) }
        switch result {
        case .success: completionHandler(nil)
        case .failure(let error): completionHandler(error)
        }
        DispatchQueue.main.async { [self] in
            if case .success = result {
                written = true
                completeIfDelivered()
            } else { completed = nil }
        }
    }

    private func completeIfDelivered() {
        guard accepted, written, let completed else { return }
        self.completed = nil
        completed(file)
    }
}

// Apps that understand file promises can confirm a completed copy. Other apps
// can consume a normal file URL, which stays valid in the shelf.
private final class ShelfFilePromise: NSFilePromiseProvider {
    var fileURL: URL?

    override func writableTypes(for pasteboard: NSPasteboard) -> [NSPasteboard.PasteboardType] {
        super.writableTypes(for: pasteboard) + [.fileURL]
    }

    override func pasteboardPropertyList(forType type: NSPasteboard.PasteboardType) -> Any? {
        if type == .fileURL { return fileURL?.absoluteString }
        return super.pasteboardPropertyList(forType: type)
    }
}

enum FileShelfPlacement {
    static let receiptVisibilityDuration: TimeInterval = 180

    static func showsEntry(hasFiles: Bool, canUndo: Bool, recentUntil: Date, now: Date,
                           pointerNearby: Bool, listOpen: Bool) -> Bool {
        canUndo || (hasFiles && (now < recentUntil || pointerNearby || listOpen))
    }

    static let entrySize: CGFloat = 24
    static let listWidth: CGFloat = 224

    static func entry(beside rail: NSRect, visible: NSRect) -> (frame: NSRect, right: Bool) {
        let bounds = visible.insetBy(dx: 6, dy: 4)
        let rightRoom = bounds.maxX - rail.maxX
        let leftRoom = rail.minX - bounds.minX
        let right = rightRoom >= listWidth + entrySize + 8 || rightRoom >= leftRoom
        let x = right ? rail.maxX + 6 : rail.minX - entrySize - 6
        return (NSRect(x: min(max(x, bounds.minX), bounds.maxX - entrySize),
                       y: min(max(rail.midY - entrySize / 2, bounds.minY), bounds.maxY - entrySize),
                       width: entrySize, height: entrySize), right)
    }

    static func list(size: NSSize, entry: NSRect, pet: NSRect, right: Bool, visible: NSRect) -> NSRect {
        let bounds = visible.insetBy(dx: 6, dy: 6)
        let width = min(size.width, bounds.width), height = min(size.height, bounds.height)
        let x = right ? max(entry.minX - 4, pet.maxX + 3) : min(entry.maxX + 4, pet.minX - 3) - width
        let y = entry.maxY + 5 + height <= bounds.maxY ? entry.maxY + 5 : entry.minY - height - 5
        return NSRect(x: min(max(x, bounds.minX), bounds.maxX - width),
                      y: min(max(y, bounds.minY), bounds.maxY - height), width: width, height: height)
    }

    static func entryFrame(progress: CGFloat, rail: NSRect, destination: NSRect, right: Bool) -> NSRect {
        let split = min(1, max(0, (progress - 0.15) / 0.80))
        let size = 9 + (entrySize - 9) * min(1, progress / 0.76)
        let direction: CGFloat = right ? 1 : -1
        let edge = right ? rail.maxX : rail.minX
        let start = edge - direction * 5
        let x = start + (destination.midX - start) * split
        let y = rail.midY + (destination.midY - rail.midY) * split
        return NSRect(x: x - size / 2, y: y - size / 2, width: size, height: size)
    }

    static func connection(progress: CGFloat, rail: NSRect, drop: NSRect, right: Bool) -> (seed: NSRect, neck: NSRect, opacity: CGFloat)? {
        guard progress > 0, progress < 0.90 else { return nil }
        let rise = min(1, progress / 0.24)
        let seal = min(1, (0.90 - progress) / 0.24)
        let strength = rise * seal
        let edge = right ? rail.maxX : rail.minX
        let sign: CGFloat = right ? 1 : -1
        let seedCenter = edge - 6 * sign
        let seedWidth = 12 + 18 * strength
        let seedHeight = 8 + 12 * strength
        let seed = NSRect(x: seedCenter - seedWidth / 2, y: rail.midY - seedHeight / 2,
                          width: seedWidth, height: seedHeight)
        let neckHeight = max(1, 9 * strength * (1 - progress))
        let neck = NSRect(x: min(seedCenter, drop.midX), y: (rail.midY + drop.midY - neckHeight) / 2,
                          width: abs(seedCenter - drop.midX), height: neckHeight)
        return (seed, neck, min(1, 1.55 * strength))
    }
}

final class FileShelfDropTarget: NSView {
    private static let types: [NSPasteboard.PasteboardType] = [.fileURL, .png, .tiff] +
        NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType(rawValue: $0) }
    var area: (() -> NSRect)?
    var hoverChanged: ((Bool, Bool, Int) -> Void)?
    var receive: ((NSPasteboard, Bool) -> Bool)?
    private var hovering = false
    private var converting = false
    private var itemCount = 0

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes(Self.types)
    }
    required init?(coder: NSCoder) { nil }

    private func accepts(_ sender: NSDraggingInfo) -> Bool {
        !(sender.draggingSource is FileShelfDrag) && sender.draggingSourceOperationMask.contains(.copy)
            && (area?().contains(convert(sender.draggingLocation, from: nil)) == true)
            && sender.draggingPasteboard.availableType(from: Self.types) != nil
    }

    private func setHover(_ value: Bool, converting: Bool = false, count: Int = 0) {
        guard hovering != value || self.converting != converting || itemCount != count else { return }
        hovering = value
        self.converting = converting
        itemCount = count
        hoverChanged?(value, converting, count)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        let accepted = accepts(sender)
        setHover(accepted, converting: accepted && NSEvent.modifierFlags.contains(.shift),
                 count: accepted ? sender.draggingPasteboard.pasteboardItems?.count ?? 0 : 0)
        return accepted ? .copy : []
    }
    override func draggingExited(_ sender: NSDraggingInfo?) { setHover(false) }
    override func draggingEnded(_ sender: NSDraggingInfo) { setHover(false) }
    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { accepts(sender) }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let accepted = accepts(sender) && receive?(sender.draggingPasteboard, NSEvent.modifierFlags.contains(.shift)) == true
        setHover(false)
        return accepted
    }
}

private final class FileShelfTable: NSTableView {
    var preview: (() -> Void)?
    var deleteSelection: (() -> Void)?
    var selectionModeActive: (() -> Bool)?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        window?.makeKey()
        if selectionModeActive?() == true, event.clickCount == 1,
           !event.modifierFlags.contains(.shift), !event.modifierFlags.contains(.command) {
            let point = convert(event.locationInWindow, from: nil)
            let clicked = row(at: point)
            if clicked >= 0 {
                // Let direct clicks on the row's checkbox button trigger its own toggle once.
                if let hit = hitTest(point), hit is NSButton {
                    super.mouseDown(with: event)
                    return
                }
                let start = event.locationInWindow
                while let next = window?.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
                    if next.type == .leftMouseUp {
                        if isRowSelected(clicked) {
                            deselectRow(clicked)
                        } else {
                            selectRowIndexes(IndexSet(integer: clicked), byExtendingSelection: true)
                        }
                        return
                    }
                    if hypot(next.locationInWindow.x - start.x, next.locationInWindow.y - start.y) > 4 {
                        if !isRowSelected(clicked) {
                            selectRowIndexes(IndexSet(integer: clicked), byExtendingSelection: true)
                        }
                        super.mouseDown(with: event)
                        return
                    }
                }
                return
            }
        }
        super.mouseDown(with: event)
    }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 49 { preview?() }
        else if event.keyCode == 51 || event.keyCode == 117 { deleteSelection?() }
        else if event.modifierFlags.contains(.command), event.charactersIgnoringModifiers == "a" { selectAll(nil) }
        else { super.keyDown(with: event) }
    }
}

private final class FileShelfSelectionRow: NSTableRowView {
    override func drawSelection(in dirtyRect: NSRect) {
        guard isSelected else { return }
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 2), xRadius: 7, yRadius: 7)
        NSColor.controlAccentColor.withAlphaComponent(0.18).setFill()
        path.fill()
        NSColor.controlAccentColor.withAlphaComponent(0.32).setStroke()
        path.lineWidth = 0.6
        path.stroke()
    }
    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }
}

final class FileShelfListView: NSView, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate {
    private let scroll = NSScrollView()
    private let table = FileShelfTable()
    private let label = NSTextField(labelWithString: "")
    private let summary = NSTextField(labelWithString: "")
    private let selectButton = NSButton()
    private let deleteButton = NSButton()
    private let localAIButton = NSButton()
    private let toolboxButton = NSButton()
    private let deliveryButton = NSButton()
    private let airDropButton = NSButton()
    private var airDropVisible = false
    private let closeButton = NSButton()
    private let undoButton = NSButton(title: "", target: nil, action: nil)
    private var undoCount = 0
    private var selectionMode = false
    private var updatingFiles = false
    private var exportBatch: FileShelfExportBatch?
    private var transfers: [UUID: FileShelfDrag] = [:]
    private(set) var files: [ShelfFile] = []
    private(set) var message: String?
    var makeDrag: ((ShelfFile, FileShelfExportBatch) -> FileShelfDrag?)?
    var dragTracking: ((Bool) -> Void)?
    var remove: ((ShelfFile) -> Void)?
    var menuTracking: ((Bool) -> Void)?
    var preview: ((ShelfFile) -> Void)?
    var localAI: (([ShelfFile]) -> Void)?
    var toolbox: (([ShelfFile]) -> Void)?
    var selectionChanged: ((ShelfFile?) -> Void)?
    var undo: (() -> Void)?
    var dismiss: (() -> Void)?
    var deliver: ((ShelfDelivery.Action, [ShelfFile], NSView) -> Void)?
    var deliveryBusy = false { didSet { updateSelectionSummary() } }
    private var footerHeight: CGFloat { (undoCount > 0 ? 26 : 0) + (selectionMode ? 25 : 0) }

    var size: NSSize {
        NSSize(width: FileShelfPlacement.listWidth,
               height: message != nil ? 32 : 38 + footerHeight + CGFloat(min(files.count, 3)) * table.rowHeight)
    }

    private var selectedFiles: [ShelfFile] {
        table.selectedRowIndexes.compactMap { files.indices.contains($0) ? files[$0] : nil }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("shelf-file"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .plain
        table.backgroundColor = .clear
        table.selectionHighlightStyle = .regular
        table.allowsMultipleSelection = true
        table.setDraggingSourceOperationMask(.copy, forLocal: false)
        table.setDraggingSourceOperationMask([], forLocal: true)
        table.rowHeight = 29
        table.intercellSpacing = .zero
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.delegate = self
        table.dataSource = self
        table.target = self
        table.doubleAction = #selector(showPreview)
        table.preview = { [weak self] in self?.showPreview() }
        table.deleteSelection = { [weak self] in self?.removeSelection() }
        table.selectionModeActive = { [weak self] in self?.selectionMode == true }
        let menu = NSMenu()
        menu.delegate = self
        for (title, action) in [("用本地 AI 分析 / 重命名…", #selector(openLocalAI)),
                                ("用百宝箱处理…", #selector(openToolbox)),
                                ("快速预览", #selector(showPreview)), ("在 Finder 中显示", #selector(revealFile)),
                                ("移除暂存副本", #selector(removeSelection))] {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
        }
        table.menu = menu
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.documentView = table
        addSubview(scroll)
        label.alignment = .center
        label.font = .systemFont(ofSize: 12, weight: .medium)
        addSubview(label)
        summary.font = .systemFont(ofSize: 10, weight: .medium)
        summary.textColor = .secondaryLabelColor
        configure(selectButton, "checklist", "进入多选", #selector(toggleSelection))
        configure(deleteButton, "trash", "删除选中的暂存文件", #selector(removeSelection))
        configure(localAIButton, "sparkles", "剪贴板 / 文件本地 AI 助手", #selector(openLocalAI))
        configure(toolboxButton, "wand.and.stars", "用百宝箱处理选中文件", #selector(openToolbox))
        configure(deliveryButton, "ellipsis.circle", "投递选中的文件", #selector(showDeliveryMenu(_:)))
        configure(airDropButton, "airplay.audio", "隔空投送选中的文件", #selector(shareViaAirDrop(_:)))
        airDropButton.isHidden = true
        configure(closeButton, "xmark", "关闭暂存", #selector(closeList))
        undoButton.isBordered = false
        undoButton.font = .systemFont(ofSize: 11, weight: .medium)
        undoButton.target = self
        undoButton.action = #selector(restoreTaken)
        for view in [summary, selectButton, deleteButton, localAIButton, toolboxButton, deliveryButton, airDropButton, undoButton, closeButton] { addSubview(view) }
    }
    required init?(coder: NSCoder) { nil }

    func update(files: [ShelfFile], undoCount: Int = 0, message: String? = nil, preserveVisibleRows: Bool = false) {
        self.message = message
        self.undoCount = undoCount
        label.isHidden = message == nil
        label.stringValue = message ?? ""
        scroll.isHidden = message != nil
        summary.isHidden = message != nil
        selectButton.isHidden = message != nil || files.isEmpty
        localAIButton.isHidden = message != nil
        deleteButton.isHidden = !selectionMode || message != nil || files.isEmpty
        toolboxButton.isHidden = selectButton.isHidden || table.numberOfSelectedRows == 0
        deliveryButton.isHidden = selectButton.isHidden || table.numberOfSelectedRows == 0
        airDropButton.isHidden = true
        undoButton.isHidden = message != nil || undoCount == 0
        undoButton.title = "已取出 \(undoCount) 项 · 撤销取出"
        if self.files != files {
            let selected = Set(selectedFiles.map(\.id))
            let firstVisible = table.rows(in: table.visibleRect).location
            let anchor: (id: UUID, offset: CGFloat)? = preserveVisibleRows && self.files.indices.contains(firstVisible)
                ? (self.files[firstVisible].id, scroll.contentView.bounds.minY - table.rect(ofRow: firstVisible).minY) : nil
            let previousIDs = self.files.map(\.id)
            let nextIDs = files.map(\.id)
            let previousSet = Set(previousIDs), nextSet = Set(nextIDs)
            let removed = IndexSet(previousIDs.indices.filter { !nextSet.contains(previousIDs[$0]) })
            let inserted = IndexSet(nextIDs.indices.filter { !previousSet.contains(nextIDs[$0]) })
            let keepsOrder = previousIDs.filter(nextSet.contains) == nextIDs.filter(previousSet.contains)
            let canAnimate = window?.isVisible == true && message == nil && keepsOrder
                && (!removed.isEmpty || !inserted.isEmpty) && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            updatingFiles = true
            if canAnimate {
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.18
                    context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                    table.beginUpdates()
                    self.files = files
                    if !removed.isEmpty { table.removeRows(at: removed, withAnimation: [.effectFade, .slideUp]) }
                    if !inserted.isEmpty { table.insertRows(at: inserted, withAnimation: [.effectFade, .slideDown]) }
                    table.endUpdates()
                }
            } else {
                self.files = files
                table.reloadData()
            }
            table.selectRowIndexes(IndexSet(files.indices.filter { selected.contains(files[$0].id) }), byExtendingSelection: false)
            updatingFiles = false
            if let anchor, let row = files.firstIndex(where: { $0.id == anchor.id }) {
                let clip = scroll.contentView
                var position = clip.bounds
                position.origin.y = table.rect(ofRow: row).minY + anchor.offset
                clip.scroll(to: clip.constrainBoundsRect(position).origin)
                scroll.reflectScrolledClipView(clip)
            }
        }
        updateSelectionSummary()
        needsLayout = true
    }

    override func layout() {
        super.layout()
        scroll.frame = NSRect(x: 6, y: 6 + footerHeight, width: max(0, bounds.width - 12),
                              height: max(0, bounds.height - 38 - footerHeight))
        let inset = GlassMetrics.inset
        undoButton.frame = NSRect(x: inset, y: 5, width: max(0, bounds.width - inset * 2), height: 25)
        label.frame = NSRect(x: 8, y: (bounds.height - 16) / 2, width: max(0, bounds.width - 38), height: 16)
        let iconY = bounds.height - 27
        closeButton.frame = NSRect(x: bounds.width - 26, y: iconY, width: 20, height: 22)
        deleteButton.frame = NSRect(x: bounds.width - 26, y: undoCount > 0 ? 29 : 5, width: 20, height: 22)
        let selectX = bounds.width - 49
        selectButton.frame = NSRect(x: selectX, y: iconY, width: 20, height: 22)
        deliveryButton.frame = NSRect(x: selectX - 23, y: iconY, width: 20, height: 22)
        toolboxButton.frame = NSRect(x: selectX - 46, y: iconY, width: 20, height: 22)
        let aiX = toolboxButton.isHidden ? (selectButton.isHidden ? closeButton.frame.minX - 23 : selectX - 23) : (selectX - 69)
        localAIButton.frame = NSRect(x: aiX, y: iconY, width: 20, height: 22)
        airDropButton.frame = .zero
        let firstControl = localAIButton.isHidden ? (toolboxButton.isHidden ? selectButton.frame.minX : toolboxButton.frame.minX) : localAIButton.frame.minX
        summary.frame = NSRect(x: inset, y: bounds.height - 24, width: max(0, firstControl - inset - 5), height: 15)
    }

    func numberOfRows(in tableView: NSTableView) -> Int { files.count }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        FileShelfSelectionRow()
    }

    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        guard files.indices.contains(row) else { return nil }
        let file = files[row]
        let cell = FileShelfRow(file: file)
        cell.toggle = { [weak self] in
            guard let self, let row = self.files.firstIndex(where: { $0.id == file.id }) else { return }
            if self.table.isRowSelected(row) { self.table.deselectRow(row) }
            else { self.table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: true) }
        }
        cell.setSelectionMode(selectionMode, selected: table.isRowSelected(row))
        return cell
    }

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        guard files.indices.contains(row) else { return nil }
        let file = files[row]
        let batch = exportBatch ?? FileShelfExportBatch()
        exportBatch = batch
        guard let drag = makeDrag?(file, batch) else { return nil }
        transfers[file.id] = drag
        return drag.provider()
    }

    func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession, willBeginAt screenPoint: NSPoint,
                   forRowIndexes rowIndexes: IndexSet) {
        session.draggingFormation = .pile
        dragTracking?(true)
    }

    func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession, endedAt screenPoint: NSPoint,
                   operation: NSDragOperation) {
        for drag in transfers.values { drag.dropEnded(operation) }
        transfers.removeAll()
        exportBatch = nil
        dragTracking?(false)
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        updateVisibleSelectors()
        updateSelectionSummary()
        if !updatingFiles { selectionChanged?(selectedFiles.first) }
    }

    func menuWillOpen(_ menu: NSMenu) {
        let row = table.clickedRow
        if files.indices.contains(row), !table.isRowSelected(row) {
            table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
        menuTracking?(true)
    }
    func menuDidClose(_ menu: NSMenu) { menuTracking?(false) }

    private func configure(_ button: NSButton, _ symbol: String, _ label: String, _ action: Selector) {
        button.isBordered = false
        button.title = ""
        button.image = GlassMetrics.symbol(symbol, label: label, size: symbol == "trash" ? 12 : 13)
        button.target = self
        button.action = action
        button.toolTip = label
        button.setAccessibilityLabel(label)
    }

    private func updateSelectionSummary() {
        let count = table.numberOfSelectedRows
        let hasFiles = message == nil && !files.isEmpty
        summary.stringValue = count > 0 ? "已选 \(count) 项" : "暂存文件"
        deleteButton.isHidden = !selectionMode || !hasFiles
        deleteButton.isEnabled = count > 0
        let showActions = hasFiles && count > 0
        let changedVisibility = toolboxButton.isHidden == showActions || deliveryButton.isHidden == showActions
        toolboxButton.isHidden = !showActions
        toolboxButton.isEnabled = showActions && !deliveryBusy
        deliveryButton.isHidden = !showActions
        deliveryButton.isEnabled = showActions && !deliveryBusy
        localAIButton.isHidden = message != nil
        localAIButton.toolTip = showActions ? "用本地 AI 分析 / 重命名选中文件" : "剪贴板本地 AI 助手（翻译/总结/润色/解释报错）"
        localAIButton.setAccessibilityLabel(localAIButton.toolTip)
        airDropButton.isHidden = true
        if changedVisibility { needsLayout = true }
    }

    @objc private func showDeliveryMenu(_ sender: NSButton) {
        guard !selectedFiles.isEmpty, !deliveryBusy else { return }
        let menu = NSMenu()
        menu.autoenablesItems = false
        let commands: [(ShelfDelivery.Action, String, String)] = [
            (.airDrop, "隔空投送…", "airplay.audio"),
            (.copyToDownloads, "复制到下载", "arrow.down.to.line"),
            (.zip, "打包成 ZIP…", "archivebox"),
            (.share, "共享…", "square.and.arrow.up")
        ]
        for (action, title, icon) in commands {
            let item = menu.addItem(withTitle: title, action: #selector(deliverFiles(_:)), keyEquivalent: "")
            item.target = self
            item.tag = action.rawValue
            item.image = GlassMetrics.symbol(icon, label: title)
        }
        menu.addItem(.separator())
        let removeItem = menu.addItem(withTitle: "移除暂存副本", action: #selector(removeSelection), keyEquivalent: "")
        removeItem.target = self
        removeItem.image = GlassMetrics.symbol("trash", label: "移除暂存副本")
        menuTracking?(true)
        menu.popUp(positioning: nil, at: NSPoint(x: sender.bounds.minX, y: sender.bounds.minY), in: sender)
        menuTracking?(false)
    }

    @objc private func deliverFiles(_ item: NSMenuItem) {
        guard let action = ShelfDelivery.Action(rawValue: item.tag), !selectedFiles.isEmpty else { return }
        let files = selectedFiles
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.deliver?(action, files, self.deliveryButton)
        }
    }

    @objc private func shareViaAirDrop(_ sender: NSButton) {
        guard !selectedFiles.isEmpty, !deliveryBusy else { return }
        deliver?(.airDrop, selectedFiles, sender)
    }

    @objc private func toggleSelection() {
        selectionMode.toggle()
        let label = selectionMode ? "结束多选" : "进入多选"
        configure(selectButton, selectionMode ? "checkmark.circle.fill" : "checklist", label, #selector(toggleSelection))
        if !selectionMode { table.deselectAll(nil) }
        updateVisibleSelectors(animate: true)
        needsLayout = true
        sizeChanged?()
        window?.makeKey()
        window?.makeFirstResponder(table)
    }

    private func updateVisibleSelectors(animate: Bool = false) {
        let rows = table.rows(in: table.visibleRect)
        guard rows.location != NSNotFound, rows.length > 0 else { return }
        for row in rows.location..<NSMaxRange(rows) {
            (table.view(atColumn: 0, row: row, makeIfNecessary: false) as? FileShelfRow)?
                .setSelectionMode(selectionMode, selected: table.isRowSelected(row), animate: animate)
        }
    }

    @objc private func restoreTaken() { undo?() }
    @objc private func closeList() { dismiss?() }

    var sizeChanged: (() -> Void)?

    func focusFileList() { window?.makeFirstResponder(table) }

    func previewAnchor(for id: UUID) -> NSRect? {
        guard let window, let row = files.firstIndex(where: { $0.id == id }) else { return nil }
        let visibleRow = table.rect(ofRow: row).intersection(table.visibleRect)
        guard !visibleRow.isEmpty else { return nil }
        return window.convertToScreen(table.convert(visibleRow, to: nil))
    }

    func previewNeighbor(of id: UUID, direction: Int) -> ShelfFile? {
        let selected = selectedFiles
        let candidates = selected.count > 1 && selected.contains(where: { $0.id == id }) ? selected : files
        guard let index = candidates.firstIndex(where: { $0.id == id }),
              candidates.indices.contains(index + direction) else { return nil }
        return candidates[index + direction]
    }

    @objc private func openLocalAI() {
        localAI?(selectedFiles)
    }

    @objc private func openToolbox() {
        let targets = selectedFiles.isEmpty ? (files.first.map { [$0] } ?? []) : selectedFiles
        guard !targets.isEmpty else { return }
        toolbox?(targets)
    }

    @objc private func showPreview() {
        if let file = selectedFiles.first ?? files.first { preview?(file) }
    }

    @objc private func revealFile() { NSWorkspace.shared.activateFileViewerSelecting(selectedFiles.map(\.url)) }
    @objc private func removeSelection() { for file in selectedFiles { remove?(file) } }
}

private final class FileShelfRow: NSTableCellView {
    private let icon = NSImageView()
    private let label = NSTextField(labelWithString: "")
    private let divider = NSBox()
    private let selector = NSButton(title: "", target: nil, action: nil)
    private let fileType = NSTextField(labelWithString: "")
    private let reveal = NSButton()
    private let hover = MusicRailHoverRegion()
    private var selectionMode = false
    private var revealVisible = false
    private var selectionAnimating = false
    var toggle: (() -> Void)?
    init(file: ShelfFile) {
        url = file.url
        super.init(frame: .zero)
        let fileIcon = NSWorkspace.shared.icon(forFile: file.url.path)
        icon.image = fileIcon
        icon.alphaValue = 0.88
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.wantsLayer = true
        icon.layer?.cornerCurve = .continuous
        icon.layer?.cornerRadius = 3
        icon.layer?.masksToBounds = true
        label.stringValue = file.name
        label.font = .systemFont(ofSize: 12)
        label.lineBreakMode = .byTruncatingMiddle
        label.maximumNumberOfLines = 1
        fileType.stringValue = file.url.pathExtension.uppercased()
        fileType.textColor = .secondaryLabelColor
        fileType.font = .systemFont(ofSize: 9, weight: .regular)
        fileType.alignment = .right
        reveal.image = NSImage(systemSymbolName: "folder", accessibilityDescription: "在访达中显示")
        reveal.isBordered = false
        reveal.target = self
        reveal.action = #selector(revealFile)
        reveal.isHidden = true
        reveal.alphaValue = 0
        hover.autoresizingMask = [.width, .height]
        hover.entered = { [weak self] in self?.showReveal(true) }
        hover.exited = { [weak self] in self?.showReveal(false) }
        toolTip = file.name
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel(file.name)
        divider.boxType = .separator
        selector.isBordered = false
        selector.target = self
        selector.action = #selector(toggleSelection)
        selector.setAccessibilityRole(.checkBox)
        for view in [icon, label, divider, selector, fileType, reveal, hover] { addSubview(view) }
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        let request = QLThumbnailGenerator.Request(fileAt: file.url, size: NSSize(width: 24, height: 24),
                                                   scale: scale, representationTypes: [.thumbnail])
        QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { [weak self] thumbnail, _ in
            guard let thumbnail else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if self.window?.isVisible == true && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                    let fade = CATransition()
                    fade.type = .fade
                    fade.duration = 0.15
                    self.icon.layer?.add(fade, forKey: "thumbnailReady")
                }
                self.icon.image = thumbnail.nsImage
            }
        }
    }
    required init?(coder: NSCoder) { nil }

    func setSelectionMode(_ value: Bool, selected: Bool, animate: Bool = false) {
        let changed = selectionMode != value
        selectionMode = value
        if value { showReveal(false) }
        selector.image = NSImage(systemSymbolName: selected ? "checkmark.circle.fill" : "circle", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 14, weight: selected ? .semibold : .regular))
        selector.contentTintColor = selected ? .controlAccentColor : .tertiaryLabelColor
        selector.setAccessibilityLabel(label.stringValue)
        selector.setAccessibilityValue(selected ? 1 : 0)
        let animated = changed && animate && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if animated {
            selectionAnimating = true
            if selector.isHidden { selector.alphaValue = 0 }
            selector.isHidden = false
            for item in [icon, label] {
                item.wantsLayer = true
                let offset = item.layer?.presentation()?.transform.m41 ?? 0
                let movement = CABasicAnimation(keyPath: "transform.translation.x")
                movement.fromValue = offset + (value ? -23 : 23)
                movement.toValue = 0
                movement.duration = 0.18
                movement.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                item.layer?.add(movement, forKey: "selectMode")
            }
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.18
                selector.animator().alphaValue = value ? 1 : 0
            } completionHandler: { [weak self] in
                guard let self, self.selectionMode == value else { return }
                self.selectionAnimating = false
                self.selector.isHidden = !value
            }
        } else if changed || !selectionAnimating {
            selectionAnimating = false
            selector.isHidden = !value
            selector.alphaValue = value ? 1 : 0
        }
        needsLayout = true
    }

    @objc private func toggleSelection() { toggle?() }
    private let url: URL
    @objc private func revealFile() { NSWorkspace.shared.activateFileViewerSelecting([url]) }
    private func showReveal(_ value: Bool) {
        let show = value && !selectionMode
        guard revealVisible != show else { return }
        revealVisible = show
        reveal.isEnabled = show
        if window?.isVisible == true && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            reveal.isHidden = false
            fileType.isHidden = false
            NSAnimationContext.runAnimationGroup {
                $0.duration = 0.13
                reveal.animator().alphaValue = show ? 1 : 0
                fileType.animator().alphaValue = show ? 0 : 1
            } completionHandler: { [weak self] in
                guard let self, self.revealVisible == show else { return }
                self.reveal.isHidden = !show
                self.fileType.isHidden = show
            }
        } else {
            reveal.isHidden = !show
            fileType.isHidden = show
            reveal.alphaValue = show ? 1 : 0
            fileType.alphaValue = show ? 0 : 1
        }
    }

    override func layout() {
        super.layout()
        let inset: CGFloat = selectionMode ? 23 : 0
        selector.frame = NSRect(x: 4, y: (bounds.height - 22) / 2, width: 22, height: 22)
        icon.frame = NSRect(x: 6 + inset, y: (bounds.height - 20) / 2, width: 20, height: 20)
        label.frame = NSRect(x: 34 + inset, y: (bounds.height - 16) / 2, width: max(0, bounds.width - 77 - inset), height: 16)
        fileType.frame = NSRect(x: bounds.width - 41, y: 8, width: 32, height: 12)
        reveal.frame = NSRect(x: bounds.width - 30, y: 4, width: 23, height: 21)
        hover.frame = bounds
        divider.frame = NSRect(x: 6, y: 0, width: max(0, bounds.width - 12), height: 1)
    }

}

final class FileShelfQuickPreview: NSView {
    private let viewer = QLPreviewView(frame: .zero, style: .compact)
    private let name = NSTextField(labelWithString: "")
    private let closeButton = NSButton()
    var close: (() -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        name.font = .systemFont(ofSize: 12, weight: .medium)
        name.lineBreakMode = .byTruncatingMiddle
        closeButton.isBordered = false
        closeButton.title = ""
        closeButton.image = NSImage(systemSymbolName: "xmark.circle", accessibilityDescription: "关闭预览")
        closeButton.target = self
        closeButton.action = #selector(closePreview)
        addSubview(name)
        addSubview(closeButton)
        if let viewer { addSubview(viewer) }
    }
    required init?(coder: NSCoder) { nil }

    func show(_ file: ShelfFile) {
        name.stringValue = file.name
        viewer?.previewItem = file.url as NSURL
    }

    override func layout() {
        super.layout()
        name.frame = NSRect(x: 12, y: bounds.height - 26, width: max(0, bounds.width - 47), height: 16)
        closeButton.frame = NSRect(x: bounds.width - 29, y: bounds.height - 29, width: 21, height: 22)
        viewer?.frame = NSRect(x: 7, y: 7, width: max(0, bounds.width - 14), height: max(0, bounds.height - 38))
    }
    @objc private func closePreview() { close?() }
}

final class ShelfEntryButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class ShelfFeedbackButton: NSButton {
    var perform: (() -> Void)?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        isBordered = false
        font = .systemFont(ofSize: 11, weight: .semibold)
        target = self
        action = #selector(invoke)
    }
    required init?(coder: NSCoder) { nil }
    @objc private func invoke() { perform?() }
}
