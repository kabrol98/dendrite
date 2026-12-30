# Spike 000, section 1: ChatGPT plan contract

Date: 2026-12-30. Documentation research only. No client was registered, no sign-in or authenticated call was made, and nothing ran on a device or simulator.

## Verdict: ambiguous, not blocked

OpenAI documents plan-backed inference for open-source and locally run apps, with no backend, client secret or API key. The only redirect it documents for that flow is `http://127.0.0.1:<port>/<path>`. No OpenAI page we read says a native iPad app may use the flow, and none forbids it. The separate iOS guide covers identity sign-in through an HTTPS Universal Link and needs a client ID from a limited partner programme.

Two things decide this, and documentation settles neither:

1. **Policy:** does OpenAI accept an iPad app as an eligible open-source or local app?
2. **Mechanism:** does the loopback redirect reach the app's listener while the sign-in sheet is open on a real iPad?

The mechanism looks plausible with `ASWebAuthenticationSession` and poor with external Safari. The next step is a small device test (see the end).

**Labels.** *Documented*: a primary source says it. *Ambiguous*: sources conflict or leave the case open. *Not documented*: no statement found in the pages read. *Inference*: our reasoning.

## The two flows

| | Open-source / local flow | iOS mobile guide flow |
|---|---|---|
| Purpose | Identity plus plan inference | Identity sign-in |
| Client ID | Issued during sign-in, starting from `dynamic_agent_client` | Registered in the OAuth apps dashboard, then reviewed and published |
| Access | "available to all open-source partners" | "select group of commercial partners", waitlist |
| Redirect | `http://127.0.0.1:<port>/<path>` | Exact registered HTTPS Universal Link |
| Domain | None | Needed, with an association file |
| iPad named? | No | iOS, yes |

Do not mix them. Nothing documents a Universal Link with `dynamic_agent_client`, or a loopback redirect with a dashboard client.

## Answers

### 1. Eligible plans and limits

**Plans: ambiguous.** OpenAI's pages disagree:

