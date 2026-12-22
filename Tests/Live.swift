import Foundation
import Darwin

// Read-only smoke test. Never save the token or VM records.
@main
struct Live {
    static func main() async {
        do { try await run() } catch { print(error.localizedDescription); exit(1) }
    }
    static func run() async throws {
        guard CommandLine.arguments.count == 2,
              let key = getpass("API token: ") else { throw Failure("Expected one server URL and an interactive token.") }
        let login = try Login(CommandLine.arguments[1],String(cString:key))
        let api = Client(login)
        let inventory = try await api.inventory()
        var counts = [String:Int]()
        for vm in inventory {
            do {
                let detail = try await api.detail(vm)
                counts[detail.state, default:0] += 1
                if login.consoleURL(detail) == nil { print("Invalid console address for ID", vm.id) }
            } catch {
                print("Detail error for ID",vm.id,error.localizedDescription)
            }
        }
        print("Hosts", Set(inventory.map(\.compute)).count, "Total",inventory.count, counts)
    }
}
