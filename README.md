# Molnheim Mobile

Molnheim Mobile is an iOS app for managing KVM virtual machines.

> [!IMPORTANT]
> **Server prerequisite**
>
> To manage live virtual machines with the Molnheim clients, you’ll need a running [Molnheim server](https://github.com/frossmant/molnheim) reachable over HTTPS. The offline demo works without a server.

Molnheim is a fork of WebVirtCloud. The iOS app currently uses the WebVirtCloud API while Molnheim integration is in development.

## Try the app

1. Open `Molnheim.xcodeproj` in Xcode.
2. Select the **Molnheim** scheme and an iPhone simulator running iOS 17 or later.
3. Run the app and choose **Explore offline demo** to try it without a server.

To connect to a server, enter its HTTPS address and sign in using web login or an API token. For a physical iPhone, configure signing in Xcode first.

## Development

The iOS app lives in `ios/`, the Swift API client in `Core/`, and shared JSON resources in `Shared/`. Android support is planned. Run `xcodegen generate` after adding source files or changing `project.yml`.

Run the offline client checks on macOS from the repository root.

```sh
mkdir -p .build
swiftc Core/Client.swift Tests/Checks.swift -o .build/checks && .build/checks
```

[Changelog](CHANGELOG.md) · [License](LICENSE.md)
