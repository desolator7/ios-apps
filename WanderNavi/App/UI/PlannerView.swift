import SwiftUI
import WebKit

struct PlannerPoint {
    let name: String
    let lat: Double
    let lon: Double
}

struct PlannerRequest: Identifiable {
    let id = UUID()
    var tourID: Int? = nil
    var copy = false
    var placeID: Int? = nil
    var point: PlannerPoint? = nil
    var bounds: [Double]? = nil

    fileprivate func parameters(userID: Int) -> [String: Any] {
        var result: [String: Any] = ["userID": userID, "copy": copy]
        result["tourID"] = tourID
        result["placeID"] = placeID
        if let point {
            result["point"] = ["name": point.name, "lat": point.lat, "lon": point.lon] as [String: Any]
        }
        if let bounds, bounds.count == 4, bounds.allSatisfy(\.isFinite) {
            result["bounds"] = bounds
        }
        return result
    }
}

@MainActor
struct PlannerView: View {
    @EnvironmentObject private var server: WanderServer
    let request: PlannerRequest
    @Binding var closing: Bool
    let onSaved: (Int) -> Void
    let onClose: () -> Void
    @StateObject private var browser = PlannerBrowser()
    @State private var retry = 0

    var body: some View {
        ZStack {
            WanderTheme.background
            if let webView = browser.webView {
                PlannerPage(webView: webView)
                    .id(ObjectIdentifier(webView))
                    .opacity(browser.ready ? 1 : 0)
                    .allowsHitTesting(browser.ready)
                    .accessibilityHidden(!browser.ready)
            }
            if !browser.ready {
                VStack(spacing: 16) {
                    if let problem = browser.problem {
                        Text(problem).foregroundStyle(WanderTheme.error).multilineTextAlignment(.center)
                        if server.signedIn {
                            Button("Erneut versuchen") { retry += 1 }.wanderPrimaryButton()
                        }
                    } else {
                        ProgressView("Planer wird geöffnet …")
                    }
                    Button("Schließen", action: onClose)
                }.padding()
            }
        }
        .task(id: retry) {
            await browser.start(server: server, request: request, saved: onSaved, close: onClose,
                                cancel: { [binding = $closing] in binding.wrappedValue = false })
        }
        .onChange(of: closing, initial: true) { _, leave in
            guard leave else { return }
            if browser.ready { browser.requestClose() } else { onClose() }
        }
        .onDisappear { browser.stop() }
    }
}

private struct PlannerPage: UIViewRepresentable {
    let webView: WKWebView
    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

// The web editor owns the draft and the save request. No credentials, GPX data or
// route geometry cross the messaging interface. Swift reloads a saved ID via the API.
@MainActor
private final class PlannerBrowser: NSObject, ObservableObject, WKNavigationDelegate, WKScriptMessageHandlerWithReply {
    @Published private(set) var webView: WKWebView?
    @Published private(set) var ready = false
    @Published private(set) var problem: String?
    private static let channel = "wanderPlanner"
    private weak var server: WanderServer?
    private var scope: String?
    private var login: PlannerLogin?
    private var page: URL?
    private var request: PlannerRequest?
    private var launched = false
    private var consumed = false
    private var timeout: Task<Void, Never>?
    private var saved: ((Int) -> Void)?
    private var close: (() -> Void)?
    private var cancel: (() -> Void)?

    // Keep IndexedDB drafts across restarts without sharing any website data
    // with another server, account, the standalone PWA or the sign-in browser.
    private func dataStore(for login: PlannerLogin) -> WKWebsiteDataStore {
        let key = "WanderNavi.Planner.\(login.origin.absoluteString)#\(login.userID)"
        let id = UserDefaults.standard.string(forKey: key).flatMap(UUID.init(uuidString:)) ?? UUID()
        UserDefaults.standard.set(id.uuidString, forKey: key)
        return WKWebsiteDataStore(forIdentifier: id)
    }

