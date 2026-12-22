# Molnheim

[Molnheim](https://github.com/frossmant/molnheim) is a native iOS and macOS client for managing KVM virtual machines through WebVirtCloud.

Open Molnheim.xcodeproj in Xcode and run the Molnheim scheme on an iPhone simulator (iOS 17+). For macOS 14+, select MolnheimMac and My Mac. Choose **Explore offline demo** for a disposable five-machine lab. For a physical device select your development team and a unique bundle ID. The project is checked in. Run `xcodegen generate` after adding source files or changing project.yml.

## Connect

Use the canonical HTTPS site address, including any deployment subpath. The certificate must be trusted by your device.

**Web login** is the default. Sign in on the server’s own page. When the inventory request succeeds the app uses that WebKit session for both the REST API and embedded console. It never saves your password or creates a token. WebKit stores cookies in a separate profile. The Keychain remembers the server and profile identifier. Only persistent cookies can survive a restart, subject to server expiry. Sign out locally to discard that profile. This does not revoke a remote session. If the session expires while connected, sign out and reconnect. Same-origin login and standard Django sessionid and csrftoken cookies are required. External identity-provider redirects are unsupported.

**API token** is an alternative. Create a token under **Profile → API Tokens** and paste just its value. Use a least-privilege account. The server enforces power permissions. The app remembers one server and token in Keychain. Sign out via the inventory menu to remove the local record. Revoke the token separately on the server.

Pull down to refresh. Inventory is grouped by compute ID. Search matches names and tags locally. Opening a machine fetches current details. A power command can affect real workloads. Check the confirmation, server messages and refreshed state. Shutdown may take longer than the single automatic refresh. If a request times out, refresh before deciding whether to repeat it.

## Client contract and Android plan

Follow the [WebVirtCloud API](https://github.com/retspen/webvirtcloud/blob/master/doc/api.md) and check the deployed server's /api/schema/ when upgrading.

| Screen | Request relative to api/v1/ | Result |
| --- | --- | --- |
| Machines | GET instances/ | Array of summaries, status may be absent |
| Machine | GET computes/{compute}/instances/{id}/ | Detail with numeric libvirt state |
| Confirm power action | POST computes/{compute}/instances/{id}/{action}/ with {} | status and optional messages, then GET detail |

Token-mode API requests use Authorization with Token followed by a space and the raw key. Reject redirects. Never automatically repeat a power request. Treat unknown states and templates as read-only. Distinguish an unavailable host from an off VM.

Shared/actions.json defines action IDs, visible states, English labels and simulated outcomes. Shared/instances.json contains synthetic extended records for offline use. Reuse both as Android assets. Map IDs to Material icons on Android (the icon field is for SF Symbols). Keep the same host groups, name/tag search, detail hierarchy, text state labels, confirmation and destructive styling. Use Compose navigation, Material 3 dynamic colors, Keystore-backed encrypted storage and an independent Kotlin HTTP adapter. Swift code is iOS-specific. Core/Client.swift isolates transport and models from SwiftUI.

Future provisioning, migration and deletion should use a separate job flow. Persist one submission_key per intent across retries and track 202 responses through operations/.

## Remote console

On a running VM with a valid UUID, select **Open Console**. The app opens the server’s own console page at `console/{compute}/{uuid}/` in WebKit. WebVirtCloud selects the graphical or serial client. Web login shares the active session. In token mode use the same WebVirtCloud account for the separate web login. The token-mode console cookie store lasts until app sign-out or process exit. Close dismisses the viewer. Reconnect reloads the original console URL.

Navigation stays on the configured HTTPS origin. External identity-provider redirects are unsupported. Configure WebVirtCloud and its reverse proxy to serve console WebSockets over WSS through the same endpoint. The web page controls socket destinations. Verify both console types from a network without access to the hypervisors, including keyboard input and reconnect. Demo mode has no live console.

## Local checks on macOS

```sh
mkdir -p .build
swiftc Core/Client.swift Tests/Checks.swift -o .build/checks && .build/checks
```

These checks use synthetic data. Before production use verify login, restricted permissions, an unreachable host and all six power actions with a disposable guest on the target server.

## Desktop inventory and future ports

Expand a host in the Mac sidebar to open a guest summary. Select All machines, Templates or a host for configured resources and related VMs. The bars compare configured resources assigned to running guests to those of all loaded guests, excluding templates. They do not measure host utilization. Virtual machines shows the sortable table. Double-click a row to return to its summary. Search spans the inventory.

Recent tasks displays the first page of server operations, refreshed with the task pane button or inventory refresh. VM alerts summarizes failed detail lookups, state reasons and crashed guests across the inventory. Collapse the pane for more space. Command-R refreshes the inventory. Details load sequentially in the background, with a separate request for the selection. Counts reflect the visible records with known states at the last refresh. Templates are excluded from power totals. A failed detail read is unavailable, never off.

For Windows and Linux, a candidate is Compose Multiplatform Desktop with Kotlin transport and models shared with Android. Keep the desktop sidebar, numeric sorting, selection by VM ID and persistent inspector across both platforms. Keep the phone's stack navigation. Reuse Shared/instances.json for fixture data, Shared/states.json for state mappings and Shared/actions.json for action availability. Tests/Checks.swift checks parity with Swift. Use platform icons keyed by action ID.

Keep credentials behind a platform adapter (Windows Credential Manager or Linux Secret Service). If secure storage is unavailable, offer a memory-only session. Test embedded console support independently on each platform. A system browser opening the canonical HTTPS console URL is a possible fallback with its own session lifetime. Never append an API token or connect directly to a hypervisor.

Port acceptance checks with the bundled demo
- All machines shows five rows across two hosts, including one template.
- Compute 2 shows three rows. Selecting forge-runner offers resume and force off.
- Sorting by memory uses MiB. The database VM has the highest allocation.
- Switching selections during a slow request must keep each response attached to its original VM.

## Optional read-only live check on macOS

Run from the repository root in an interactive terminal. The test fetches inventory and details once per VM, prints aggregate states and prompts for the token without echoing it.

```sh
mkdir -p .build
swiftc Core/Client.swift Tests/Live.swift -o .build/live
.build/live https://your-server.example
```

## Console windows and scaling

On macOS open consoles from the inspector. Each VM gets its own resizable window with standard full-screen controls. Opening the same VM again raises its window. Closing a viewer leaves the VM running. Signing out closes all console windows. iOS presents one full-screen viewer.

For recognized WebVirtCloud VNC pages, Fit starts enabled and scales the framebuffer locally. Toggle Fit for actual size. Display includes guest resize, clipping, view-only mode, cursor, compression and quality. Keys and Clipboard use the server’s existing actions. On narrow screens scroll the toolbar horizontally. Serial, login and unrecognized layouts keep server controls.

Run the macOS window and WebKit fixture tests from the project directory in a graphical login session.

```sh
swiftc ios/Console*.swift Core/Client.swift Tests/ConsoleChecks.swift -o .build/console-checks && .build/console-checks
```

## Host and VM workspaces

Select a server for its physical overview, statistics, hardware or guest table. Host names come from computes/ and fall back to the configured name for IP addresses, or a compute ID if the account lacks access. Physical fields use the English labels on the Mac-accessible WebVirtCloud overview page and can be unavailable with other versions or locales.

Select a VM for summary, statistics, hardware, network, snapshots or an interactive console. Clicking the summary thumbnail opens an independent window. The preview fetches a PNG every five seconds while displayed via instances/{id}/screen/. Servers without a screenshot endpoint show an Open console button. Web login is required for thumbnails and live metrics. Host pages also require administrator permissions.

Statistics collect up to 60 samples while the view is open. VM CPU is a share of host CPU. VM memory is resident memory, distinct from guest-reported application usage. No historical metrics are stored.