- Quickstart: "Eligible ChatGPT Plus and Pro users can use their ChatGPT plan for AI requests in your product." ([quickstart](https://developers.openai.com/siwc/quickstart))
- Help Center: Go, Plus, Pro and Business for "participating commercial apps and sites", and "Supported open-source tools remain available to all ChatGPT users." ([Help Center](https://help.openai.com/en/articles/20001542-using-your-chatgpt-plan-in-other-apps-and-sites))

Plus and Pro are the safe assumption. Go, Free and Edu are unconfirmed for this app.

**Limits: documented in kind, not in amount.**

- Plus: "the five-hour usage limit is shared across all apps where they use their ChatGPT plan". "The five-hour usage limit does not apply for Pro users." ([accounts and sessions](https://developers.openai.com/siwc/token-sharing-open-source/profiles-and-sessions))
- The user can set a weekly cap per app: "An app limit is a cap - not a separate pool of usage." (Help Center)
- Credits can be used after plan limits only if the user opts in. This is "off by default". If automatic credit purchases are also on, "continued usage can result in automatic charges." (Help Center) The student should leave app credit use off.
- No message or token allowance was found on the pages read.
- At a limit, OpenAI "does not silently switch the request to another billing path." ([errors](https://developers.openai.com/siwc/token-sharing-open-source/errors-and-recovery))

### 2. Client registration

**Dynamic for the plan flow: documented.** "Start first-time registration with `client_id=dynamic_agent_client`, include the host's `ext_agent_host_id`, and set `agent_name_hint` to your app's actual name." The callback returns an issued `client_id` to save and reuse. "This direct flow needs neither a client secret nor a partner API key." ([sign-in](https://developers.openai.com/siwc/token-sharing-open-source/sign-in))

`dynamic_agent_client` is the documented public entry point, so using it is not borrowing another app's ID. The app must use its own name.

**Prerequisites: documented.** A persistent host ID per installation (`urn:uuid:<UUIDv4>` is accepted), a loopback listener, and fresh state, nonce and PKCE for each attempt.

**Public repo or licence first: not documented.** No page read defines "open-source", names a required licence, or describes a repository check. The cookbook lists eligible categories as "open-source projects, personal projects that run locally, and selected private apps" ([cookbook](https://developers.openai.com/cookbook/articles/sign-in-with-chatgpt)). An OpenAI staff reply calls these "separate categories" ([community thread](https://community.openai.com/t/sign-in-with-chatgpt-are-free-closed-source-local-apps-eligible/1423994)).

*Inference:* a private, unlicensed repo is not yet open source in the usual sense. A developer's own test fits "personal projects that run locally" better. It is unclear whether that category covers an app given to one other person. Publishing under a recognised licence before the student uses it is the cleaner position. In the same thread, developers asking about free closed-source apps, including iPadOS, still had no final answer on 2026-12-29.

**Manual registration (mobile flow): documented.** It needs an enabled OpenAI Platform organization, a submitted app and review. "If OAuth apps is missing, Sign in with ChatGPT probably isn't enabled for your organization." ([request a client ID](https://developers.openai.com/siwc/request-client-id))

### 3. Redirect types on a native iPad app

**Loopback: documented for the plan flow, not documented for iPad.** "Use an HTTP loopback callback on `127.0.0.1` from initial registration onward". Only the port may vary later. "Do not substitute with `localhost`." ([sign-in](https://developers.openai.com/siwc/token-sharing-open-source/sign-in)) The host examples are "a laptop installation or a self-hosted VM" ([overview](https://developers.openai.com/siwc/token-sharing-open-source)). OpenAI's DevKit is a Node.js SDK with a macOS example, and we found no iOS sample in it ([DevKit](https://github.com/openai/sign-in-with-chatgpt-devkit)).

**Universal Link: documented for iOS identity sign-in, not documented for dynamic plan clients.** "Use a Universal Link on iOS... add each link's exact HTTPS URL to the public client's redirect URLs." ([mobile guide](https://developers.openai.com/siwc/native-mobile)) That guide does not mention plan scopes. The website guide it relies on says it "covers identity scopes" and that plan usage "has a separate authorization and registration flow" ([website guide](https://developers.openai.com/siwc/website)). Plan usage on a partner client would need OpenAI's approval.

**Custom URL scheme:** not documented by OpenAI for either flow.

**Standards context.** RFC 8252 describes loopback for apps that can open a port without special permission, "typically, those on desktop operating systems". For iOS it calls claimed HTTPS links "the preferred redirect choice". It does not prohibit loopback on iOS. ([RFC 8252 §7.3, B.1](https://www.rfc-editor.org/rfc/rfc8252.html))

### 4. Would the listener survive on iPadOS?

**Documented by Apple**

- With `ASWebAuthenticationSession`, "In iOS, the browser is a secure, embedded web view." ([Apple](https://developer.apple.com/documentation/authenticationservices/aswebauthenticationsession)) RFC 8252 B.1 describes this pattern as working "without the user leaving the app".
- After an app enters the background, "Shortly after that method returns, the system puts your app into the suspended state." Extra time can be requested but is finite. ([Apple](https://developer.apple.com/documentation/uikit/extending-your-app-s-background-execution-time))
- A suspended app is "unable to properly process incoming connections on the listening socket", and the system may reclaim the socket. ([TN2277](https://developer.apple.com/library/archive/technotes/tn2277/_index.html), archived and no longer updated)
- The session's callback matchers cover custom schemes and `https`. Apple lists none for `http` loopback. ([Callback](https://developer.apple.com/documentation/authenticationservices/aswebauthenticationsession/callback)) The older initializer takes an optional scheme, and `cancel()` dismisses the sheet. ([initializer](https://developer.apple.com/documentation/authenticationservices/aswebauthenticationsession/init(url:callbackurlscheme:completionhandler:)-7fpox), [cancel](https://developer.apple.com/documentation/authenticationservices/aswebauthenticationsession/cancel()))
- "Listening for and accepting incoming TCP connections" does not require local network permission. ([TN3179](https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy))

**Inference**

- **`ASWebAuthenticationSession`: plausible.** The app should stay in the foreground under the sheet, so its listener should keep running. The listener would receive the code, then the app would call `cancel()` to close the sheet, because the session would not complete by itself. Apple does not document this pattern.
- **External Safari: unreliable.** Dendrite would move to the background and could be suspended before the redirect. Signing in, two-factor codes and consent can easily take longer than the extra time.
- **Leaving the sheet** for a password manager, Mail or an authenticator app creates the same risk in either design.

OpenAI's mobile guide recommends `ASWebAuthenticationSession` and calls it the system browser. That supports using it as the browser, but the guide does not discuss loopback.

**Third-party reports, unverified.** One project says external Safari suspended its iOS app and broke loopback sign-in, and that an in-app Safari view fixed it, though its author had not run the fix on a device ([dart-pdf #1065](https://github.com/ben-milanko/dart-pdf/pull/1065)). Another describes the sheet-plus-listener design above for iOS 16.4–17.3 ([agents #570](https://github.com/dudko-dev/agents/pull/570)). Neither concerns OpenAI sign-in.

**Only a physical iPad can settle**

- whether the listener answers while the sheet is up, including in Split View and Stage Manager;
- whether the HTTPS-to-`http://127.0.0.1` redirect loads without a warning or block;
- what happens after switching apps for a two-factor code or locking the screen;
- whether OpenAI's sign-in and consent pages complete in the sheet and return a code.

### 5. Without a domain, proxy or laptop

**Loopback flow: no such requirement documented.** Sign-in, token exchange, model listing and inference are all direct HTTPS calls to `auth.openai.com` and `api.openai.com`, plus the on-device callback. *Inference:* if question 4 passes, sign-in and inference need none of the three. Installing the app is a separate matter for task 001.

**Universal Link flow: a domain is documented as needed**, because the app's association file must be served from it. A backend is optional: the app "can exchange the code on the device".

**Copying credentials from a laptop** is documented only for a self-hosted VM ([VM guide](https://developers.openai.com/siwc/token-sharing-open-source/self-hosted-vms)). Do not assume it extends to an iPad.

### 6. Scopes and consent

**Documented.** Identity and inference are separate.

- Identity: `openid profile email`
- Plan usage: `offline_access resource.invoke chatgpt.tokens.use.direct`
- Resource: `https://api.openai.com/v1` ([sign-in](https://developers.openai.com/siwc/token-sharing-open-source/sign-in))

"A valid ID token alone does not authorize ChatGPT plan usage." Check the scopes granted in the token response for `chatgpt.tokens.use.direct`. A user can sign in and decline plan usage. Plan access does not expose ChatGPT conversations.

### 7. Inference

| Item | Status | Finding |
|---|---|---|
| Endpoint | Documented | `POST https://api.openai.com/v1/responses` with the OAuth token as bearer. Do not use ChatGPT's `backend-api`. ([models and inference](https://developers.openai.com/siwc/token-sharing-open-source/models-and-inference)) |
| Models | Documented as account-specific | Read `GET /v1/models` with the same token and show entries with `visibility: "list"`. Examples use `gpt-6.1-sol` and `gpt-6.2-sol`; neither is guaranteed for a given plan. |
| Streaming | Documented, required | `stream: true` and `store: false`. Success only on `response.completed`. |
| Image input | Documented | "Text, images, and files are supported when the selected model accepts them." The Files upload API is not. ([preview limitations](https://developers.openai.com/siwc/token-sharing-open-source/preview-limitations)) The general API accepts a Base64 data URL. ([images](https://developers.openai.com/api/docs/guides/images-vision)) |
| Structured output | Ambiguous | The general API supports `text.format` with `json_schema`, and `gpt-6.2-sol` lists `structured_outputs`. The plan-flow pages neither list it as unsupported nor confirm it. ([structured outputs](https://developers.openai.com/api/docs/guides/structured-outputs), [model](https://developers.openai.com/api/docs/models/gpt-6.2-sol)) |

Constraints that affect Dendrite's design:

- Over HTTP, omit `previous_response_id` and resend the needed history in `input`. This fits local history.
- Use `instructions` or developer messages. Explicit `system` message items are rejected.
- `max_output_tokens`, `temperature`, `top_p`, `metadata`, `truncation` and several other fields must be omitted, so the app cannot cap output length by parameter.
- A `403` can reflect a "permitted serving region". This matters if the student travels.

### 8. Tokens, ID token checks and terms

**Lifetime: documented.** Access tokens last one hour. Refresh tokens last 30 days, and each refresh returns a replacement with a fresh 30 days. ([token reference](https://developers.openai.com/siwc/token-sharing-open-source/token-reference)) *Inference:* more than 30 days without a refresh means signing in again.

**Renewal: documented.** POST `grant_type=refresh_token` with the issued client ID and the resource to `https://auth.openai.com/api/accounts/oauth/token`. Run one refresh at a time and save the replacement atomically. ([accounts and sessions](https://developers.openai.com/siwc/token-sharing-open-source/profiles-and-sessions))

**Revocation: documented.** POST the refresh token to the `revocation_endpoint` in [OpenID discovery](https://auth.openai.com/.well-known/openid-configuration). The user can also disconnect in ChatGPT settings, but OpenAI "does not currently notify your tool", so the app learns on its next request or refresh. Signing out does not delete the registered client.

**ID token checks: documented.** Verify the signature against OpenAI's published keys (discovery lists RS256), then issuer, audience (the issued client ID), expiry and nonce. Use `sub` as the identity. On reauthorization, confirm it matches the saved account.

**Terms: documented** ([Sign in with ChatGPT Terms](https://openai.com/policies/sign-in-with-chatgpt-terms/), effective 2026-11-04):

- "Requests must originate from the user's local runtime or a remote runtime only that user controls." An on-device app appears to fit (*inference*).
- "Any persistent storage of Authentication Tokens must be local and under the user's control". *Inference:* use a device-only Keychain item and exclude it from iCloud sync.
- No pooling, sharing or reselling of plan usage, and no serving one user from another's plan.
- Users must be able to use their plan "without paying you".
- Background use needs express consent.
- Use the app's own name. Do not imply OpenAI endorsement.
- Do not send personal information of children under 13. The general terms require a parent or guardian's permission under 18 ([Terms of Use](https://openai.com/policies/terms-of-use/)).

The DevKit has a noncommercial licence that limits use and redistribution ([LICENSE](https://github.com/openai/sign-in-with-chatgpt-devkit/blob/main/LICENSE)). It is Node-based and not needed here. Do not copy its code into an open-source release without review.

## Open gaps

1. OpenAI's position on native iPadOS apps in the open-source or local flow.
2. Loopback callback behaviour on a physical iPad.
3. What counts as "open-source", and whether a private repo may be used for testing.
4. Whether the student's actual plan is eligible, and which models it returns.
5. Structured output over the plan flow.
6. Numeric plan limits.
7. Whether the App Store or TestFlight review would raise issues. Not researched here.

## Smallest next experiment

**Step A: loopback test on the student's iPad model, no OpenAI account.** A throwaway app starts a listener on `127.0.0.1`, opens `ASWebAuthenticationSession` with no callback scheme on a page served by that listener, and has the page redirect to `/auth/callback`. Pass if the app receives the request with the sheet open and can then dismiss it. Repeat after switching apps for 60 seconds and after locking the screen. This does not test the HTTPS-to-HTTP redirect.

**Step B: one live sign-in, only with the owner's approval.** It registers a client on the owner's own ChatGPT account. Use the documented flow and Dendrite's own name, check the granted scopes, list models, and stream one synthetic prompt. This tests the HTTPS redirect and whether the flow works from an iPad. A success shows that it works technically. It does not show that OpenAI supports it.

**In parallel**, the owner could ask OpenAI: "May a free, open-source, native iPadOS app that runs locally use `dynamic_agent_client` with a `127.0.0.1` callback inside `ASWebAuthenticationSession`?"

If Step A fails, stop before Step B.

## Alternatives if the path fails

For the owner to decide. None should be a default.

| Option | Benefit | Cost |
|---|---|---|
| Ship local recall and lesson logging without AI | No dependency on OpenAI; already the plan in `docs/product.md` if auth stalls | No tutoring chat |
| Apply for partner access with a Universal Link | Redirect documented for iOS | Waitlist, review, a domain, and separate approval for plan usage; timing unknown |
| Mac companion for sign-in or inference | Closer to the documented laptop host | Needs the Mac available; moving tokens to the iPad is undocumented |
| Student's own API key | Established API access | Separate paid billing and key handling; needs explicit opt-in |
| Hosted backend | Conventional OAuth | Conflicts with the no-backend rule, and the Terms bar storing tokens in a remote or managed environment |

**Recommendation:** run Step A, and keep local recall independent of the result.

## Sources and access

All OpenAI, Apple and RFC pages quoted above were fetched on 2026-12-30, mostly as the publisher's Markdown or JSON version. One third-party GitHub issue about iOS callbacks and Go eligibility appeared in search but returned "Not Found", so it is not used. OpenAI's flow is labelled a preview; recheck these pages before release.