    func start(server: WanderServer, request: PlannerRequest, saved: @escaping (Int) -> Void,
               close: @escaping () -> Void, cancel: @escaping () -> Void) async {
        stop()
        guard let current = server.scope, scope == nil || scope == current else {
            problem = WanderError.authentication.localizedDescription
            return
        }
        scope = current
        self.server = server
        self.saved = saved
        self.close = close
        self.cancel = cancel
        self.request = consumed ? PlannerRequest() : request
        problem = nil
        do {
            let access = try await server.plannerLogin()
            try Task.checkCancellation()
            guard access.valid, let url = URL(string: access.origin.absoluteString + "/?view=planner")
            else { throw WanderError.authentication }
            login = access
            access.onInvalidation = { [weak self] in self?.fail(WanderError.authentication.localizedDescription) }
            let config = WKWebViewConfiguration()
            let store = dataStore(for: access)
            config.websiteDataStore = store
            await store.removeData(ofTypes: [WKWebsiteDataTypeCookies], modifiedSince: .distantPast)
            guard login === access, access.valid, !Task.isCancelled else { return }
            await store.httpCookieStore.setCookie(access.cookie)
            guard login === access, access.valid, !Task.isCancelled else {
                await store.httpCookieStore.deleteCookie(access.cookie)
                return
            }
            config.userContentController.addScriptMessageHandler(self, contentWorld: .page, name: Self.channel)
            let view = WKWebView(frame: .zero, configuration: config)
            view.scrollView.contentInsetAdjustmentBehavior = .never
            view.scrollView.bounces = false
            view.allowsLinkPreview = false
            view.navigationDelegate = self
            webView = view
            page = url
            view.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30))
            timeout = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(40)) } catch { return }
                self?.fail("Der Server hat den App-Planer nicht geöffnet. Prüfe die Verbindung und die Serverversion.")
            }
        } catch {
            if !Task.isCancelled { fail(error.localizedDescription) }
        }
    }

    func stop() {
        timeout?.cancel()
        timeout = nil
        login?.onInvalidation = nil
        login = nil
        if let view = webView {
            view.stopLoading()
            view.navigationDelegate = nil
            let config = view.configuration
            config.userContentController.removeScriptMessageHandler(forName: Self.channel, contentWorld: .page)
            config.websiteDataStore.removeData(ofTypes: [WKWebsiteDataTypeCookies], modifiedSince: .distantPast) {}
        }
        webView = nil
        page = nil
        launched = false
        ready = false
        saved = nil
        close = nil
        cancel = nil
    }

    private func fail(_ message: String) {
        cancel?()
        stop()
        problem = message
    }

    func requestClose() {
        webView?.evaluateJavaScript("window.dispatchEvent(new Event('wander-planner-close'))") { [weak self] _, error in
            if error != nil { self?.cancel?() }
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard webView === self.webView, login?.valid == true, !launched,
              action.targetFrame?.isMainFrame == true, action.request.httpMethod == "GET",
              action.request.url == page else { return .cancel }
        return .allow
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        guard webView === self.webView, login?.valid == true, response.isForMainFrame,
              response.response.url == page, response.response.mimeType == "text/html",
              (response.response as? HTTPURLResponse)?.statusCode == 200 else {
            if webView === self.webView && !launched { fail("Der Server hat keine gültige Planerseite geliefert.") }
            return .cancel
        }
        return .allow
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if webView === self.webView && !ready { fail("Der Planer ist nicht erreichbar. Prüfe die Internetverbindung.") }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        if webView === self.webView && !ready { fail("Der Planer konnte nicht geladen werden.") }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        if webView === self.webView { fail("Der Planer wurde beendet. Du kannst den lokal gesicherten Entwurf erneut öffnen.") }
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler: @escaping @MainActor @Sendable (Any?, String?) -> Void) {
        let source = message.frameInfo.securityOrigin
        guard let login, login.valid, let webView, message.webView === webView,
              message.frameInfo.isMainFrame, webView.url == page, source.protocol == "https",
              source.host.lowercased() == login.origin.host?.lowercased(),
              (source.port == 0 ? 443 : source.port) == (login.origin.port ?? 443),
              message.name == Self.channel, let body = message.body as? [String: Any],
              let version = body["version"] as? NSNumber, CFGetTypeID(version) != CFBooleanGetTypeID(),
              version == 1, let type = body["type"] as? String else {
            replyHandler(nil, "Ungültige Planernachricht.")
            return
        }
        switch type {
        case "start" where !launched:
            launched = true
            replyHandler(request?.parameters(userID: login.userID), nil)
        case "ready" where launched && !ready:
            timeout?.cancel()
            ready = true
            consumed = true
            replyHandler(true, nil)
        case "expired" where launched:
            replyHandler(true, nil)
            let current = server
            fail(WanderError.authentication.localizedDescription)
            Task { try? await current?.refresh() }
        case "cancel" where ready:
            replyHandler(true, nil)
            cancel?()
        case "close" where ready:
            replyHandler(true, nil)
            let callback = close
            stop()
            callback?()
        case "saved" where ready:
            guard let id = body["id"] as? Int, id > 0, id <= 9_007_199_254_740_991,
                  let number = body["id"] as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else {
                replyHandler(nil, "Ungültige Tour-ID.")
                return
            }
            replyHandler(true, nil)
            let callback = saved
            stop()
            callback?(id)
        default:
            replyHandler(nil, "Unbekannte Planeraktion.")
        }
    }
}
