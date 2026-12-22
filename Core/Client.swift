import Foundation

struct VM: Codable, Identifiable {
    let id, compute: Int
    let name: String
    let tags: [String]?
    let uuid, arch: String?
    let is_template, protected: Bool?
    let memory, vcpu: Int?
    let machine, console_type, description: String?
    let guest_agent_ready: Bool?
    let autostart: Autostart?
    struct Autostart: Codable {
        let enabled: Bool?
        init(from decoder: Decoder) throws {
            let value = try decoder.singleValueContainer()
            if let flag = try? value.decode(Bool.self) {
                enabled = flag
            } else {
                switch try? value.decode(Int.self) {
                case 0: enabled = false
                case 1: enabled = true
                default: enabled = nil
                }
            }
        }
        func encode(to encoder: Encoder) throws {
            var value = encoder.singleValueContainer()
            try value.encode(enabled)
        }
    }
    struct Device: Codable {
        let dev, mac, model, name, bus: String?
        let capacity: Int?
        let ipv4: String?
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy:CodingKeys.self)
            func value(_ k:CodingKeys) -> String? { try? c.decode(String.self,forKey:k) }
            dev = value(.dev)
            mac = value(.mac)
            model = value(.model)
            bus = value(.bus)
            name = value(.name)
            capacity = try? c.decode(Int.self,forKey:.capacity)
            ipv4 = value(.ipv4) ?? (try? c.decode([String].self,forKey:.ipv4))?.joined(separator:", ")
        }
    }
    let disks, networks, snapshots: [Device]?
    var status: Int?
    struct Reason: Codable { let text: String }
    let state_reason: Reason?
    var path: String { "computes/\(compute)/instances/\(id)/" }
    var state: String {
        [1:"Running",2:"Blocked",3:"Paused",4:"Shutting down",5:"Off",6:"Crashed",7:"Suspended"][status ?? 0] ?? "Unknown"
    }
    func permits(_ action: Power) -> Bool {
        is_template != true && action.states.contains(status ?? 0)
    }
}

struct Power: Decodable, Identifiable {
    let id, title, icon: String
    let states: [Int]
    let demoState: Int
}

struct Failure: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

