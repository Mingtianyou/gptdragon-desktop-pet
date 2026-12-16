import AppKit
import Foundation
import Darwin
#if PERCH_SPARKLE
import Sparkle
#endif

final class UpdateTransfer: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let limit: Int64
    private let file: FileHandle?
    private var count: Int64 = 0
    private var data = Data()
    private var error: Error?
    private let completion: CheckedContinuation<Data, Error>

    private init(limit: Int64, file: FileHandle?, completion: CheckedContinuation<Data, Error>) {
        self.limit = limit
        self.file = file
        self.completion = completion
    }

    static func load(_ url: URL, limit: Int64, destination: URL? = nil) async throws -> Data {
        guard DownloadRelease.permits(url) else { throw DownloadUpdateError.invalidRelease }
        let file: FileHandle?
        if let destination {
            try Data().write(to: destination, options: .withoutOverwriting)
            file = try FileHandle(forWritingTo: destination)
        } else {
            file = nil
        }
        return try await withCheckedThrowingContinuation { completion in
            let transfer = UpdateTransfer(limit: limit, file: file, completion: completion)
            let configuration = URLSessionConfiguration.ephemeral
            configuration.urlCache = nil
            configuration.httpCookieStorage = nil
            configuration.urlCredentialStorage = nil
            configuration.timeoutIntervalForRequest = 30
            configuration.timeoutIntervalForResource = destination == nil ? 30 : 30 * 60
            SystemProxyConfig.apply(to: configuration)
            let session = URLSession(configuration: configuration, delegate: transfer, delegateQueue: nil)
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
            request.setValue("GPTDragon-macOS", forHTTPHeaderField: "User-Agent")
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            session.dataTask(with: request).resume()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(DownloadRelease.permits(request.url) ? request : nil)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        let status = (response as? HTTPURLResponse)?.statusCode
        guard status == 200, DownloadRelease.permits(response.url),
              response.expectedContentLength <= limit else {
            error = DownloadUpdateError.downloadFailed
            completionHandler(.cancel)
            return
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive bytes: Data) {
        guard error == nil else { return }
        count += Int64(bytes.count)
        guard count <= limit else {
            error = DownloadUpdateError.downloadFailed
            dataTask.cancel()
            return
        }
        do {
            if let file { try file.write(contentsOf: bytes) }
            else { data.append(bytes) }
        } catch {
            self.error = error
            dataTask.cancel()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError transportError: Error?) {
        defer { session.finishTasksAndInvalidate() }
        do { try file?.close() } catch { self.error = error }
        if let error = error ?? transportError { completion.resume(throwing: error) }
        else { completion.resume(returning: data) }
    }
}

@MainActor
final class GitHubUpdater {
    enum State {
        case hidden, available(String), downloading, downloaded(URL), retry(String)

        var label: String? {
            switch self {
            case .hidden: return nil
            case .available(let version): return "下载新版 \(version)"
            case .downloading: return "正在下载并校验新版…"
            case .downloaded: return "新版已下载，点击在访达中显示"
            case .retry(let version): return "下载 \(version) 失败，点击重试"
            }
        }
        var acceptsClick: Bool {
            if case .downloading = self { return false }
            return label != nil
        }
    }
    #if PERCH_SPARKLE
    private lazy var installer = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
    #endif
    private let installed: ReleaseVersion
    private var timer: Timer?
    private var checking = false
    private var generation = UUID()
    private var offer: DownloadRelease?
    private(set) var state: State = .hidden { didSet { changed?(state) } }
    var changed: ((State) -> Void)?
    var checked: ((String) -> Void)?

    init(version: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "") {
        installed = ReleaseVersion(version, installed: true) ?? ReleaseVersion("0.0.0")!
    }

    private let lastAttemptKey = "lastAutomaticReleaseCheck"
    private let lastOfferKey = "verifiedReleaseFeed"
    private let day: TimeInterval = 86400

    func start() {
        guard timer == nil else { return }
        let defaults = UserDefaults.standard
        if let bytes = defaults.data(forKey: lastOfferKey),
           let restored = try? DownloadRelease.select(bytes, installed: installed) {
            offer = restored
            state = .available(restored.version)
        }
        let now = Date()
        let last = defaults.object(forKey: lastAttemptKey) as? Date ?? .distantPast
        let next = last > now ? now : last.addingTimeInterval(day)
        let timer = Timer(fire: max(now.addingTimeInterval(12), next), interval: day,
                          repeats: true) { [weak self] _ in
            Task { @MainActor in self?.check() }
        }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func check(manual: Bool = false) {
        if case .downloaded(let url) = state, offer?.hasDownloadedPackage(at: url) != true {
            state = offer.map { .available($0.version) } ?? .hidden
        }
        guard !checking else { return }
        if case .downloading = state { return }
        if !manual {
            let now = Date()
            let last = UserDefaults.standard.object(forKey: lastAttemptKey) as? Date ?? .distantPast
            if last <= now && now.timeIntervalSince(last) < day {
                timer?.fireDate = last.addingTimeInterval(day)
                return
            }
            UserDefaults.standard.set(now, forKey: lastAttemptKey)
        }
        checking = true
        let token = generation
        Task { [weak self] in
            defer { self?.checking = false }
            do {
                let bytes = try await UpdateTransfer.load(DownloadRelease.feedURL, limit: 1024 * 1024)
                guard let self, self.generation == token else { return }
                let next = try DownloadRelease.select(bytes, installed: self.installed)
                UserDefaults.standard.set(next == nil ? nil : bytes, forKey: self.lastOfferKey)
                // Keep the Finder shortcut only for the exact same verified release.
                // A newer/changed release must become a fresh download offer.
                let alreadyDownloaded: Bool
                if case .downloaded(let url) = self.state, let next,
                   next == self.offer, next.hasDownloadedPackage(at: url) {
                    alreadyDownloaded = true
                } else {
                    alreadyDownloaded = false
                }
                self.offer = next
                if !alreadyDownloaded {
                    self.state = next.map { .available($0.version) } ?? .hidden
                }
                if manual {
                    self.checked?(alreadyDownloaded ? "新版已下载，可点击下载图标在访达中显示" :
                        next.map { "可下载新版 \($0.version)" } ?? "当前已是最新发布版本")
                }
            } catch {
                guard let self, self.generation == token else { return }
                if manual { self.checked?("暂未获取到可用版本，请稍后重试") }
            }
        }
    }

    func activate() {
        if case .downloaded(let url) = state {
            if offer?.hasDownloadedPackage(at: url) == true {
                NSWorkspace.shared.activateFileViewerSelecting([url])
                return
            }
            state = offer.map { .available($0.version) } ?? .hidden
        }
        guard state.acceptsClick, let offer else { return }
        #if PERCH_SPARKLE
        // Daily discovery remains on GitHub. Only an explicit click starts the installer.
        installer.checkForUpdates(nil)
        #else
        generation = UUID()
        state = .downloading
        Task { [weak self] in
            do {
                let url = try await Task.detached(priority: .utility) {
                    try await Self.download(offer)
                }.value
                self?.state = .downloaded(url)
                NSWorkspace.shared.activateFileViewerSelecting([url])
            } catch {
                self?.state = .retry(offer.version)
            }
        }
    #endif
    }

    private nonisolated static func download(_ release: DownloadRelease) async throws -> URL {
        let files = FileManager.default
        let downloads = try files.url(for: .downloadsDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let directory = downloads.appendingPathComponent("Perch-\(release.version)-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try files.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        var keep = false
        defer { if !keep { try? files.removeItem(at: directory) } }
        let partial = directory.appendingPathComponent(release.fileName + ".download")
        _ = try await UpdateTransfer.load(release.url, limit: release.size, destination: partial)
        try release.verify(partial)
        // Preserve normal macOS download handling when the ZIP is opened by the user.
        let quarantine = "0083;\(String(Int(Date().timeIntervalSince1970), radix: 16));GPTDragon;\(UUID().uuidString)"
        let result = quarantine.withCString {
            setxattr(partial.path, "com.apple.quarantine", $0, strlen($0), 0, 0)
        }
        guard result == 0 else { throw DownloadUpdateError.downloadFailed }
        let destination = directory.appendingPathComponent(release.fileName)
        try files.moveItem(at: partial, to: destination)
        keep = true
        return destination
    }
}

