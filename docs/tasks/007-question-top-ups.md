# 007: Question top-ups

Adds questions to the [bank](003-question-bank.md) with the student's own ChatGPT plan, using the [generator](002-study-sessions.md). Besides the fake provider, one live run made 50 questions on 10 topics: every key was right, but 18 needed edits. A person should review new questions before a student relies on them.

## When it runs

All of these must hold: the switch in Profile is on (it starts off), ChatGPT is signed in with plan use allowed, no limit is reached, and a topic needs questions.

It then starts one batch when the app opens or returns, ChatGPT connects, a session's report opens, the day changes, or the switch is turned on. It never works through several batches in a row, so the plan is used gradually and the tutor keeps its share. The tutor and studying go on meanwhile.

| Number | Value |
|---|---|
| Questions in a batch | Up to 5, at least 3, [spread over the subtopics](002-study-sessions.md#pipeline). Spare good ones are not kept. |
| Batches | 4 in any 24 hours, so at most 20 questions and 12 generation requests |
| Kept in a topic | 15. A batch starts only at 10 or fewer, so it never overshoots. |
| Running low | Fewer than 5 unused. The topic then gets a batch even above 15. |

A batch is counted before it is sent, so closing the app cannot lead to more. It is given back only when no response of any kind arrived, not even the model list, because the iPad was offline.

**The clock can change.** `TopUpRecord` compares its saved times with the clock each time something happens. Setting the clock back frees nothing. A time that turns out to be in the future, because the clock was ahead, runs out after a day instead. Setting the clock forward cannot be told from time passing, so it does free batches.

**During a session.** New questions wait until the session and its report are closed, so neither changes while the student is in it. They are kept over a relaunch, and no other batch starts meanwhile.

## Which topics

`TopUpPlan` lists a topic for one of these reasons, in this order. Topics running low come before all others.

1. **Coming up:** a lesson on it was logged in the last 7 days.
2. **Weak:** under 70% right without help, from at least 3 first answers.
3. **Just used:** practiced in the last 7 days.
4. **Next:** the topic after the latest one in the syllabus, within its category. The app does not know the student's course order, so this stands in for it.

A topic with none of these gets nothing.

## Failures

A batch is saved whole in one transaction, after all three passes. A reply that is cut off, malformed, badly sourced or left with fewer than 3 approved questions adds nothing.

| What happened | Then |
|---|---|
| Usage limit, met here or by the tutor | Stops for 24 hours, and links to Manage usage. The app does not guess when the limit resets. |
| No web search, or the account is not eligible | Stops for 24 hours |
| Offline | Tries again the next time something starts a batch |
| Questions failed the checks | That topic waits 24 hours. Others go on. |
| Stopped early, as when the student leaves the app | Waits an hour from its start, so switching between apps cannot use up the limit at once |
| Turned off, or Disconnect tapped | Stops at once. The batch stays counted, and questions still waiting are dropped. |
| The limits file cannot be saved | The result or pause is kept in memory, and each later save tries again. No other batch starts until the app is opened again. |
| The iPad is full | The questions wait, and are saved the next time something starts a batch |

None of these shows an alert or blocks a session. The status appears under the switch and above the topics.

## Storage

No migration. The questions are `bank_questions` rows with the origin `generated`, and are in backups.

The switch, the limits and any waiting questions are in a small file of their own, `TopUps/topups.json` in Application Support. It is in no backup, neither Dendrite's nor the iPad's.

- **Restoring** keeps this iPad's switch and limits. Nothing in a backup file can change them.
- **Erase all study data** turns the switch off and keeps the limits.
- **A new iPad** starts with the switch off.
- **A file that cannot be read** counts as off, and as full for 24 hours from when it was found. Fields added later must be optional, so that an update can still read it.
- **Signing out**, by Disconnect or because access was withdrawn, turns the switch off. Signing in again, perhaps with another account, therefore starts nothing by itself.

Generated questions say **Made with ChatGPT** on the question and in the report. After the answer, a note says that no person has checked the question.

## Consent

The [Sign in with ChatGPT Terms](https://openai.com/policies/sign-in-with-chatgpt-terms/), section 3.1, allow requests that come from the user's activity or from "expressly authorized automations or background processes", and add: "Obtain express consent before background use." Read on 2026-12-31. The switch is that consent. It is off until the student turns it on, and the text under it says that it runs by itself, searches the web, uses the ChatGPT plan, can use up limits the tutor needs, and picks topics from what the student practices, misses and logs. Keep that text accurate when the behavior changes.

## Paid credits

The app cannot refuse paid credits, and cannot tell whether a request used them. Read on 2026-12-31:

- The developer pages list no request field, response field, error code or usage endpoint for it. They say only that "OpenAI does not silently switch the request to another billing path" ([errors](https://developers.openai.com/siwc/token-sharing-open-source/errors-and-recovery)).
- The [Help Center](https://help.openai.com/en/articles/20001542-using-your-chatgpt-plan-in-other-apps-and-sites) says an app can use ChatGPT credits after the plan's limit if the user has allowed it. This is off by default, and also needs the app's own usage limit to be 100%. With automatic purchases on, further use can be charged.

So the control is the student's, in [ChatGPT's usage settings](https://chatgpt.com/settings/usage). The switch says so and links there. Leaving credits off for apps, or setting a limit under 100% for Dendrite, rules them out for the tutor too.

## Limits and unknowns

- How much of the plan's limit a batch uses is unknown. Set `TopUpRecord.maximumBatches` after the live check in [002](002-study-sessions.md#live-check-still-needed).
- Leaving the app during a batch usually interrupts it. It still counts, so four long visits elsewhere could use up a day's batches.
- Deleting the app deletes the limits too.
- The syllabus cards sent as background are only as good as their own [checks](../../curriculum/cards/review.md).

## Try it

Launch a Debug build with `-demo`, connect in Profile, turn on the switch and practice a topic. The fake writes sums. Unlike the demo's starter questions, they stay in that simulator's bank until its data is erased.
