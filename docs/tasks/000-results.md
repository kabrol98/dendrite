# Spike 000 results

## Step A: loopback callback, 2026-12-30

**Passed on one physical iPad.** A request to `http://127.0.0.1:<port>/auth/callback` reached the app while its `ASWebAuthenticationSession` sheet was open. This is not yet a GO for task 000: no OpenAI sign-in or inference has been tried.

Environment: iPad Pro 11-inch (M5), iPadOS 27.2.1, built with Xcode 26.6, no debugger attached at the start of each test. This is the owner's iPad, not the student's. No simulator run was made. A throwaway app served its own test page, with no OpenAI account and no third-party service.

| Case | Expected | Actual | Result |
|---|---|---|---|
| Immediate redirect | Callback arrives, state matches, sheet closes | As expected | Pass |
| Use another app, return, then redirect | Same, after 60 s away | As expected after 67 s away | Pass |
| Lock the screen, unlock, then redirect | Same, after 60 s locked | As expected after 67 s away | Pass |

An earlier switch-apps run also received its callback, but its longest absence was 43 s, so the app marked it inconclusive.

### What this means for the sign-in code

- The app must close the sheet with `cancel()` once the callback arrives. The session's completion handler had not been called 3 s later, so do not wait for it.
- The listener kept its port and still answered after each return.

### Not shown

- **Suspension:** the log recorded no process stall, so iPadOS never suspended the app. Surviving a real suspension, or a much longer absence, is untested. The sign-in code still needs to detect a dead listener and offer a retry.
- **HTTPS redirect:** the test page was itself served over `http://127.0.0.1`. OpenAI's redirect starts from an HTTPS page.
- **Student's iPad:** repeat on that model and iPadOS version.
- Split View and Stage Manager.

### Next

Step B in [the contract](000-contract.md): one live sign-in, which needs the owner's approval.
