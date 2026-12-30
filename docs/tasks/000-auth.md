# Spike 000 • Can an open-source iPad client use the student's ChatGPT plan?

Build a disposable SwiftUI test screen under ios/. This is a feasibility experiment. Do not assume mobile identity sign-in also grants inference. No mockup dependency. Timebox integration investigation to the first day and report blockers early.

## 1. Establish the contract

Check current official docs and record the date, supported plan, scopes, client registration, callback, models, endpoint, token renewal and input restrictions in the report.

- https://developers.openai.com/siwc/quickstart
- https://developers.openai.com/siwc/token-sharing-open-source
- Follow the registration and sign-in, request API and mobile guides linked there.

The documented open-source path uses dynamic registration with a loopback callback on 127.0.0.1. The general mobile guide describes a registered HTTPS Universal Link. These are different flows. Check whether the open-source contract supports a native iPad host, whether browser handoff suspends the listener, and whether it works with no domain, proxy or laptop. If unavailable or ambiguous report the gap. Do not interchange redirect types or treat ordinary identity as inference consent. Verify any publication prerequisite before live registration.

## 2. Build the smallest useful demo

1. Check xcode-select -p, xcodebuild -version and installed iPad simulators. Full Xcode and signing are needed for device verification. Create a shared scheme, app target and test target. Document chosen deployment target and local signing setup without personal IDs.
2. Provide Mock and Live modes, clearly distinguished. Show connection status, Continue with ChatGPT, disconnect, prompt, optional synthetic image, stream, cancel and a sanitized diagnostic status. No chat history UI. Preserve one harmless local marker for the update test.
3. If supported, implement authorization in the system browser with PKCE, fresh state and nonce, strict callback validation and provider-required ID token checks. Keep host identity stable and credentials in Keychain. Handle cancellation, interrupted registration, revoked access and reauthorization. Never log URLs containing codes, tokens or raw responses.
4. With authorized access, stream a short explanation of translation. Test image input with a synthetic labeled diagram and structured output with a two-option question separately. Record unsupported features separately from text viability. Verify plan attribution in account settings where available. No paid API fallback.
5. Mock tests must exercise success, interrupted stream, invalid callback state, expired token, denied inference scope, rate limit, offline launch and sign-out. Keep real credentials out of CI.

## 3. Physical iPad proof

On Wi-Fi with no Mac connection, sign in and authorize eligible use, stream text, switch apps, relaunch and repeat. Test cancellation and recovery. Exercise renewal with a test double and report separately if live expiry hasn't occurred. Revoke access and verify clean reauthorization. Disconnect must clear stored access. Recheck after the release rehearsal.

## Decision record

For each check record environment, expected, actual, pass/fail/unverified and redacted evidence. Include build commands and the exact failing step. GO requires live plan-backed text on iPad, successful restart and an independent recovery path. Partial means optional features or renewal remain unproven. Blocked means no verified supported flow. A simulator, mocked stream or identity-only login cannot establish GO. If blocked keep local recall usable and present alternatives for owner decision. Stop before implementing a server or paid billing.
