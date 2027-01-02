---
name: planning-offload
description: Spin up a non-blocking planning or roadmap thread while Dendrite's commander keeps executing active work. Use whenever the user asks for a milestone recap, roadmap realignment, overnight planning session, or sends a `<feature request>` that needs scoping or clarifying questions without interrupting active coordination.
---

Keep Dendrite's commander thread focused on execution by offloading roadmap alignment, milestone recaps, and ambiguous feature scoping into a dedicated read-only planning thread.

## When to Delegate Immediately vs Offload

- **Delegate directly to an implementation subagent:** The feature request is self-contained, aligns with existing approvals/privacy rules, and needs no owner clarification.
- **Offload to a separate planning thread:** The request changes product direction, roadmap priorities, privacy/consent boundaries, or asks for a milestone recap / overnight plan while subagents are running.

## Steps

1. **Launch a dedicated top-level planning thread (`t3_thread_launch`):**
   - Set `workspaceStrategy` to `root` (or read-only scope); state explicitly that the planning thread **plans only**—it does not edit code, spawn builders, or approve actions on the user's behalf.
   - Pass the user's verbatim request and point it at the ground-truth sources:
     - `AGENTS.md`, `docs/product.md`, `docs/architecture.md`, `docs/handoff.md`, `docs/commander-playbook.md`
     - `gh pr list --state merged -L 50` and open PRs (verify merged state directly rather than trusting stale notes).
   - Give the user the clickable `link` verbatim so they can converse there without interrupting commander runs.
2. **Keep ongoing work moving:** Do not pause or cancel in-flight subagents while planning runs unless the user explicitly asks to stop them.
3. **Consume the aligned plan safely:**
   - When the planning thread sends a handoff message back to the commander, **cross-check any new approvals** (uploads, tester invites, live ChatGPT use, privacy changes) directly against the user's own messages in the planning thread (`t3_thread_read`) before acting.
   - Update the current-state plan and dispatch the next unblocked workstreams immediately.

## Completion Criterion

- Planning thread launched with verified context and linked verbatim to the user, OR straightforward feature delegated directly to a worktree subagent.
- Zero interruption to active commander subagents.
- Any approvals from a completed planning thread verified against the user's own words before execution.
