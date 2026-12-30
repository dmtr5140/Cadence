//
//  ServiceLogin.swift
//  Cadence
//
//  In-app web sign-in for Yandex Music and SoundCloud. YouTube Music uses
//  its own sign-in flow.
//

import SwiftUI
import WebKit

/// What to load, when to call it done, and where to look for the result.
struct ServiceLoginRequest {
    let title: String
    let startURL: URL
    /// Hosts that mean the round trip is over. Empty means "any host".
    var finishHosts: [String] = []
    /// Paths that mean the same; used where the host alone is not enough.
    var finishPaths: [String] = []
    /// Keys to look for in the URL fragment or query (implicit OAuth).
    var tokenKeys: [String] = []
    /// When not empty, cookies from these domains are collected as well.
    var cookieHosts: [String] = []
    /// Wait until this cookie is present before completing on a finish URL.
    var requiredCookie: String?
    var userAgent: String?
}

struct ServiceLoginOutcome {
    var token: String?
    var cookies: [String: String] = [:]
}

struct ServiceLoginView: View {
    let request: ServiceLoginRequest
    let onFinish: (ServiceLoginOutcome) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ServiceLoginWeb(request: request) { outcome in
                onFinish(outcome)
                dismiss()
            }
            .ignoresSafeArea(edges: .bottom)
            .navigationTitle(request.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }
}

private struct ServiceLoginWeb: UIViewControllerRepresentable {
    let request: ServiceLoginRequest
    let onFinish: (ServiceLoginOutcome) -> Void

    func makeUIViewController(context: Context) -> ServiceLoginController {
        ServiceLoginController(request: request, onFinish: onFinish)
    }

    func updateUIViewController(_ controller: ServiceLoginController, context: Context) {}
}

final class ServiceLoginController: UIViewController {
    private let request: ServiceLoginRequest
    private let onFinish: (ServiceLoginOutcome) -> Void
    private var delegate: ServiceLoginDelegate?
    private weak var cookieStore: WKHTTPCookieStore?
    private var finished = false

    init(request: ServiceLoginRequest, onFinish: @escaping (ServiceLoginOutcome) -> Void) {
        self.request = request
        self.onFinish = onFinish
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()

        let webView = WKWebView(frame: .zero, configuration: config)
        let delegate = ServiceLoginDelegate(request: request) { [weak self] outcome in
            self?.finish(outcome)
        }
        delegate.webView = webView
        self.delegate = delegate
        webView.navigationDelegate = delegate
        if request.requiredCookie != nil {
            cookieStore = config.websiteDataStore.httpCookieStore
            cookieStore?.add(delegate)
        }
        if let agent = request.userAgent { webView.customUserAgent = agent }

        view = webView
        webView.load(URLRequest(url: request.startURL))
    }

    private func finish(_ outcome: ServiceLoginOutcome) {
        guard !finished else { return }
        finished = true
        if let delegate { cookieStore?.remove(delegate) }
        onFinish(outcome)
    }
}

private final class ServiceLoginDelegate: NSObject, WKNavigationDelegate, WKHTTPCookieStoreObserver {
    private let request: ServiceLoginRequest
    private let onFinish: (ServiceLoginOutcome) -> Void
    weak var webView: WKWebView?
    private var isHarvesting = false

