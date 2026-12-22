# WebVirtCloud implementation brief for Molnheim

Implement two independently deployable capabilities in the WebVirtCloud repository. All paths below are proposed except those explicitly described as existing. Verify the current branch before editing. Ship server code, migrations, tests, OpenAPI definitions, reverse proxy examples, administrator instructions and a short integration report for the client agent.

## User experience and scope

1. A user enters the WebVirtCloud HTTPS base URL in Molnheim and selects **Sign in with WebVirtCloud**. Their system browser handles username, password and any MFA or SSO. They approve access for the device once. Subsequent launches authenticate automatically until expiry or revocation.
2. **Open Console** on a VM opens the existing graphical or serial web client inside the app. No second login and no connection from the device to a hypervisor. HTTPS and WSS go through the public WebVirtCloud origin, including deployment subpaths.
3. Preserve manually entered API tokens and normal browser sessions. Deliver console support first so existing installations with API tokens can benefit immediately. Keep both new features independently configurable.

## A. Token-authenticated console launch

Inspect webvirtcloud/urls-api.py, instances/api/viewsets.py, instances/utils.py, console/views.py, console/tokens.py, console/novncd, console/socketiod, console templates, static/js/console_* and proxy configuration. Trace both transports end to end. In upstream, the VNC daemon requires a matching Django session in addition to the signed console token. Serial uses a Socket.IO handshake. Returning the current signed token alone will fail for VNC. Preserve existing checks for normal web users.

### Proposed API contract

POST api/v1/computes/{compute_id}/instances/{instance_id}/console-sessions/ with JSON body {} and Accept application/json. Accept existing Authorization: Token <api-token> and, once B ships, Authorization: Bearer <access-token>. Use token authentication on this route. Never accept credentials from URL parameters. Scope issuance to the requesting principal, the exact VM and a console type derived by the server.

Example HTTP 201 response, with illustrative values only

```http
Cache-Control: no-store
Set-Cookie: __Host-wvc-console=<opaque-secret>; Secure; HttpOnly; SameSite=Strict; Path=/; Max-Age=60
Content-Type: application/json

{
  "id": "public-random-session-id",
  "launch_path": "/console/client/public-random-session-id/",
  "type": "vnc",
  "expires_in": 60
}
```

Return an origin-relative path including any deployment prefix. The ID is a locator only. Never put a bearer secret in the launch URL. Normalize type to vnc or serial at this boundary. Do not return a hypervisor hostname, port, password or Django session. No redirects on API errors.

### Server and client sequence

1. Use the same object lookup, compute membership, can_open_console, account, template, power state, serial enablement and reachability checks as the browser view. Extract reusable helpers to prevent drift. If policy requires stronger authentication than the token proves, deny issuance and return a machine-readable step-up requirement. Never silently skip an MFA requirement.
2. Create a 60-second grant with a cryptographically random opaque secret of at least 256 bits. Store only its digest in a shared database or shared cache accessible from web workers and both daemons. Bind it to the public ID, user, originating credential or device grant, VM primary key, UUID, compute, type and expiry. Rate-limit issuance. Expire unused records.
3. The native client uses a dedicated ephemeral HTTP session with automatic cookie storage and redirects disabled. Parse the response Set-Cookie explicitly. Validate HTTPS, original host, host-only cookie, expected name, flags and path. Install only that cookie into a fresh nonpersistent web view store per console, await completion, then navigate to the validated same-origin launch_path. Never inject the API token into WebKit, JS, HTML or a URL. Separate stores allow concurrent consoles. Test Strict on initial native navigation on each platform. If the cookie is withheld, use a same-origin non-secret landing page that performs a same-origin POST to redeem the grant.
4. GET launch_path loads a minimal same-origin launch page. Redeem via same-origin CSRF-protected POST to that path with the grant cookie and public ID. Validate origin, cookie, identity, authorization, credential validity and expiry before atomically consuming the grant. Only one racing request may succeed. Rotate into a separate short-lived HttpOnly console-only cookie and render the existing console UI. Use no-store and Referrer-Policy no-referrer. Do not call Django login(), mint a general session or let this cookie authorize any REST or ordinary web route.
5. Give the console UI a public connection identifier. For the new flow require both this identifier and the rotated cookie at the proxy handshake. Verify their binding to the same user, VM, grant and transport in both daemons. Enforce the configured HTTPS Origin and WSS, including Socket.IO polling and upgrade. Validate current permissions and credential status again. Keep the existing browser flow separate, fail closed on invalid client grants, and never fall back to weaker checks. Keep secrets out of access logs and query strings.
6. Limit the rotated cookie to establishing one logical connection within 60 seconds. Allow the same authorized Socket.IO connection to complete its transport upgrade. Reject a second independent connection. Keep an authorized stream alive after handshake expiry. Recheck access and revocation during active sessions at least every 30 seconds. Bind OAuth consoles to the device grant so normal access-token refresh does not disconnect a user. Terminate on device revocation, source token deletion, permission loss, account disablement, migration or type change. Set and document an absolute session lifetime. Reconnect requests a fresh grant from the native app. Disable legacy automatic retries for this flow if they would reuse a consumed ticket.
7. Provide DELETE api/v1/console-sessions/{id}/ for the issuing principal and credential, returning 204. Close the stream, invalidate outstanding grants, clean up on disconnect and expire abandoned records. On close the client best-effort deletes the session and discards the web store. Enforce expiry independently of client cleanup.

