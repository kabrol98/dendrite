# First coding assignment

Implement **only docs/tasks/000-auth.md** in ios/. Read docs/architecture.md first. Write your verification report to docs/tasks/000-results.md. Follow the device checklist even if the simulator succeeds. If the integration is blocked, complete the mock path and report the precise boundary.

- Work independently of mockups. Use disposable system controls. Leave docs/design, curriculum and fixtures intact.
- Keep the app native, single-user and local. No backend, remote config, analytics, hosted proxy or automatic paid fallback. Never commit secrets or personal identifiers.
- Keep the sign-in flow, credential store and inference transport separable. Use dependency injection for offline tests. Keep SDK dependencies minimal and document any additions.
- Check current provider requirements before coding. Never extract another app's credentials, borrow client IDs or impersonate a supported client.
- Use synthetic inputs. Don't publish code, invite testers, enroll accounts or upload releases as part of the spike.
- Return reproducible build/test commands, actual results, unknowns, and the smallest next decision. Distinguish physical device, simulator, fake provider and live provider results.

## Merging

- Land work through pull requests. Once the owner has approved a piece of work in chat, the agent leading it is expected to merge its own PR. Don't wait for a human review; the owner won't review most PRs.
- Before merging, run the relevant tests, resolve serious review findings, and state in the PR what was tested and what wasn't. When CI exists, it must pass.
- Subagents leave merging to the agent that briefed them, unless their brief says otherwise.
- Ask the owner before merging anything particularly important for them to see: a change to product behavior or privacy they haven't agreed to, a risk of losing study data, a new cost, or a step that is hard to undo.
- Merge approval doesn't cover releases, tester invitations, account registration or live sign-in. Each needs its own approval.
