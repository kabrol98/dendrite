# Spike 000 results

**Status, 2026-12-30: GO.** ChatGPT sign-in and tutor answers work on the owner's iPad with a Pro plan and on the student's iPad with a Plus plan, with no server or API key. See [the student's iPad](#student-app-on-the-students-ipad-2026-12-30) and [what is still unknown](#still-unknown).

## Step A: loopback callback, 2026-12-30

**Passed on one physical iPad.** A request to `http://127.0.0.1:<port>/auth/callback` reached the app while its `ASWebAuthenticationSession` sheet was open. This step used no OpenAI sign-in or inference.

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

The state before the live run: the test app was built and worked against a fake provider. Commands are in [ios/README.md](../../ios/README.md).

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

### Differences from the contract

OpenAI's pages were read again before coding. Nothing contradicts [the contract](000-contract.md). These details add to it:

- Discovery says callbacks carry an `iss` parameter, but the documented callback example omits it. The app checks `iss` when present and logs when it is missing.
- Discovery does not list the plan scopes. The sign-in page still documents them.
- A returning sign-in uses the saved client ID, may send the old ID token as `id_token_hint`, and may get a callback without `client_id`.
- After a declined plan request, OpenAI documents `prompt=consent` to ask again. The app does this only from "Ask for plan access again".
- The model list is `models[].slug`, not the usual `data[].id`.
- OpenAI prefers a key-derived host ID. UUIDs are still supported, and the app uses one.

## Step B live run, 2026-12-30

Environment: the owner's iPad Pro 11-inch (M5), iPadOS 27.2.1, ChatGPT Pro, live OpenAI service. The owner ran it once. Evidence is the app's sanitized log.

| Check | Actual | Result |
|---|---|---|
| Redirect from OpenAI's HTTPS page to `127.0.0.1` in the sheet | Callback received, state matched | Pass |
| Register from an iPad | Client ID issued and saved | Pass |
| Code exchange and ID token | HTTP 200; signature, issuer, audience, expiry and nonce verified | Pass |
| Plan access | All six requested scopes granted | Pass |
| List models | HTTP 200, 9 models | Pass |
| Stream text | `response.completed` | Pass |
| Structured output | `response.completed`, matched the two-option schema | Pass |
| Image input | A second request completed; the log does not record which button sent it | Unconfirmed |
| Still signed in after relaunch | Not in the log | Unconfirmed |
| Disconnect and revoke | Not in the log | Unconfirmed |

All three requests used `gpt-6.3-astra` and completed in about 2 to 5 s. Sign-in took 16 s from tap to saved tokens. The callback included a matching `iss`, which OpenAI's documented example omits.

The test app was later deleted from the owner's iPad. Its code moved into the student app, where the unconfirmed checks were done.

## Version 0.1 on the owner's iPad, 2026-12-30

Environment: the same iPad and iPadOS 27.2.1, a Debug build of the student app in Live mode, live OpenAI service. The owner ran each check by hand and reported that all passed. No log was collected.

| Check | Result |
|---|---|
| Connect ChatGPT from the student app | Pass |
| Ask about an attached screenshot; the answer matches the image | Pass |
| Still connected after closing and reopening the app | Pass |
| Scratchpad ink with Apple Pencil, kept through rotation | Pass |
| Disconnect | Pass in the app; revocation was not checked separately on OpenAI's side |

## Student app on the student's iPad, 2026-12-30

Environment: iPad Air 11-inch (M4), iPadOS 27.2.1, ChatGPT Plus, live OpenAI service. A Release build signed with a free Personal Team, installed over USB. The student signed in with their own account.

The owner was given the checks below and reported that everything worked, without separate results or a log.

- Connect ChatGPT from the student app
- Ask the tutor a question, and one with a screenshot
- Still connected after closing and reopening the app, with the conversation kept
- Save a backup through the system file dialog

### Still unknown

- How the app behaves when a Plus plan reaches its five-hour usage limit. Pro does not have that limit.
- Restoring a backup into an app with another bundle ID. The owner restored one on their own iPad into the same app, and it worked.
- Real token expiry and refresh, and whether OpenAI rejects a token after Disconnect.
- Whether the listener survives a real suspension. Tests stop it on purpose.
- Whether OpenAI's preview flow changes. Recheck its pages before release.
