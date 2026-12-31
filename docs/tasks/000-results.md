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

## Step B preparation, 2026-12-30

The test app is built and works against a fake provider. **No live sign-in has been run**, so this is still not a GO. Commands are in [ios/README.md](../../ios/README.md).

Environment: Xcode 26.6, iPad Pro 11-inch (M5) simulator, iPadOS 26.5.

### Fake provider (unit tests)

60 tests passed through `xcodebuild test`. They ran in the simulator with no OpenAI requests. The web sheet was replaced by a fake; the loopback listener was real. The store was in memory, except in one real Keychain test.

| Area | Cases | Result |
|---|---|---|
| Sign-in | Success, interrupted registration, user closes the sheet, declined, offline start | Pass |
| Callback | Wrong or missing state, wrong issuer, missing or swapped client ID, repeated parameter, dead listener | Pass |
| ID token | Bad signature, issuer, audience, expiry, nonce, subject, algorithm; rotated key | Pass |
| Plan access | Missing plan scope or scope field shows as "no plan access" | Pass |
| Tokens | Expired token, 20 concurrent callers share one refresh, failed save, cancelled caller, revoked access | Pass |
| Requests | Stream, interruption, rate limit, refusal, cancel, revoked access; no generation repeated | Pass |
| Sign-out | Revokes, clears tokens, keeps identifiers; also clears when offline | Pass |
| Log | Planted tokens, codes, IDs, email, name and error text do not appear | Pass |

### Simulator (Mock mode, by hand)

| Check | Result |
|---|---|
| Sign in through the real sheet and loopback redirect | Pass |
| List models, stream text, cancel mid-stream | Pass |
| Relaunch keeps access; disconnect clears it | Pass |
| Sign in without plan access, then ask again | Pass |
| Close the sheet; listener stops during sign-in | Pass, both offer a retry |
| Interrupted stream | Pass, partial text marked incomplete |
| Portrait and landscape | Pass |
| Live mode has a red banner and its own signed-out state | Pass, only viewed; no request button tapped |

The image and structured-output buttons were not tried by hand; unit tests cover their request format.

The sheet stayed blank for up to a minute on some later attempts. The simulator log showed WebKit's page process taking 64 s to start, while the app's listeners answered at once.

### Physical iPad

An unsigned Release build compiles for iPadOS. The app has not been installed or run on an iPad.

### Live provider

**Not run.** No client was registered, no sign-in was made, and no request went to an OpenAI sign-in or API endpoint. Only public documentation, the discovery document and the published keys were read.

### Differences from the contract

OpenAI's pages were read again before coding. Nothing contradicts [the contract](000-contract.md). These details add to it:

- Discovery says callbacks carry an `iss` parameter, but the documented callback example omits it. The app checks `iss` when present and logs when it is missing.
- Discovery does not list the plan scopes. The sign-in page still documents them.
- A returning sign-in uses the saved client ID, may send the old ID token as `id_token_hint`, and may get a callback without `client_id`.
- After a declined plan request, OpenAI documents `prompt=consent` to ask again. The app does this only from "Ask for plan access again".
- The model list is `models[].slug`, not the usual `data[].id`.
- OpenAI prefers a key-derived host ID. UUIDs are still supported, and the app uses one.

### Still unknown

- Whether the redirect from OpenAI's HTTPS page to `http://127.0.0.1` loads in the sheet on an iPad. This is the riskiest assumption.
- Whether OpenAI accepts this registration from an iPad, and whether the plan is eligible.
- Whether image input and structured output work with plan usage.
- Real token expiry, refresh and revocation.
- Whether the listener survives a real suspension. Tests stop it on purpose.