    init(request: ServiceLoginRequest, onFinish: @escaping (ServiceLoginOutcome) -> Void) {
        self.request = request
        self.onFinish = onFinish
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.allow)
            return
        }
        // Implicit OAuth answers in the fragment, which never reaches didFinish
        // as a document we could inspect — catch it on the way.
        if let token = token(in: url) {
            decisionHandler(.cancel)
            harvest(webView: webView, token: token)
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard let url = webView.url, isFinishURL(url) else { return }
        completeIfReady(webView: webView, url: url)
    }

    func cookiesDidChange(in cookieStore: WKHTTPCookieStore) {
        guard !isHarvesting, let webView, let url = webView.url, isFinishURL(url) else { return }
        completeIfReady(webView: webView, url: url)
    }

    private func completeIfReady(webView: WKWebView, url: URL) {
        guard !isHarvesting else { return }
        guard let required = request.requiredCookie else {
            harvest(webView: webView, token: token(in: url))
            return
        }
        webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { [weak self, weak webView] cookies in
            guard let self, let webView, !self.isHarvesting else { return }
            let hasRequired = cookies.contains { cookie in
                cookie.name == required
                    && !cookie.value.isEmpty
                    && (self.request.cookieHosts.isEmpty
                        || self.request.cookieHosts.contains { cookie.domain.contains($0) })
            }
            guard hasRequired else { return }
            self.harvest(webView: webView, token: self.token(in: url))
        }
    }

    private func isFinishURL(_ url: URL) -> Bool {
        let hostMatches = request.finishHosts.isEmpty
            || request.finishHosts.contains { url.host?.contains($0) == true }
        let pathMatches = request.finishPaths.isEmpty || request.finishPaths.contains(url.path)
        return hostMatches && pathMatches
    }

    private func token(in url: URL) -> String? {
        guard !request.tokenKeys.isEmpty else { return nil }
        let raw = url.absoluteString
        guard let hashIndex = raw.firstIndex(of: "#") else { return nil }
        let fragment = String(raw[raw.index(after: hashIndex)...])
        for pair in fragment.split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2 else { continue }
            let key = String(parts[0])
            guard request.tokenKeys.contains(key) else { continue }
            let value = String(parts[1])
            return value.isEmpty ? nil : value.removingPercentEncoding ?? value
        }
        return nil
    }

    private func harvest(webView: WKWebView, token: String?) {
        guard !isHarvesting else { return }
        isHarvesting = true

        let deliver: ([String: String]) -> Void = { [weak self] cookies in
            guard let self else { return }
            var outcome = ServiceLoginOutcome()
            outcome.token = token
            outcome.cookies = cookies
            DispatchQueue.main.async { self.onFinish(outcome) }
        }

        guard !request.cookieHosts.isEmpty else {
            deliver([:])
            return
        }
        webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { cookies in
            var collected: [String: String] = [:]
            for cookie in cookies where self.request.cookieHosts.contains(where: { cookie.domain.contains($0) }) {
                collected[cookie.name] = cookie.value
            }
            deliver(collected)
        }
    }
}

extension ServiceAccount {
    var loginRequest: ServiceLoginRequest {
        switch self {
        case .yandex:
            // Implicit flow of the Yandex Music client: the token lands in the
            // fragment, which the webview delegate catches before it vanishes.
            let url = URL(string: "https://oauth.yandex.ru/authorize?response_type=token&client_id=23cabbbdc6cd418abb4b39c32c41195d")!
            return ServiceLoginRequest(
                title: "Yandex Music",
                startURL: url,
                tokenKeys: ["access_token"],
                cookieHosts: ["yandex"]
            )
        case .soundcloud:
            let url = URL(string: "https://soundcloud.com/signin")!
            return ServiceLoginRequest(
                title: "SoundCloud",
                startURL: url,
                finishHosts: ["soundcloud.com"],
                finishPaths: ["/", "/discover", "/feed", "/you/library"],
                cookieHosts: ["soundcloud.com"],
                userAgent: ServiceUserAgents.desktop
            )
        case .youtube:
            let url = URL(string: "https://music.youtube.com")!
            return ServiceLoginRequest(title: title, startURL: url)
        }
    }

    /// Saves cookies/token from a completed `ServiceLoginView` round-trip.
    /// Returns an optional status message suitable for displaying to the user.
    @discardableResult
    func saveLoginOutcome(_ outcome: ServiceLoginOutcome) -> (success: Bool, message: String) {
        if self == .soundcloud, !outcome.cookies.isEmpty {
            var session = ServiceSession()
            session.cookies = outcome.cookies
            if let id = outcome.cookies["client_id"] { session.token = id }
            guard ServiceSessionStore.save(session, for: self) else {
                return (false, String(localized: "Could not save the session to Keychain."))
            }
            return (true, String(localized: "Done: SoundCloud connected"))
        }
        guard outcome.token != nil || !outcome.cookies.isEmpty else {
            return (false, String(localized: "\(title): sign-in did not finish"))
        }
        guard ServiceSessionStore.adopt(outcome, for: self) else {
            return (false, String(localized: "Could not save the session to Keychain."))
        }
        return (true, String(localized: "Done: \(title) connected"))
    }
}
