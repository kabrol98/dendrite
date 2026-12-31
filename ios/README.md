# Sign-in test app

`DendriteAuthSpike` is the disposable iPad app for [spike 000](../docs/tasks/000-auth.md). It answers one question: can an open-source iPad app use the student's ChatGPT plan? It is not the Dendrite app.

- iPadOS 17 or later, iPad only. Built with Xcode 26.6 in Swift 6 mode. No third-party packages.
- **Mock** is the default at every launch. A fake provider runs inside the app, but the sign-in sheet, loopback listener, ID token checks and Keychain are the real ones. **Mock behavior** picks a failure to try.
- **Live** has a red banner and sends requests to OpenAI. Switching to it sends nothing. Each request follows a button tap, and a generation is never retried.
- Mock and Live use separate Keychain items.

## Build and test

Run from `ios/`. Any iPad simulator works; `xcrun simctl list devices available` lists them.

```sh
# Unit tests, all against local fakes
xcodebuild test -project DendriteAuthSpike.xcodeproj -scheme DendriteAuthSpike \
  -destination 'platform=iOS Simulator,name=iPad Pro 11-inch (M5)' -derivedDataPath DerivedData

# Compile for a physical iPad without signing
xcodebuild build -project DendriteAuthSpike.xcodeproj -scheme DendriteAuthSpike -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath DerivedData CODE_SIGNING_ALLOWED=NO
```

Keep simulator signing on for the tests. Without it, the Keychain test fails.

## Run on an iPad

The signing team is not in git. Create `ios/Signing.local.xcconfig`, which git ignores, with one line:

```
DEVELOPMENT_TEAM = YOURTEAMID
```

Then open the project, choose the iPad and run. Setting the team in Xcode's Signing tab instead changes the project file; do not commit that.

## Code map

| File | Role |
|---|---|
| `SignInFlow`, `OAuth`, `IDToken` | Sign-in steps, OAuth requests, ID token verification |
| `CallbackReceiver`, `LoopbackServer` | Sheet and `127.0.0.1` callback |
| `TokenVault`, `SecretStore` | Refresh, disconnect, Keychain |
| `Inference`, `Transport` | Models, streaming, network access |
| `DiagnosticLog`, `Failure` | Copyable log and error text |
| `MockProvider` | Fake provider for Mock mode and tests |

## Stored data

The Keychain holds the tokens, granted scopes, host ID, issued client ID and account subject. Items are device-only and do not sync. The email and name claims are not stored separately, but the retained ID token contains them. **Disconnect** removes the tokens and keeps the identifiers, so the next sign-in reuses the registration. iPadOS may keep Keychain items after the app is deleted, so disconnect first.

The log takes only fixed text, numbers, and codes whose shape was checked. An unfamiliar provider code can therefore show as `unrecognized`.
