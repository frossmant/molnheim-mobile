import SwiftUI
import WebKit

struct ConsoleTarget: Identifiable {
    let url: URL
    let name: String
    var id: URL { url }
}

struct ConsoleView: View {
    let target: ConsoleTarget
    let cookies: WKWebsiteDataStore
    @Environment(\.dismiss) private var dismiss
    @State private var attempt = 0
    @State private var issue: String?
    @State private var loading = true

    var body: some View {
        VStack(spacing: 0) {
            #if os(iOS)
            HStack {
                Button("Close") { dismiss() }
                Spacer()
                VStack {
                    Text(target.name).font(.headline)
                    Text(target.url.host ?? "").font(.caption).foregroundStyle(.secondary)
                }.lineLimit(1)
                Spacer()
                Button("Reconnect", systemImage: "arrow.clockwise") {
                    issue = nil
                    loading = true
                    attempt += 1
                }.labelStyle(.iconOnly)
            }.padding(12)
            Divider()
            #endif
            if let issue {
                ContentUnavailableView {
                    Label("Console unavailable", systemImage: "network.slash")
                } description: { Text(issue) } actions: {
                    Button("Reconnect") {
                        self.issue = nil
                        loading = true
                        attempt += 1
                    }
                }
            } else {
                ConsoleBrowser(url: target.url, cookies: cookies, issue: $issue, loading: $loading, enhanceVNC: true)
                    .id(attempt)
                    .overlay { if loading { ProgressView() } }
            }
        }
    }
}

struct ConsoleBrowser {
    let url: URL
    let cookies: WKWebsiteDataStore
    @Binding var issue: String?
    @Binding var loading: Bool
    var enhanceVNC = false
    var finished: (() -> Void)? = nil

    @MainActor
    final class Delegate: NSObject, WKNavigationDelegate {
        let parent: ConsoleBrowser
        init(_ parent: ConsoleBrowser) { self.parent = parent }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard action.request.url?.sameServer(as: parent.url) == true else {
                decisionHandler(.cancel)
                parent.issue = "Only HTTPS navigation on the configured WebVirtCloud server is allowed."
                return
            }
            decisionHandler(.allow)
        }
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            parent.loading = false
            parent.finished?()
        }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            if (error as NSError).code != NSURLErrorCancelled { parent.issue = error.localizedDescription }
        }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            parent.issue = error.localizedDescription
        }
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            parent.issue = "Console closed unexpectedly. Reconnect to try again."
        }
    }

    @MainActor func makeCoordinator() -> Delegate { Delegate(self) }
    @MainActor func browser(_ delegate: Delegate) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = cookies
        if enhanceVNC, let file = Bundle.main.url(forResource:"ConsoleToolbar",withExtension:"txt"),
           let script = try? String(contentsOf:file,encoding:.utf8) {
            let injection = WKUserScript(source:script,injectionTime:.atDocumentEnd,
                                         forMainFrameOnly:true,in:.defaultClient)
            config.userContentController.addUserScript(injection)
        }
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = delegate
        view.load(URLRequest(url: url))
        return view
    }
}

#if os(iOS)
extension ConsoleBrowser: UIViewRepresentable {
    func makeUIView(context: Context) -> WKWebView { browser(context.coordinator) }
    func updateUIView(_ view: WKWebView, context: Context) {}
}
#else
extension ConsoleBrowser: NSViewRepresentable {
    func makeNSView(context: Context) -> WKWebView { browser(context.coordinator) }
    static func dismantleNSView(_ view: WKWebView, coordinator: Delegate) {
        view.navigationDelegate = nil
        view.stopLoading()
        view.loadHTMLString("",baseURL:nil)
    }
    func updateNSView(_ view: WKWebView, context: Context) {}
}
#endif
