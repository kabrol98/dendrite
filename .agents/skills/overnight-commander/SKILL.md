---
name: overnight-commander
description: Run an ambitious, unattended multi-hour or overnight build session as Dendrite's commander. Use whenever the user asks to work overnight, run autonomously for several hours, maximize compute while they sleep, or execute an unattended build plan on Dendrite.
---

Lead an unattended multi-hour build session on Dendrite without stalling, thrashing the Mac, or blocking on preventable local traps.

## Pre-flight (before the user leaves)

Confirm these gates in one tight pass before kicking off the run:

1. **Auth & limits:** Verify CLI sign-ins won't expire mid-run (`claude auth status` / Codex usage). Confirm whether paid API credits are off on any ChatGPT account used for live tests.
2. **Disk & machine headroom:** Check `df -h /`. Keep at least **20 GB free** before starting (run `scripts/prune-worktrees.sh --apply` if stale merged worktrees or `DerivedData` eat space). Keep the Mac awake (`caffeinate -dimsu`) if local builds or TestFlight uploads will run.
3. **Headless upload readiness:** Check whether `ios/AppStoreConnect.local.env` and the `.p8` API key exist so `scripts/upload-testflight.sh` works even if macOS locks the screen. If only GUI Keychain upload is available, warn the user before they leave.
4. **Scope ambitiously:** Previous overnight runs shipped far more than initial conservative estimates. Plan a prioritized backlog big enough to keep parallel lanes busy for the entire window, with clear cut-lines so whatever lands is clean and releasable.
5. **Align on build & release policy:** Ship one cohesive staging/main train unless the user explicitly asks for multiple separate prototype builds (e.g. A/B/C). Block pushing to the student's TestFlight group only on real risks (bugs, regressions, data-loss risks, unfinished features) that need the owner's staging verification first.

## Concurrency & Delegation Discipline

- **Stay in the commander seat:** Delegate multi-file code changes, simulator walkthroughs, content batch edits, and merge-conflict rebases to worktree subagents. Keep direct commander edits to trivial 1–3 line fixes.
- **Throttle heavy Xcode builds:** Rely on `ios/test.sh`'s build semaphore (max 2 concurrent `xcodebuild` processes) while running unlimited `swift test`, Python checks, and review/content agents in parallel.
- **Cap subagent thread reuse:** Keep a subagent on its original feature + review fixes (≤3–4 runs). Start a fresh subagent for new branches or unrelated follow-ups to prevent context rot and branch drift.
- **Isolate temp paths:** Require every subagent to use a unique temp directory (`mktemp -d`) and an explicitly assigned simulator UDID when running UI tests.

## Hourly Heartbeat (Cron)

Schedule a recurring hourly check for the duration of the window (and disable it automatically at the end time or when the user returns):

1. Check Claude and Codex usage. At **≥90%** of a plan limit, route new subagents to alternate approved providers (Astra / Neon) so throughput never stalls.
2. Check free disk (`df -h /`, floor **15 GB**), swap (`sysctl vm.swapusage`), and CPU load (`uptime`). If swap spikes or free disk drops below 15 GB, inspect runaway `xcodebuild` processes and prune merged worktrees.
3. Inspect active subagents and open PRs; unblock stalled agents, rerun infrastructure-failed CI jobs, and merge green reviewed PRs.
4. Start the next highest-priority unblocked item from the plan.
5. Log one concise line to the running log; only ping the user mid-run if something requires their action.

## Morning Rundown (Completion Criterion)

Before disabling the schedule, deliver a concise rundown containing:

- Merged PRs and current build/TestFlight status (distinguishing macOS unit tests, simulator tests, fake provider, and live provider).
- What was *not* tested (physical iPad, Apple Pencil, VoiceOver, etc.) and any known bugs.
- A short UI/UX playtest checklist for the owner (focus on flow, layout, and behavior—rely on dual-model verification for MCAT science accuracy).
- The smallest next decision needed from the user.
