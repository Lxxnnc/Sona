// In-app Spotify WebView sign-in that captures the sp_dc cookie and clears only Spotify cookies on sign-out.

import BitChordCore
import Canvas
import InnerTube
import SwiftUI
import WebKit

/// Clears Spotify cookies and origin storage without touching YouTube or Google sessions in the shared store.
@MainActor
enum SpotifyWebSession {
    private static let spotifyHostSuffixes = ["spotify.com", "scdn.co"]

    static func clear() async {
        let store = WKWebsiteDataStore.default()
        let cookies = await store.httpCookieStore.allCookies()
        for cookie in cookies where isSpotifyHost(cookie.domain) {
            await store.httpCookieStore.deleteCookie(cookie)
        }
        let records = await store.dataRecords(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes())
        let spotifyRecords = records.filter { isSpotifyHost($0.displayName) }
        if !spotifyRecords.isEmpty {
            await store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), for: spotifyRecords)
        }
    }

    private static func isSpotifyHost(_ domainOrName: String) -> Bool {
        let cleaned = domainOrName
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
            .lowercased()
        guard !cleaned.isEmpty else { return false }
        return spotifyHostSuffixes.contains { cleaned == $0 || cleaned.hasSuffix(".\($0)") }
    }
}

/// Interactive `accounts.spotify.com` sign-in sheet matching Android's `SpotifyLoginScreen`, capturing
/// the `sp_dc` session cookie once login lands on `open.spotify.com` and saving it to Keychain.
struct SpotifyLoginSheet: View {
    var onConnected: ((String) -> Void)?

    @Environment(AppModel.self) private var app
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss
    @State private var controller: SpotifyLoginWebController
    private let startsLoading: Bool

    init(startsLoading: Bool = true, controller: SpotifyLoginWebController? = nil, onConnected: ((String) -> Void)? = nil) {
        self.startsLoading = startsLoading
        self.onConnected = onConnected
        _controller = State(initialValue: controller ?? SpotifyLoginWebController())
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: AppSymbol.close)
                        .font(.body.weight(.semibold))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .foregroundStyle(.primary)
                .accessibilityLabel(L10n.close)

                Text(L10n.spotifySignIn)
                    .font(AppTheme.Typeface.title)
                    .accessibilityAddTraits(.isHeader)

                Spacer()

                if controller.isLoading && !controller.captured {
                    ProgressView()
                        .padding(.trailing, 12)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(.bar)

            SpotifyLoginWebView(controller: controller)
                .ignoresSafeArea(edges: .bottom)
                .opacity(controller.captured ? 0 : 1)
        }
        .background(Color(.systemBackground))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("spotify.loginSheet")
        .onAppear {
            controller.resume()
            controller.onTokenCaptured = { token in
                settings.spotifySpdcToken = token
                Task { await app.spotifyTokens.reset() }
                onConnected?(token)
                dismiss()
            }
            if startsLoading { controller.start() }
        }
        .onDisappear { controller.tearDown() }
    }
}

@MainActor
@Observable
final class SpotifyLoginWebController: NSObject, WKNavigationDelegate {
    private static let loginURL = URL(string: "https://accounts.spotify.com/login?continue=https%3A%2F%2Fopen.spotify.com%2F")!
    private static let allowedHostSuffixes = [
        "spotify.com", "scdn.co", "google.com", "gstatic.com", "googleusercontent.com",
        "accounts.youtube.com", "facebook.com", "fbcdn.net", "apple.com", "icloud.com",
    ]
    private static let maxCookieAttempts = 12
    private static let cookieRetryDelay: Duration = .milliseconds(350)

    let webView: WKWebView
    private(set) var captured = false
    private(set) var isLoading = false
    private(set) var isTornDown = false
    @ObservationIgnored var onTokenCaptured: ((String) -> Void)?

    @ObservationIgnored private var attempts = 0
    @ObservationIgnored private var reading = false
    @ObservationIgnored private var started = false
    @ObservationIgnored private var loadWasInterrupted = false
    @ObservationIgnored private var interruptedURL: URL?
    @ObservationIgnored private var inFlightURL: URL?
    @ObservationIgnored private var urlObservation: NSKeyValueObservation?
    @ObservationIgnored private var loadingObservation: NSKeyValueObservation?

    override init() {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        configuration.applicationNameForUserAgent = YouTubeWebLogin.safariApplicationName
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        webView.navigationDelegate = self
        urlObservation = webView.observe(\.url, options: [.new]) { [weak self] view, _ in
            let url = view.url
            Task { @MainActor in self?.urlChanged(url) }
        }
        loadingObservation = webView.observe(\.isLoading, options: [.initial, .new]) { [weak self] view, _ in
            let loading = view.isLoading
            Task { @MainActor in self?.isLoading = loading }
        }
    }

    func start() {
        guard !started else { return }
        started = true
        webView.load(URLRequest(url: Self.loginURL))
    }

    private func urlChanged(_ url: URL?) {
        guard let host = url?.host?.lowercased(), host == "open.spotify.com" else { return }
        harvestCookie()
    }

    private func harvestCookie() {
        guard !isTornDown, !captured, !reading else { return }
        guard attempts < Self.maxCookieAttempts else {
            DebugLog.w("SpotifyLogin", "sp_dc cookie absent after \(attempts) checks")
            return
        }
        attempts += 1
        reading = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            let cookies = await self.webView.configuration.websiteDataStore.httpCookieStore.allCookies()
            self.reading = false
            guard !self.isTornDown, !self.captured else { return }
            if let token = cookies.first(where: {
                $0.name == "sp_dc"
                    && $0.domain.lowercased().hasSuffix("spotify.com")
                    && !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            })?.value.trimmingCharacters(in: .whitespacesAndNewlines) {
                self.captured = true
                DebugLog.d("SpotifyLogin", "captured sp_dc cookie after \(self.attempts) check(s)")
                self.onTokenCaptured?(token)
                return
            }
            try? await Task.sleep(for: Self.cookieRetryDelay)
            self.harvestCookie()
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        inFlightURL = nil
        urlChanged(webView.url)
    }

    func tearDown() {
        if !isTornDown {
            loadWasInterrupted = webView.isLoading
            interruptedURL = inFlightURL ?? webView.url
        }
        isTornDown = true
        webView.pauseAllMediaPlayback()
        webView.setAllMediaPlaybackSuspended(true)
        webView.stopLoading()
    }

    func resume() {
        guard isTornDown else { return }
        isTornDown = false
        webView.setAllMediaPlaybackSuspended(false)
        guard loadWasInterrupted else { return }
        loadWasInterrupted = false
        webView.load(URLRequest(url: interruptedURL ?? Self.loginURL))
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
    ) {
        if navigationAction.targetFrame?.isMainFrame == true {
            guard Self.isAllowedLoginURL(navigationAction.request.url) else {
                decisionHandler(.cancel)
                return
            }
            inFlightURL = navigationAction.request.httpMethod == "GET" ? navigationAction.request.url : nil
        }
        decisionHandler(.allow)
    }

    private static func isAllowedLoginURL(_ url: URL?) -> Bool {
        guard let url, url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased() else { return false }
        return allowedHostSuffixes.contains { host == $0 || host.hasSuffix(".\($0)") }
    }
}

private struct SpotifyLoginWebView: UIViewRepresentable {
    let controller: SpotifyLoginWebController

    func makeUIView(context: Context) -> WKWebView {
        let webView = controller.webView
        webView.allowsBackForwardNavigationGestures = true
        webView.isOpaque = false
        webView.backgroundColor = .systemBackground
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
