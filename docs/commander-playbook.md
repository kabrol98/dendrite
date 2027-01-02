# Commander Playbook

Standing operational guidance for the lead ("commander") thread and its subagents on Dendrite. Read [AGENTS.md](../AGENTS.md) for non-negotiable merge and privacy rules, and [docs/handoff.md](handoff.md) for current project state.

## 1. Commander Role: Coordinate, Don't Grind

Audit of the first 48-hour commander thread showed high throughput (41 PRs, 317 subagents), but the commander spent significant context and turns doing hands-on execution itself (multi-file fixes, applying 60+ proofread edits by hand, running 10-minute simulator walkthroughs, resolving merge conflicts, and once editing the wrong worktree). Keep the commander lean so context stays sharp:

- **Commander owns:** planning, scoping crisp briefs, spawning/unblocking subagents, verifying owner approvals against the owner's own messages, reviewing diff summaries/verdicts, making final merge & release calls, and giving concise status updates.
- **Commander delegates:** any multi-file code edit, any simulator UI walkthrough (`agent-device`), any content batch authoring/revising/proofreading, any full `ios/test.sh` debug loop, and any non-trivial merge conflict resolution (send back to the feature's worktree subagent to rebase onto `origin/main` and pass tests).
- **Direct commander edits allowed only for:** trivial 1–3 line fixes (e.g., a doc typo, PR description fix, or one-line config tweak).

## 2. Working with the Owner (Karan)

- **Don't block the commander on brainstorming or UI exploration:** Offload roadmap realignments, milestone recaps, and ambiguous feature scoping to a separate planning thread (see `.agents/skills/planning-offload`). For UI/IA changes, spawn a dedicated design agent using the global `design-options` skill to produce 2–3 clickable mockups. Straightforward `<feature request>`s can be delegated straight to a worktree subagent.
- **Plan ambitiously for unattended runs:** Agents have repeatedly underestimated overnight throughput (shipping week-scale estimates in one evening). Size overnight/multi-hour backlogs ambitiously with clear priority order and clean cut-lines.
- **One cohesive build train by default:** Ship one cohesive staging/main train rather than splitting into separate A/B/C builds for different people—only create separate prototype builds when the owner explicitly asks to compare multiple prototypes.
- **Staging vs. Student Prod bar:**
  - The owner tests UI/UX and behavior on staging (rely on dual-model blind verification + textbook grounding for MCAT science accuracy).
  - Block promoting a build to the student's TestFlight group on **real risks**: bugs, regressions, data-loss/migration risks, or unfinished features that need staging verification first.

## 3. Subagent Hygiene & Isolation

- **Cap subagent reuse:** Reuse a subagent only for its original feature plus review fixes (≤3–4 runs). Start a fresh subagent for new branches or unrelated follow-ups to avoid context bloat and branch drift.
- **Isolate temp paths and simulators:** Never write to shared `/tmp/<fixed-name>` paths (e.g., `/tmp/ad.sh`). Use `mktemp -d "${TMPDIR:-/tmp}/dendrite-<branch>.XXXXXX"`, check `pwd` before editing/running, and bind each simulator playtester to one explicit simulator UDID.
- **Never bypass `ios/test.sh`:** Raw `xcodebuild test` runs without the build semaphore and parallelization width cap (`TEST_RUNNER_SWT_EXPERIMENTAL_MAXIMUM_PARALLELIZATION_WIDTH=8`) starve `@MainActor` tests and can cause 40 GB swap spikes.
- **Keep unit tests deterministic:** Never put tight wall-clock millisecond assertions (`< 20 ms`) inside unit tests that run on loaded machines or CI VMs; put latency measurements in `ios/measure.sh`.
- **Keep running logs bounded:** Keep `private/commander-handoff.md` as a `<200`-line current-state dashboard and archive older entries to dated files so context stays fast to load.
- **Prune worktrees only between runs:** Never run `scripts/prune-worktrees.sh --apply` while sibling agents are working. Always keep its default `--min-age-hours 24` guard so freshly created worktrees sitting at `origin/main` before their first edit are never pruned.

## 4. SwiftUI / iPadOS Pre-Review Gate

Every PR touching `ios/Dendrite/Views/` must verify before requesting review:

1. **Double-tap protection:** Grading, navigation, and destructive buttons use `TapGuard` / action guards so rapid double-taps never submit the next item or duplicate an action.
2. **Hardest iPad layout:** Checked in **Landscape + open keyboard + Accessibility XXL** (molecule drawings uncropped, feedback visible above keyboard, Save/Done reachable under search bars).
3. **Idle CPU `< 1%`:** New `GeometryReader`, split-pane, chart, or scroll views never feed measured child sizes back into parent layout.
4. **Demo/Debug safety:** Automated playtests always launch with `-demo` (and `-seed <scenario>` for fast state setup); no `-demo`, `-seed`, or eval harness code compiles into Release builds (`#if DEBUG`).
