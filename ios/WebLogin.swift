import SwiftUI
import WebKit

extension Login: Identifiable {
    var id: String { webID?.uuidString ?? url.absoluteString }
}

@MainActor func webClient(_ login: Login, _ store: WKWebsiteDataStore) -> Client {
    Client(login, cookieSource: { await store.httpCookieStore.allCookies() })
}

@MainActor func discardStore(_ id: UUID) {
    let store = WKWebsiteDataStore(forIdentifier: id)
    store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast) {}
}

struct WebLogin: View {
    let login: Login
    let complete: (Client, WKWebsiteDataStore, [VM]) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var loading = true
    @State private var checking = false
    @State private var issue: String?
    @State private var accepted = false
    @State private var active = true
    @State private var attempt = 0

    var body: some View {
        let store = WKWebsiteDataStore(forIdentifier: login.webID!)
        VStack(spacing: 10) {
            HStack {
                Button("Cancel") { active = false; dismiss() }
                Spacer()
                Label(login.url.host ?? "",systemImage:"lock").lineLimit(1)
                Spacer()
                Button("Retry",systemImage:"arrow.clockwise") {
                    issue = nil
                    loading = true
                    attempt += 1
                }.disabled(checking)
            }.padding(.horizontal).padding(.top)
            if let issue { Text(issue).foregroundStyle(.red).padding(.horizontal) }
            ConsoleBrowser(url:login.url, cookies:store, issue:$issue, loading:$loading) {
                Task { await check(store) }
            }.id(attempt).overlay {
                if loading || checking { ProgressView().padding().background(.regularMaterial,in:Circle()) }
            }
        }
        #if os(macOS)
        .frame(minWidth:600,minHeight:580)
        #endif
        .onDisappear {
            active = false
            if !accepted, let id = login.webID { discardStore(id) }
        }
    }

    @MainActor private func check(_ store: WKWebsiteDataStore) async {
        guard active, !checking, !accepted else { return }
        checking = true
        defer { checking = false }
        let api = webClient(login,store)
        do {
            let list = try await api.inventory()
            guard active else { return }
            try complete(api,store,list)
            accepted = true
        } catch is SessionExpired {
            // Anonymous pages and intermediate MFA steps have no authorized inventory.
        } catch { issue = error.localizedDescription }
    }
}
