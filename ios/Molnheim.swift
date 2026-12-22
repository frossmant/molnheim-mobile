import SwiftUI
import Security
import WebKit

enum Vault {
    static let query: [String:Any] = [
        kSecClass as String:kSecClassGenericPassword,
        kSecAttrService as String:"local.kvmdeck.client",
        kSecAttrAccount as String:"active"
    ]
    static func read() throws -> Login? {
        var item: CFTypeRef?
        let result = SecItemCopyMatching(query.merging([kSecReturnData as String:true]) { $1 } as CFDictionary, &item)
        if result == errSecItemNotFound { return nil }
        guard result == errSecSuccess, let data = item as? Data else { throw Failure("Unlock your device to access Keychain.") }
        return try JSONDecoder().decode(Login.self, from: data)
    }
    static func save(_ login: Login) throws {
        var record = query
        record[kSecValueData as String] = try JSONEncoder().encode(login)
        record[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        guard SecItemAdd(record as CFDictionary,nil) == errSecSuccess else { throw Failure("Could not save credentials to Keychain.") }
    }
    static func clear() throws {
        let result = SecItemDelete(query as CFDictionary)
        guard result == errSecSuccess || result == errSecItemNotFound else { throw Failure("Could not remove credentials.") }
    }
}

func resource<T: Decodable>(_ name: String) throws -> T {
    guard let url = Bundle.main.url(forResource:name, withExtension:"json") else { throw Failure("Missing resource " + name) }
    return try JSONDecoder().decode(T.self, from: Data(contentsOf:url))
}

@main
struct Molnheim: App {
    var body: some Scene {
        #if os(macOS)
        Window("Molnheim", id: "main") {
            Home().tint(.indigo).frame(minWidth: 850, minHeight: 610)
        }.defaultSize(width: 1140, height: 760)
        #else
        WindowGroup { Home().tint(.indigo) }
        #endif
    }
}

struct Home: View {
    @State private var cookies = WKWebsiteDataStore.nonPersistent()
    @State private var manual = false
    @State private var signingIn: Login?
    @State private var address = ""
    @State private var token = ""
    @State private var client: Client?
    @State private var hostList = [Compute]()
    @State private var machines = [VM]()
    @State private var search = ""
    @State private var busy = false
    @State private var errorText: String?
    @State private var restored = false

    var filtered: [VM] {
        machines.filter { vm in
            search.isEmpty || ([vm.name] + (vm.tags ?? [])).contains { $0.localizedCaseInsensitiveContains(search) }
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func disconnect(_ api: Client) {
        do {
            if api.login != nil { try Vault.clear() }
            #if os(macOS)
            ConsoleWindows.shared.closeAll()
            #endif
            if let id = api.login?.webID { discardStore(id) }
            cookies = .nonPersistent()
            client = nil
            search = ""
            hostList = []
            machines = []
            errorText = nil
        } catch { errorText = error.localizedDescription }
    }

    var body: some View {
        Group {
            #if os(macOS)
            if let client {
                Desktop(api: client, cookies: cookies, machines: machines, issue: errorText,
                        reload: { await refresh(client) }, disconnect: { disconnect(client) })
            } else { connect.frame(maxWidth: 520) }
            #else
            NavigationStack {
            Group {
                if let client { inventory(client) } else { connect }
            }
            }
            #endif
        }
        .overlay { if busy { ProgressView().padding().background(.regularMaterial,in: Circle()) } }
        .task {
            guard !restored else { return }
            restored = true
            #if DEBUG
            if CommandLine.arguments.contains("--demo") { await open(demo: true); return }
            #endif
            do {
                if let saved = try Vault.read() {
                    address = saved.url.absoluteString
                    if let id = saved.webID {
                        busy = true
                        defer { busy = false }
                        let store = WKWebsiteDataStore(forIdentifier: id)
                        cookies = store
                        let api = webClient(saved, store)
                        do {
                            machines = try await api.inventory()
                            client = api
                        } catch is SessionExpired {
                            try Vault.clear()
                            discardStore(id)
                            cookies = .nonPersistent()
                            errorText = "Your session expired. Sign in again."
                        } catch {
                            client = api
                            errorText = error.localizedDescription
                        }
                        return
                    }
                    manual = true
                    let api = Client(saved)
                    client = api
                    await refresh(api)
                }
            } catch { errorText = error.localizedDescription }
        }
    }

    var connect: some View {
        Form {
            Section {
                VStack(spacing:12) {
                    Image(systemName:"square.3.layers.3d").font(.system(size:56,weight:.medium)).foregroundStyle(.indigo)
                    Text("Molnheim").font(.largeTitle.bold())
                    Text("Manage your WebVirtCloud machines").foregroundStyle(.secondary).font(.subheadline)
                }.frame(maxWidth:.infinity).padding(.vertical,24)
            }.listRowBackground(Color.clear)
            Section {
                TextField("https://cloud.example.com",text:$address)
                    #if os(iOS)
                    .keyboardType(.URL).textContentType(.URL)
                    #endif
                Picker("Sign in with", selection:$manual) {
                    Text("Web login").tag(false)
                    Text("API token").tag(true)
                }.pickerStyle(.segmented)
                if manual { SecureField("API token",text:$token) }
            } header: { Text("WebVirtCloud server") } footer: {
                Text(manual ? "Create a token in Profile → API Tokens. Console access requires a separate web login." : "Use the site URL without /api/v1/. Sign in on your server’s page once for machines and consoles. Your server controls session expiry.")
            }
            #if os(iOS)
            .textInputAutocapitalization(.never).autocorrectionDisabled()
            #endif
            if let errorText { Text(errorText).foregroundStyle(.red) }
            Section {
                Button {
                    if manual { Task { await open(demo:false) } }
                    else {
                        do { signingIn = try Login.web(address) }
                        catch { errorText = error.localizedDescription }
                    }
                } label: {
                    Text(manual ? "Connect" : "Sign in with WebVirtCloud").bold().frame(maxWidth:.infinity).padding(.vertical,6)
                }.buttonStyle(.borderedProminent).disabled(address.isEmpty || (manual && token.isEmpty))
                Button("Explore offline demo") { Task { await open(demo:true) } }.frame(maxWidth:.infinity)
            }.listRowBackground(Color.clear)
        }.formStyle(.grouped).disabled(busy)
        .sheet(item:$signingIn) { login in
            WebLogin(login:login) { api, store, list in
                try Vault.save(login)
                cookies = store
                machines = list
                token = ""
                errorText = nil
                signingIn = nil
                client = api
            }
        }
    }

    func open(demo: Bool) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let login = demo ? nil : try Login(address,token)
            let api = Client(login,sample: demo ? try resource("instances") : [])
            let list = try await api.inventory()
            if let login { try Vault.save(login) }
            token = ""
            machines = list
            errorText = nil
            client = api
        } catch { errorText = error.localizedDescription }
    }

