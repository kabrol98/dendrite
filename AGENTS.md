# Working on Dendrite

Work on what your brief assigns, and nothing beyond it. Read [docs/architecture.md](docs/architecture.md) first, plus the docs for your task in `docs/tasks/`. If you are blocked, finish what you can and report the precise boundary.

- **Commander & multi-agent coordination:** Read [docs/commander-playbook.md](docs/commander-playbook.md) before leading work, spawning subagents, running overnight sessions, or building UI.
- **Curriculum content:** Read [docs/content-standards.md](docs/content-standards.md) before authoring, verifying, or editing files in `curriculum/`.
- **Project skills:** Use repo skills in `.agents/skills/` (`overnight-commander`, `content-verify-pipeline`, `ios-playtest-and-rehearsal`, `release-train`, `planning-offload`, `live-llm-eval`) whenever those workflows apply.
- Work independently of mockups unless your brief covers design exploration. Use disposable system controls for early spikes. Leave `docs/design`, `curriculum` and `fixtures` intact unless your brief covers them.
- Keep the app native, single-user and local. No backend, remote config, analytics, hosted proxy or automatic paid fallback. Never commit secrets or personal identifiers.
- Keep the sign-in flow, credential store and inference transport separable. Use dependency injection for offline tests. Keep SDK dependencies minimal and document any additions.
- Keep pure-logic domain and app models portable to macOS inside `Packages/DendriteCore` (`DendriteCore` / `DendriteAppCore`) so logic tests run via fast `swift test` rather than an iOS Simulator.
- Check current provider requirements before coding. Never extract another app's credentials, borrow client IDs or impersonate a supported client.
- Use synthetic inputs. Don't make code public, invite testers, enroll accounts or upload releases without the owner's approval.
- Isolate agent scratch files (`mktemp -d`, never shared `/tmp/<fixed-name>`) and run iOS tests through `ios/test.sh` (which enforces the local build semaphore and parallelization cap).
- Return reproducible build/test commands, actual results, unknowns, and the smallest next decision. Distinguish macOS unit tests, simulator, physical device, fake provider and live provider results.

## Merging

- Land work through pull requests. Once the owner has approved a piece of work in chat, the agent leading it is expected to merge its own PR. Don't wait for a human review; the owner won't review most PRs.
- Before merging, run the relevant tests, resolve serious review findings, and state in the PR what was tested and what wasn't. When CI exists, it must pass.
- Subagents leave merging to the agent that briefed them, unless their brief says otherwise.
- Ask the owner before merging anything particularly important for them to see: a change to product behavior or privacy they haven't agreed to, a risk of losing study data, a new cost, or a step that is hard to undo.
- Block promotion to the student's TestFlight group on bugs, regressions, data-loss risks, or unfinished features that need owner staging verification first.
- Merge approval doesn't cover releases, tester invitations, account registration or live sign-in. Each needs its own approval.
