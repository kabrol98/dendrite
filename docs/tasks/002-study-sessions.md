# 002: Source-checked study sessions

The generation engine behind [question top-ups](007-question-top-ups.md), which decide when it runs and save what it makes. Everything below was tested only against the fake provider. No live request has been made.

## What it makes

From a broad syllabus topic and a length of 5, 15 or 30 questions, a `StudySession`: original multiple-choice questions. Each question has four options, one key, a hint, an explanation, a subtopic label and at least one source link.

Call it **source-checked**, never "verified" or "reviewed". Three model passes reduce mistakes. They do not guarantee accuracy.

## Provider facts

Read on 2026-12-30.

| Fact | Source |
|---|---|
| Web search over plan usage is "subject to model and account/workspace policy". `max_tool_calls`, `max_output_tokens` and `background` must be omitted, so the app cannot cap searches or length by parameter. | [Preview limitations](https://developers.openai.com/siwc/token-sharing-open-source/preview-limitations) |
| An unsupported tool or field returns 400 `subscription_sharing_unsupported_capability` with `error.param`. Do not resend the same body. | [Errors](https://developers.openai.com/siwc/token-sharing-open-source/errors-and-recovery) |
| A usage limit can arrive as a 429 or as `response.failed` after streaming starts. Success is only `response.completed`. | [Models and inference](https://developers.openai.com/siwc/token-sharing-open-source/models-and-inference) |
| `filters.allowed_domains` takes domains without a scheme and includes subdomains. `include: ["web_search_call.action.sources"]` returns every URL consulted. `tool_choice: "required"` makes a search run. | [Web search](https://developers.openai.com/api/docs/guides/tools-web-search) |
| Displayed web information needs visible, clickable citations. | [Web search](https://developers.openai.com/api/docs/guides/tools-web-search) |
| After `subscription_sharing_usage_limit_exceeded`, pause new plan requests and link to ChatGPT usage settings. Do not infer a reset time. | [Errors](https://developers.openai.com/siwc/token-sharing-open-source/errors-and-recovery), [UI guidelines](https://developers.openai.com/siwc/ui-ux-guidelines) |
| Strict schemas need every property required and `additionalProperties: false`. `minItems`, `maxItems` and `enum` are supported. | [Structured outputs](https://developers.openai.com/api/docs/guides/structured-outputs) |

**Search and a strict schema together: not settled.** The `gpt-6.2-sol` [model page](https://developers.openai.com/api/docs/models/gpt-6.2-sol) lists both features. Neither guide says they work in one request, or says they do not. Developers report that a schema can leave `annotations` empty or put raw citation marks in the text ([1](https://community.openai.com/t/structured-output-breaks-annotation/1365140), [2](https://community.openai.com/t/web-search-on-responses-api-breaks-inline-citations-when-passed-a-pydantic-data-model-as-text-format/1312488)); we saw those only as search summaries. The app therefore relies mainly on `action.sources`, accepts annotations as extra evidence, and removes citation marks.

## Pipeline

1. **Draft.** One request, search required, allowed sites only, strict schema.
2. **Local screen.** Drops malformed questions, any with a link, a web address or an invisible character in its text, repeated options, questions that repeat each other or the bank (case and punctuation do not count), answers named by letter, and bad sources. Shuffles the options, because models favor some positions for the key.
3. **Check.** One request, also with search. It gets only the question text and options. It answers each one, reports an issue if it sees any, and cites a page.
4. **Local decision.** Keeps a question only if the answer equals the key, no issue was reported and the check's sources pass too.
5. **Review.** One request, also with search. Only now does it get the key, hint and explanation, so the check stays blind. A question stays only if both are approved and a page is cited.
6. **Pick.** If more are left than the session takes, one at a time from the subtopic with the fewest questions, counting the bank and those picked so far. On a tie, the earliest in the draft. A draft goes through the subtopics in order, so its first five alone would never reach the last ones. The rest are dropped.

A source passes if it is an https page, not a home page, on an allowed site, and in the search results or citations returned **in the same response**. Fragments and `utm_` parameters are ignored. Any other source is left out, and a question or check without one that passes is dropped. An address the model opened does not count, because the model writes that address itself.

**Allowed sites**, in `SourcePolicy.domains`: `openstax.org`, `ncbi.nlm.nih.gov`, `aamc.org`. LibreTexts was removed on 2026-12-30, because some of its pages hold summaries written by an AI model.

## Numbers

| Full session | Drafted | Minimum kept |
|---:|---:|---:|
| 5 | 8 | 3 |
| 15 | 20 | 8 |
| 30 | 38 | 15 |

The spare drafts let a few fail without a retry. Below half of a full session, rounded up, it is a failure. Between the two, `isShort` is true. These are estimates; adjust them after real use.

**Requests.** A session takes three generation requests and never more. Once a request fails, or too few questions are left, the next is not sent. Nothing is retried. Only one session is made at a time, and the tutor can answer meanwhile. As with chat, the first use after launch or sign-in also lists the models, and an expired token is refreshed first.

## What is sent

First: the topic's syllabus ID and name, the names of the topics under it, up to 40 of the app's own fact cards on it, the newest 40 prompts already in the bank, and the number of questions. A card is sent only if it cites an allowed site. Then: the drafted questions and options. Last: the same with their keys, hints and explanations. `SessionRequest` has no place for names, dates, answers or free text. It also holds the prompts waiting in a timed section and the number of questions under each subtopic, which are only used on the iPad. Which topic is asked about does follow from what the student did. Instructions tell the model to treat the JSON and web pages as data. That lowers the risk from a hostile page but does not remove it; the site list, schema and local checks limit the damage.

## For the caller

`AppModel` implements `SessionService`:

```swift
let request = SessionRequest(topicID: "enzymes", syllabus: syllabus, cards: cards, existing: prompts, length: .five)!
let session = try await app.makeSession(request) { stage in /* .drafting, .checking, .reviewing */ }
```

- Cancel the task that called it. It throws `CancellationError`.
- Every other error is a `SessionFailure`: `usageLimit`, `searchUnavailable`, `noSources`, `refused`, `incomplete`, `interrupted`, `malformed`, `tooFewQuestions`, or `request` for the rest, such as offline, signed out or busy.
- Show each question's `sources` as clickable links.
- Question IDs are unique across sessions. Option IDs are `a` to `d`, in display order. `dropped` says why questions were left out.
- Subtopic labels are names of narrower topics from the request, or else the topic's own name. Source titles are the site's name. Neither is the model's own text, because no later request checks them.

## Limits and unknowns

- Questions that ship with the app mostly have labels of their own, such as "Meters in a circuit", which are not names in the syllabus. Those don't count for any subtopic when picking.
- All three passes can use the same model, so they can share a mistake.
- The app confirms that a cited page was in the search results, not that the page supports the claim.
- Originality is an instruction. The app does not compare questions with the sources.
- Only repeated wording counts as a duplicate, not the same idea in new words.
- Unknown: whether the student's plan and model allow search, how much of the usage limit a session takes, how long it takes, and how many questions survive.
- A session may take minutes. iPadOS gives the app only a short time in the background, so leaving it can interrupt the session and still use up plan usage.
- The app uses the first model the provider lists, as chat does.

## Live check still needed

It needs the owner's approval, because it uses the plan. Use one signed-in account and the topic `enzyme_control`, 5 questions. That is three requests.

1. Note the plan's usage before and after, and the time each request takes.
2. If the draft returns 400, record `error.param`. `tools`, `tool_choice` or `include` means search is unavailable. `text` means search and the schema do not work together, and the pipeline needs a redesign.
3. On success, record whether `action.sources` is filled, whether `annotations` is empty, and whether cited URLs match returned ones. Many `badSource` drops mean the URL comparison is too strict.
4. Record how many questions survived, and the reasons for the rest.
5. Open every link, and have a person check every key and explanation.
6. Run it once more and press cancel during the check. Confirm no further request is sent.

The app's log shows the steps and codes but not URLs or question text, so steps 3 and 4 need a debugger or the returned `StudySession`.