struct Login: Codable {
    let url: URL
    let token: String
    var webID: UUID?
    static func web(_ address: String) throws -> Login {
        try Login(address, "", webID: UUID())
    }
    init(_ address: String, _ key: String, webID: UUID? = nil) throws {
        self.webID = webID
        guard let url = URL(string: address.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme?.lowercased() == "https", !(url.host ?? "").isEmpty,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil else {
            throw Failure("Enter the HTTPS site address without credentials or query parameters.")
        }
        token = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard webID != nil || !token.isEmpty, token.allSatisfy({ $0.isASCII && !$0.isWhitespace && !$0.isNewline }) else {
            throw Failure("Paste the API token without the Token prefix.")
        }
        self.url = url
    }
    func request(_ path: String, post: Bool = false) -> URLRequest {
        var request = URLRequest(url: url.appendingPathComponent("api/v1/" + path))
        request.httpShouldHandleCookies = false
        if webID == nil { request.setValue("Token " + token, forHTTPHeaderField: "Authorization") }
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if post {
            request.httpMethod = "POST"
            request.httpBody = Data("{}".utf8)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return request
    }
}

final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

actor Client {
    static let session = URLSession(configuration: .ephemeral, delegate: NoRedirect(), delegateQueue: nil)
    let login: Login?
    typealias CookieSource = @MainActor () async -> [HTTPCookie]
    private let cookieSource: CookieSource?
    private var sample: [VM]
    init(_ login: Login?, sample: [VM] = [], cookieSource: CookieSource? = nil) {
        self.cookieSource = cookieSource
        self.login = login
        self.sample = sample
    }
    static func decode<T: Decodable>(_ type: T.Type, _ data: Data, _ code: Int) throws -> T {
        guard (200...299).contains(code) else {
            let error = try? JSONSerialization.jsonObject(with: data) as? [String:Any]
            let message = error?["detail"] as? String ?? (code == 401 ? "Check your API token." : "Check the server address and account permissions.")
            throw Failure("HTTP \(code) · \(message)")
        }
        return try JSONDecoder().decode(type, from: data)
    }
    private func send<T: Decodable>(_ login: Login, _ path: String, post: Bool = false) async throws -> T {
        var request = login.request(path, post: post)
        if login.webID != nil {
            let cookies = await cookieSource?() ?? []
            try request.applyWebSession(cookies, site: login.url)
        }
        let (data, response) = try await Self.session.data(for: request)
        if login.webID != nil, (response as? HTTPURLResponse)?.statusCode == 401 {
            throw SessionExpired()
        }
        return try Self.decode(T.self, data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }
    func inventory() async throws -> [VM] {
        guard let login else { return sample }
        return try await send(login, "instances/")
    }
    func detail(_ vm: VM) async throws -> VM {
        guard let login else { return sample.first { $0.id == vm.id } ?? vm }
        let current: VM = try await send(login, vm.path)
        guard current.id == vm.id, current.compute == vm.compute, current.uuid == vm.uuid else {
            throw Failure("Machine identity changed. Refresh the inventory.")
        }
        return current
    }
    func perform(_ action: Power, on vm: VM) async throws -> String {
        guard vm.permits(action) else { throw Failure("Action unavailable.") }
        guard let login else {
            if let index = sample.firstIndex(where: { $0.id == vm.id }) { sample[index].status = action.demoState }
            return "Simulated · " + action.title
        }
        struct Reply: Decodable { let status: String; let messages: [String]? }
        let reply: Reply = try await send(login, vm.path + action.id + "/", post: true)
        return ([reply.status] + (reply.messages ?? [])).joined(separator: "\n")
    }
}

extension Login {
    func consoleURL(_ machine: VM) -> URL? {
        guard let uuid = machine.uuid, UUID(uuidString: uuid) != nil else { return nil }
        return url.appendingPathComponent("console/\(machine.compute)/\(uuid)/")
    }
}

extension URL {
    func sameServer(as other: URL) -> Bool {
        scheme?.lowercased() == "https" && other.scheme?.lowercased() == "https"
            && host?.lowercased() == other.host?.lowercased()
            && (port ?? 443) == (other.port ?? 443)
            && user == nil && password == nil
    }
}

struct SessionExpired: LocalizedError {
    var errorDescription: String? { "Web session expired. Sign out and sign in again." }
}

extension URLRequest {
    mutating func applyWebSession(_ cookies: [HTTPCookie], site: URL) throws {
        guard let url, url.sameServer(as: site), let host = site.host?.lowercased() else { throw SessionExpired() }
        let valid = cookies.filter { cookie in
            let domain = cookie.domain.lowercased()
            let path = cookie.path.hasSuffix("/") ? cookie.path : cookie.path + "/"
            return (domain == host || domain == "." + host) &&
                (url.path == cookie.path || url.path.hasPrefix(path)) &&
                (cookie.expiresDate.map { $0 > Date() } ?? true) &&
                ["sessionid","csrftoken"].contains(cookie.name) && !cookie.value.isEmpty
        }
        guard valid.contains(where: { $0.name == "sessionid" }) else { throw SessionExpired() }
        setValue(HTTPCookie.requestHeaderFields(with:valid)["Cookie"], forHTTPHeaderField:"Cookie")
        if httpMethod == "POST" {
            guard let csrf = valid.first(where: { $0.name == "csrftoken" }) else {
                throw Failure("Missing CSRF cookie. Sign out and sign in again before sending a command.")
            }
            setValue(csrf.value, forHTTPHeaderField:"X-CSRFToken")
            setValue(site.absoluteString, forHTTPHeaderField:"Referer")
        }
    }
}

struct ServerJob: Decodable, Identifiable {
    let id, label, state: String
    let resource_label, username, phase, error, created_at: String?
    let progress_done, progress_total: Int?
    struct Page: Decodable { let results: [ServerJob] }
}

extension Client {
    func recentJobs() async throws -> [ServerJob] {
        guard let login else { return [] }
        let page: ServerJob.Page = try await send(login, "operations/")
        return page.results
    }
}

struct Compute: Decodable, Identifiable {
    let id: Int
    let name, hostname: String
    var display: String {
        if hostname.isEmpty || hostname.contains(":") || hostname.allSatisfy({ $0.isNumber || $0 == "." }) || hostname == "localhost" { return name }
        return hostname
    }
}

struct Reading: Decodable, Identifiable {
    var id = Date()
    struct RAM: Decodable { let used, usage, total: Double? }
    struct Rate: Decodable { let dev, mac: String?; let data: [Double?] }
    let cpudata: Double?
    let memdata: RAM?
    let blkdata, netdata: [Rate]?
    let cpu_sample, sample: String?
    enum CodingKeys: String, CodingKey { case cpudata, memdata, blkdata, netdata, cpu_sample, sample }
    var bytes: Double? { memdata?.usage ?? memdata?.used.map { $0 * 1024 } }
    var percent: Double? {
        guard let total = memdata?.total, total > 0, let used = memdata?.usage ?? memdata?.used else { return nil }
        return 100 * used / total
    }
}

extension Client {
    func hosts() async throws -> [Compute] {
        guard let login else { return [1,2].map { Compute(id:$0,name:"Lab \($0)",hostname:"kvm-0\($0).lab") } }
        return try await send(login,"computes/")
    }

    private func webData(_ path: String, sample: URLQueryItem? = nil) async throws -> Data {
        guard let login, login.webID != nil else { throw Failure("Use Web login to access server statistics and hardware.") }
        var url = login.url.appendingPathComponent(path)
        if let sample { url.append(queryItems:[sample]) }
        var request = URLRequest(url:url,cachePolicy:.reloadIgnoringLocalCacheData)
        request.httpShouldHandleCookies = false
        try request.applyWebSession(await cookieSource?() ?? [],site:login.url)
        let (data,response) = try await Self.session.data(for:request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw Failure("WebVirtCloud denied the request. Check the web session and host administrator permissions.")
        }
        return data
    }

    func reading(_ id:Int, guest:Bool, previous:Reading?) async throws -> Reading {
        let path = guest ? "instances/\(id)/stats/" : "computes/\(id)/statistics"
        let token = guest ? previous?.sample : previous?.cpu_sample
        let query = token.map { URLQueryItem(name:guest ? "sample" : "cpu_sample",value:$0) }
        return try JSONDecoder().decode(Reading.self,from:await webData(path,sample:query))
    }

    #if os(macOS)
    func screen(_ id:Int) async throws -> Data {
        let data = try await webData("instances/\(id)/screen/")
        guard data.starts(with:[137,80,78,71,13,10,26,10]) else { throw Failure("Preview unavailable") }
        return data
    }

    func hardware(_ host:Int) async throws -> [String:String] {
        let data = try await webData("computes/\(host)/")
        return try Self.hardwareFields(data)
    }

    static func hardwareFields(_ data:Data) throws -> [String:String] {
        let page = try XMLDocument(data:data,options:[.documentTidyHTML,.nodeLoadExternalEntitiesNever])
        var fields = [String:String]()
        for row in try page.nodes(forXPath:"//li[span[contains(@class,'text-body-secondary')]]") {
            let cells = try row.nodes(forXPath:"./span").compactMap { $0.stringValue?.trimmingCharacters(in:.whitespacesAndNewlines) }
            if cells.count == 2 { fields[cells[0]] = cells[1] }
        }
        return fields
    }
    #endif
}
