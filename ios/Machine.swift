import SwiftUI
import WebKit

struct Machine: View {
    let api: Client
    let vm: VM
    let cookies: WKWebsiteDataStore
    var hostTitle: String? = nil
    var update: (VM) -> Void = { _ in }
    @State private var console: ConsoleTarget?
    @State private var current: VM?
    @State private var actions = [Power]()
    @State private var pending: Power?
    @State private var busy = false
    @State private var issue: String?
    @State private var receipt: String?

    var body: some View {
        Group {
        #if os(macOS)
        inspector
        #else
        List {
            if api.login == nil { Label("Offline demo",systemImage:"cube").foregroundStyle(.indigo) }
            if let receipt { Text(receipt).font(.callout) }
            if let issue { Text(issue).foregroundStyle(.red) }
            if busy { ProgressView("Checking machine…") }
            if let machine = current {
                Section {
                    LabeledContent("Power") {
                        Label(machine.state, systemImage:"circle.fill")
                            .foregroundStyle(machine.status == 1 ? Color.green : .secondary)
                    }
                    if let reason = machine.state_reason { Text(reason.text).foregroundStyle(.orange) }
                    LabeledContent("Host",value:hostTitle ?? "Compute \(machine.compute)")
                    if let cpu = machine.vcpu { LabeledContent("vCPUs",value:String(cpu)) }
                    if let ram = machine.memory { LabeledContent("Memory",value:"\(ram) MiB") }
                    if let arch = machine.arch { LabeledContent("Architecture",value:arch) }
                }
                if machine.is_template != true, [1,2,3].contains(machine.status ?? 0) {
                    Section {
                        Button("Open Console", systemImage: "terminal") {
                            if let url = api.login?.consoleURL(machine) {
                                console = ConsoleTarget(url: url, name: machine.name)
                            }
                        }.buttonStyle(.borderedProminent)
                        .disabled(busy || api.login?.consoleURL(machine) == nil)
                    } footer: {
                        Text(api.login == nil ? "Console requires a live server." : "Sign in to WebVirtCloud in the console if prompted.")
                    }
                }
                if machine.is_template == true {
                    Label("Template",systemImage:"square.stack")
                } else if !actions.filter(machine.permits).isEmpty {
                    Section("Power controls") {
                        ForEach(actions.filter(machine.permits)) { action in
                            Button(role:action.id == "forceoff" ? .destructive : nil) {
                                pending = action
                            } label: { Label(action.title,systemImage:action.icon) }
                        }
                    }.disabled(busy)
                }
                if let uuid = machine.uuid {
                    Section("UUID") { Text(uuid).font(.footnote.monospaced()).textSelection(.enabled) }
                }
            }
        }
        .navigationTitle(current?.name ?? vm.name)
        .toolbar { Button("Refresh",systemImage:"arrow.clockwise") { Task { await load() } }.disabled(busy) }
        #endif
        }
        #if os(iOS)
        .fullScreenCover(item: $console) { ConsoleView(target: $0, cookies: cookies) }
        #endif
        .task { await load() }
        .refreshable { await load() }
        .confirmationDialog("\(pending?.title ?? "") \(current?.name ?? vm.name)?",isPresented:Binding(
            get:{ pending != nil },set:{ if !$0 { pending = nil } }
        ),titleVisibility:.visible,presenting:pending) { action in
            Button(action.title,role:action.id == "forceoff" ? .destructive : nil) { Task { await load(action) } }
        } message: { action in
            Text(action.id == "forceoff" ? "Power will be cut immediately. Unsaved data may be lost." : "This will change the machine’s power state.")
        }
    }

    #if os(macOS)
    private var inspector: some View {
        let item = current ?? vm
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 12) {
                    Image(systemName: "desktopcomputer").font(.title).foregroundStyle(.blue)
                    VStack(alignment: .leading) {
                        Text(item.is_template == true ? "Template" : "Virtual machine").font(.headline)
                        Text(item.tags?.joined(separator: "  ·  ").nonEmpty ?? hostTitle ?? "Compute \(item.compute)").foregroundStyle(.secondary)
                    }
                    Spacer()
                    if busy { ProgressView().controlSize(.small) }
                    if let current, !actions.filter(current.permits).isEmpty {
                        Menu("Actions") {
                            ForEach(actions.filter(current.permits)) { action in
                                Button(action.title,systemImage:action.icon,role:action.id == "forceoff" ? .destructive : nil) { pending = action }
                            }
                        }.fixedSize().disabled(busy)
                    }
                    Button("Refresh details",systemImage:"arrow.clockwise") { Task { await load() } }
                        .labelStyle(.iconOnly).disabled(busy)
                    Button("Open Console", systemImage: "terminal") {
                        if let url = api.login?.consoleURL(item) { ConsoleWindows.shared.open(ConsoleTarget(url: url, name: item.name), cookies: cookies) }
                    }.buttonStyle(.borderedProminent)
                    .disabled(busy || current == nil || api.login?.consoleURL(item) == nil || item.is_template == true || ![1,2,3].contains(item.status ?? 0))
                    .help(api.login == nil ? "Console requires a live server" : "Open WebVirtCloud console")
                }
                if let issue { Text(issue).foregroundStyle(.red) }
                if let receipt { Text(receipt).foregroundStyle(.secondary) }
                if let reason = item.state_reason { Text(reason.text).foregroundStyle(.orange) }
                HStack(spacing:18) {
                    GuestConsole(api:api,vm:item,cookies:cookies,preview:true)
                    VStack(alignment:.leading,spacing:9) {
                        StateLabel(vm:item)
                        Text(hostTitle ?? item.hostLabel).font(.headline).textSelection(.enabled)
                        Text(item.cpuLabel + " · " + item.ramLabel)
                        Text(item.arch ?? "—").foregroundStyle(.secondary)
                    }.frame(maxWidth:.infinity,alignment:.leading)
                    if item.status == 1 { Performance(api:api,id:item.id,guest:true,compact:true).frame(maxWidth:280) }
                }
                Divider()
                HStack {

                    if let current {
                        ForEach(actions.filter(current.permits)) { action in
                            Button { pending = action } label: { Label(action.title, systemImage: action.icon) }
                                .foregroundStyle(action.id == "forceoff" ? Color.red : .primary)
                        }
                    }
                }.disabled(busy)
                HStack(alignment:.top) {
                    Devices(vm:item,page:"Hardware",compact:true)
                    Devices(vm:item,page:"Network",compact:true)
                }
                if let note = item.description?.nonEmpty { GroupBox("Notes") { Text(note).frame(maxWidth:.infinity,alignment:.leading) } }
                if let uuid = item.uuid { Text("UUID  " + uuid).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled) }
            }.padding(20).frame(maxWidth:.infinity,alignment:.leading)
        }
    }

    #endif

    func load(_ action: Power? = nil) async {
        guard !busy else { return }
        busy = true
        issue = nil
        receipt = nil
        defer { busy = false }
        do {
            actions = try resource("actions")
            if let action, let current {
                receipt = try await api.perform(action,on:current)
                try await Task.sleep(for:.seconds(1))
            }
            let detail = try await api.detail(vm)
            current = detail
            update(detail)
        } catch {
            current = nil
            issue = error.localizedDescription + " Refresh to check the latest state."
        }
    }
}
