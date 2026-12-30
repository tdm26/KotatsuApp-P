import SwiftUI
import WebKit

/// Opens a site in a web view so the person can pass a Cloudflare check, then copies the
/// site's cookies to the app, the same idea as Android's "Open in browser" for protected sources.
struct BrowserVerifyView: View {
    let url: URL
    var signIn = false
    var onFinish: () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    @State private var webView = WKWebView()

    var body: some View {
        NavigationStack {
            WebViewContainer(webView: webView, url: url)
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle(url.host ?? "Website")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") {
                            Task {
                                await copyCookies()
                                dismiss()
                                onFinish()
                            }
                        }
                    }
                }
                .safeAreaInset(edge: .top) {
                    Text(signIn
                         ? "Sign in or open the chapter here first. When its pictures show, tap Done."
                         : "Wait until the site has fully loaded (solve the check if one appears), then tap Done.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(8)
                        .frame(maxWidth: .infinity)
                        .background(.bar)
                }
        }
    }

    /// Clears what sites have stored: their cookies in the app and everything in its browser.
    static func forgetSites() async {
        HTTPCookieStorage.shared.removeCookies(since: .distantPast)
        await WKWebsiteDataStore.default().removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
    }

    private func copyCookies() async {
        let cookies = await webView.configuration.websiteDataStore.httpCookieStore.allCookies()
        for cookie in cookies {
            HTTPCookieStorage.shared.setCookie(cookie)
        }
    }
}

private struct WebViewContainer: UIViewRepresentable {
    let webView: WKWebView
    let url: URL

    func makeUIView(context: Context) -> WKWebView {
        // Match the app's request User-Agent so the site's clearance cookie is accepted.
        webView.customUserAgent = SourceHTTP.userAgent
        webView.load(URLRequest(url: url))
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {}
}

/// A button that opens `BrowserVerifyView` and runs `retry` afterwards.
struct VerifyInBrowserButton: View {
    let url: URL
    var signIn = false
    let retry: () async -> Void
    @State private var showBrowser = false

    var body: some View {
        Button {
            showBrowser = true
        } label: {
            Label(signIn ? "Open website to sign in" : "Open website", systemImage: "safari")
        }
        .buttonStyle(.bordered)
        .sheet(isPresented: $showBrowser) {
            BrowserVerifyView(url: url, signIn: signIn) {
                Task { await retry() }
            }
        }
    }
}