    func refresh(_ api: Client) async {
        do {
            let list = try await api.inventory()
            guard client === api else { return }
            machines = list
            errorText = nil
        } catch { if client === api { errorText = error.localizedDescription } }
    }

    func inventory(_ api: Client) -> some View {
        List {
            Section {
                Label(api.login?.url.host ?? "Offline demo",systemImage:api.login == nil ? "cube" : "lock.shield")
                    .font(.headline).foregroundStyle(.indigo)
                HStack {
                    Text("\(machines.count) machines")
                    Spacer()
                    Text("\(Set(machines.map(\.compute)).count) hosts")
                }.foregroundStyle(.secondary)
            }
            if let errorText { Text(errorText).foregroundStyle(.red) }
            if filtered.isEmpty {
                ContentUnavailableView(search.isEmpty ? "No machines" : "No matches",systemImage:"desktopcomputer")
            }
            ForEach(Set(filtered.map(\.compute)).sorted(),id:\.self) { host in
                let title = hostList.first { $0.id == host }?.display ?? "Compute \(host)"
                Section(title) {
                    ForEach(filtered.filter { $0.compute == host }) { vm in
                        NavigationLink { Machine(api:api,vm:vm,cookies:cookies,hostTitle:title) } label: {
                            HStack(spacing:12) {
                                Image(systemName:vm.is_template == true ? "square.stack" : "desktopcomputer")
                                    .foregroundStyle(.indigo).frame(width:40,height:40).background(.indigo.opacity(0.1),in:RoundedRectangle(cornerRadius:10))
                                VStack(alignment:.leading,spacing:4) {
                                    Text(vm.name).font(.headline)
                                    Text(vm.is_template == true ? "Template" : vm.tags?.joined(separator:" · ").nonEmpty ?? "Virtual machine")
                                        .font(.subheadline).foregroundStyle(.secondary)
                                }
                            }.padding(.vertical,4)
                        }
                    }
                }
            }
        }.navigationTitle("Machines").searchable(text:$search,prompt:"Name or tag")
        .task(id:ObjectIdentifier(api)) { hostList = (try? await api.hosts()) ?? [] }
        .refreshable { await refresh(api) }
        .toolbar {
            Menu {
                Button("Refresh",systemImage:"arrow.clockwise") { Task { await refresh(api) } }
                Button(api.login == nil ? "Exit demo" : "Sign out",systemImage:"rectangle.portrait.and.arrow.right",role:.destructive) {
                    disconnect(api)
                }
            } label: { Image(systemName:"ellipsis.circle") }
        }
    }
}

extension String { var nonEmpty: String? { isEmpty ? nil : self } }