Use JSON errors with detail and a stable code. Use 401 for invalid credentials, 403 for denied scope or step-up, 404 for hidden/mismatched resources, 409 for machine state conflicts, 429 for throttling and 503 for proxy or host unavailability. Never interpret a 403 as an invitation to retry with broader credentials.

## B. First login and automatic device credentials

Use an established OAuth 2 authorization server library compatible with the project's Django version. Implement Authorization Code with PKCE S256 for public native clients. Do not implement a password grant, ship a client secret, scrape the profile page or automate token creation with the user's password. Follow RFC 8252, RFC 7636, RFC 9700 and RFC 7009.

1. Publish authorization server metadata per RFC 8414. Proposed endpoint names are /oauth/authorize/, /oauth/token/ and /oauth/revoke/. Document deployment prefixes and issuer validation. Register public clients separately for Apple, Android and desktop builds. Coordinate exact callback values with the client agent before enabling. Use claimed HTTPS links where available, or registered reverse-domain private schemes. For desktop loopback use an ephemeral port on a literal loopback address. Require exact redirect matching except the permitted loopback port variation. Never accept wildcard callbacks or arbitrary return URLs.
2. The app creates a fresh verifier, S256 challenge and unpredictable state for each attempt. Launch the system authentication browser, such as ASWebAuthenticationSession on Apple. Send response_type=code, client_id, redirect_uri, state, code_challenge, code_challenge_method=S256 and requested scopes. The existing WebVirtCloud login handles passwords, MFA, SSO, lockout and account restrictions. Show the user the registered app, requested rights and device label before granting access. Protect approval with CSRF checks. Allow denial.
3. Return only a short-lived single-use code and matching state to the registered callback. The client verifies state, issuer and callback before exchanging the code through HTTPS POST with grant_type=authorization_code, client_id, code, redirect_uri and code_verifier. Reject incorrect bindings and replay. No embedded secret for native clients.
4. Return a short-lived Bearer access token, expires_in, scope and a rotating opaque refresh token for approved offline access. Example defaults are 10 minutes for access and 30 days of inactivity for refresh with a 90-day absolute limit. Document policy and allow administrators to configure it. Keep authorization responses out of caches and logs. Store opaque tokens as digests. Do not create a permanent Profile API token per launch.
5. Add Bearer authentication to existing REST routes alongside existing Token authentication. Apply intersecting user permissions and scopes to every operation. Start with inventory:read, console:open, power:write and offline_access. Inventory covers existing list and detail requests. Power covers only the six named actions in Molnheim Shared/actions.json. Deny unscoped operations by default, including admin, token management, provisioning and deletion. Recheck the live user's permissions on every request.
6. On launch the client retrieves the refresh credential from OS secure storage. Refresh with grant_type=refresh_token over HTTPS. Rotate atomically and revoke the token family on replay. The app serializes concurrent refreshes and replaces the stored credential before further requests. On invalid_grant require interactive login. Preserve credentials across temporary network failures. Do not automatically replay power commands after ambiguous failures.
7. Add Profile → Connected devices with device label, scopes, approval time, last use and individual revocation. Sign-out revokes the grant and clears local state. Revoke related access, refresh credentials and consoles on device removal, account disablement, administrative password reset and relevant policy changes. Audit issuance, failed access and revocation without logging secrets, cookies, authorization headers, callback codes or request bodies.

## Discovery and backwards compatibility

Add GET api/v1/client-capabilities/ with a minimal public response such as {"console_sessions":1,"native_oauth":1}. Advertise only enabled, fully configured features. No account data. Document the path in OpenAPI. On older servers keep manual token entry and offer the regular browser console with a clear separate-login notice. An authentication failure on a supported endpoint must not trigger an automatic downgrade.

## Acceptance tests and handoff

- Verify legacy browser consoles and manual API tokens still work. Confirm API tokens alone do not authenticate ordinary HTML pages.
- Test both console transports through real TLS proxy configuration with a device unable to route to any compute host. Test a deployment subpath, VM migration, parallel windows, reconnect, close and reverse proxy failures.
- Reject missing, expired, mismatched and replayed cookies, copied URLs, cross-origin sockets, wrong host/UUID, inactive accounts, disabled serial access, credential revocation and simultaneous redemption. Verify no generic Django session is created.
- Test first login with MFA, denial, wrong verifier, callback mismatch, code replay, scope escalation, token rotation, concurrent refresh, device revocation and password reset. Confirm one device can be removed without affecting another.
- Verify with a disposable guest and test account. Avoid production power changes. Supply sanitized HTTP examples, OpenAPI diff, proxy changes, migration and rollback commands, feature flags, supported versions and test results. Report the exact callback registrations and cookie behavior to the Molnheim agent. Do not include real credentials.
