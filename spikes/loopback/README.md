# Loopback callback spike

Throwaway app for Step A in [the contract](../../docs/tasks/000-contract.md). It tests whether a request to `127.0.0.1` reaches the app while an `ASWebAuthenticationSession` sheet is open. No account, no network service, no dependencies.

## Build

From this directory:

```sh
xcodebuild -project LoopbackSpike.xcodeproj -scheme LoopbackSpike \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath DerivedData build
```

## Run on a physical iPad

1. Open `LoopbackSpike.xcodeproj`. Under the LoopbackSpike target, Signing & Capabilities, choose your team. If the bundle ID is refused, change it to any unique neutral one.
2. Connect the iPad, select it and press Run. Turn on Developer Mode if asked.
3. Close the app in the app switcher, unplug the iPad, and open **Loopback spike** from the Home Screen. An attached debugger prevents suspension and invalidates cases 2 and 3.
4. Leave the fault picker on None and tap **Clear log**.
5. Run case 1. Tap Continue if iPadOS asks. The sheet should close by itself.
6. Run case 2. With the test page showing, use another app for at least 60 seconds, return, then tap the link.
7. Run case 3. With the test page showing, lock the iPad for at least 60 seconds, unlock it, then tap the link.
8. If the page shows an error, note its wording and close the sheet.
9. Tap **Copy log**. Send the whole log, the iPad model, and any browser error.

Choosing a team writes its ID into `project.pbxproj`. Do not commit that change.

## Reading the result

| Result | Meaning |
|---|---|
| `PASS` | Callback received with the sheet open, state matched, sheet dismissed |
| `FAIL: listener died` | The app could not reach its own listener after the sheet closed |
| `FAIL: page never redirected` | The listener was alive, but no callback request arrived |
| `FAIL: page never loaded` | The listener was alive, but the browser never requested the page |
| `FAIL: state mismatch` | A callback arrived with the wrong state or code |
| `FAIL: app was terminated` | iPadOS ended the app during the test |
| `INCONCLUSIVE` | The callback worked, but the app was not in the background for 60 seconds |

`process did not run for N s` shows real suspension. The fault picker breaks a run on purpose to check these messages.
