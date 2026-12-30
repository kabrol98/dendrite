# First coding assignment

Implement **only docs/tasks/000-auth.md** in ios/. Read docs/architecture.md first. Write your verification report to docs/tasks/000-results.md. Follow the device checklist even if the simulator succeeds. If the integration is blocked, complete the mock path and report the precise boundary.

- Work independently of mockups. Use disposable system controls. Leave docs/design, curriculum and fixtures intact.
- Keep the app native, single-user and local. No backend, remote config, analytics, hosted proxy or automatic paid fallback. Never commit secrets or personal identifiers.
- Keep the sign-in flow, credential store and inference transport separable. Use dependency injection for offline tests. Keep SDK dependencies minimal and document any additions.
- Check current provider requirements before coding. Never extract another app's credentials, borrow client IDs or impersonate a supported client.
- Use synthetic inputs. Don't publish code, invite testers, enroll accounts or upload releases as part of the spike.
- Return reproducible build/test commands, actual results, unknowns, and the smallest next decision. Distinguish physical device, simulator, fake provider and live provider results.
