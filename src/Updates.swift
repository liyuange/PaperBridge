import AppKit

private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct StableRelease: Decodable {
    let tag_name: String
    let prerelease, draft: Bool

    static func components(_ version: String) -> [Int]? {
        let parts = version.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, parts.allSatisfy({ p in
            (1...9).contains(p.count) && (p.count == 1 || p.first != "0") &&
            p.utf8.allSatisfy { (48...57).contains($0) }
        }) else { return nil }
        return parts.compactMap { Int($0) }
    }

    static func evaluate(_ data: Data, installed: String) -> UpdateState {
        guard let release = try? JSONDecoder().decode(Self.self, from: data),
              !release.prerelease, !release.draft, release.tag_name.hasPrefix("v"),
              let latest = components(String(release.tag_name.dropFirst())),
              let current = components(installed) else { return .failed }
        return current.lexicographicallyPrecedes(latest) ? .available(release.tag_name) : .current
    }
}

enum UpdateState: Equatable {
    case idle, checking, current, available(String), failed

    var message: Phrase {
        switch self {
        case .idle: return Phrase("Check GitHub for new releases.", "从 GitHub 检查新版本。")
        case .checking: return Phrase("Checking GitHub…", "正在查询 GitHub…")
        case .current: return Phrase("PaperBridge is up to date.", "纸桥已是最新版本。")
        case .available(let tag): return Phrase("PaperBridge \(tag) is available.", "纸桥 \(tag) 已发布。")
        case .failed: return Phrase("Couldn’t check GitHub. Try again later.", "暂时无法检查 GitHub 更新，请稍后再试。")
        }
    }
}

final class UpdateChecker: ObservableObject {
    static let installed = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
    private let defaults: UserDefaults
    private static let source = URL(string: "https://api.github.com/repos/liyuange/PaperBridge/releases/latest")!
    @Published private(set) var state: UpdateState = .idle
    @Published var automatic: Bool {
        didSet { defaults.set(automatic, forKey: "dailyUpdates") }
    }
    init(defaults: UserDefaults) {
        self.defaults = defaults
        automatic = defaults.bool(forKey: "dailyUpdates")
        if let tag = defaults.string(forKey: "latestStableTag"),
           tag.hasPrefix("v"), let latest = StableRelease.components(String(tag.dropFirst())),
           let installed = StableRelease.components(Self.installed),
           installed.lexicographicallyPrecedes(latest) { state = .available(tag) }
    }

    func due(_ date: Date) -> Bool {
        guard automatic, state != .checking else { return false }
        guard let last = defaults.object(forKey: "lastUpdateCheck") as? Date else { return true }
        return date < last || date.timeIntervalSince(last) >= 86400
    }

    func check() {
        guard state != .checking else { return }
        state = .checking
        defaults.set(Date(), forKey: "lastUpdateCheck")
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForResource = 18
        var request = URLRequest(url: Self.source)
        request.setValue("PaperBridge", forHTTPHeaderField: "User-Agent")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let session = URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: .main)
        session.dataTask(with: request) { [weak self] data, response, error in
            guard let self else { return }
            guard error == nil, let data, (response as? HTTPURLResponse)?.statusCode == 200 else {
                self.state = .failed
                return
            }
            self.state = StableRelease.evaluate(data, installed: Self.installed)
            switch self.state {
            case .available(let tag): self.defaults.set(tag, forKey: "latestStableTag")
            case .current: self.defaults.removeObject(forKey: "latestStableTag")
            default: break
            }
        }.resume()
        session.finishTasksAndInvalidate()
    }

    func showRelease() {
        guard case .available(let tag) = state,
              let url = URL(string: "https://github.com/liyuange/PaperBridge/releases/tag/" + tag) else { return }
        NSWorkspace.shared.open(url)
    }
}
