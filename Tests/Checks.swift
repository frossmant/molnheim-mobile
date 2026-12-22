import Foundation

@main
struct Checks {
    static func main() async throws {
        assert((try? Login("http://server","key")) == nil)
        assert((try? Login("https://server","key\ninjection")) == nil)
        let login = try Login("https://server/cloud/","wvc_test")
        let list = login.request("instances/")
        assert(list.url?.absoluteString == "https://server/cloud/api/v1/instances/")
        assert(list.value(forHTTPHeaderField:"Authorization") == "Token wvc_test")
        let web = try Login.web("https://server/cloud/")
        let restored = try JSONDecoder().decode(Login.self,from: JSONEncoder().encode(web))
        assert(restored.webID == web.webID && restored.webID != nil)
        func cookie(_ name: String, domain: String = "server", path: String = "/", expiry: Date = .distantFuture) -> HTTPCookie {
            HTTPCookie(properties:[.name:name,.value:"example",.domain:domain,.path:path,.expires:expiry,.secure:"TRUE"])!
        }
        let sid = cookie("sessionid")
        let csrf = cookie("csrftoken")
        var read = web.request("instances/")
        assert(read.value(forHTTPHeaderField:"Authorization") == nil)
        for invalid in [cookie("sessionid",domain:"other"),cookie("sessionid",path:"/other"),cookie("sessionid",expiry:.distantPast)] {
            assert((try? read.applyWebSession([invalid],site:web.url)) == nil)
        }
        try read.applyWebSession([sid,cookie("unrelated")],site:web.url)
        assert(read.value(forHTTPHeaderField:"Cookie") == "sessionid=example")
        var write = web.request("computes/1/instances/2/poweron/",post:true)
        assert((try? write.applyWebSession([sid],site:web.url)) == nil)
        try write.applyWebSession([sid,csrf],site:web.url)
        assert(write.value(forHTTPHeaderField:"X-CSRFToken") == "example")
        assert(write.value(forHTTPHeaderField:"Referer") == web.url.absoluteString)
        let raw = Data(#"[{"id":42,"compute":8,"name":"test","tags":[]}]"#.utf8)
        let vm = try Client.decode([VM].self,raw,200)[0]
        assert(vm.status == nil)
        let post = login.request(vm.path+"poweron/",post:true)
        assert(post.httpMethod == "POST")
        assert(post.url?.absoluteString == "https://server/cloud/api/v1/computes/8/instances/42/poweron/")
        do {
            _ = try Client.decode(VM.self,Data(#"{"detail":"Host offline"}"#.utf8),503)
            fatalError()
        } catch { assert(error.localizedDescription.contains("Host offline")) }
        let decoder = JSONDecoder()
        let machines = try decoder.decode([VM].self,from:Data(contentsOf:URL(fileURLWithPath:"Shared/instances.json")))
        let actions = try decoder.decode([Power].self,from:Data(contentsOf:URL(fileURLWithPath:"Shared/actions.json")))
        let console = login.consoleURL(machines[0])!
        assert(console.absoluteString == "https://server/cloud/console/1/64f77e32-22b0-4b79-8174-27c79e94ea7c/")
        assert(login.consoleURL(vm) == nil)
        assert(URL(string:"https://server:443/login/")!.sameServer(as:console))
        for address in ["http://server/", "https://server:8443/", "https://server.example/", "https://user@server/"] {
            assert(!URL(string:address)!.sameServer(as:console))
        }
        let states = try decoder.decode([String:String].self,from:Data(contentsOf:URL(fileURLWithPath:"Shared/states.json")))
        for (code, label) in states {
            var item = vm
            item.status = Int(code)
            assert(item.state == label)
        }
        assert(actions.count == 6)
        for action in actions {
            assert(!machines.last!.permits(action))
            let api = Client(nil,sample:machines)
            let target = machines.first(where: { $0.permits(action) })!
            _ = try await api.perform(action,on:target)
            let result = try await api.detail(target)
            assert(result.status == action.demoState)
        }
        let page = Data(#"{"count":1,"next":null,"results":[{"id":"job-1","label":"Migrate","state":"running","progress_done":1,"progress_total":2}]}"#.utf8)
        let jobs = try Client.decode(ServerJob.Page.self,page,200)
        assert(jobs.results.first?.state == "running")
        let hostUsage = try decoder.decode(Reading.self,from:Data(#"{"cpudata":10,"memdata":{"usage":1024,"total":4096}}"#.utf8))
        let vmUsage = try decoder.decode(Reading.self,from:Data(#"{"memdata":{"used":1,"total":2},"netdata":[{"mac":"00","data":[null,0]}]}"#.utf8))
        assert(hostUsage.percent == 25 && vmUsage.percent == 50 && hostUsage.bytes == vmUsage.bytes)
        let fields = try Client.hardwareFields(Data(#"<html><body><ul><li><span class="text-body-secondary">Logical CPUs</span><span><span>16</span></span></li></ul></body></html>"#.utf8))
        assert(fields["Logical CPUs"] == "16")
        assert(Compute(id:1,name:"lab",hostname:"192.0.2.1").display == "lab")
        let flags: [String:Bool?] = ["0":false,"1":true,"true":true,"false":false,"null":nil,"2":nil]
        for (rawFlag,expected) in flags {
            let body = Data(#"{"id":42,"compute":1,"name":"test","status":1,"autostart":\#(rawFlag)}"#.utf8)
            let detail = try decoder.decode(VM.self,from:body)
            assert(detail.autostart?.enabled == expected && detail.status == 1)
        }
        print("Client checks passed")
    }
}
