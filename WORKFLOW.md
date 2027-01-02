# Workflow 9

Read-only copy of `~/skills/WORKFLOW.md`. The project's `AGENTS.md` takes
precedence for project-specific rules and overrides. Treat this workflow as
good defaults, not scripture. Follow the user's instructions for the current
task. If a rule conflicts with the task, tell the user and ask for confirmation
before breaking it.

## Changing the workflow

Each project's `WORKFLOW.md` is a synced copy of `~/skills/WORKFLOW.md`. Treat
the project copy as read-only.

- If the user asks to edit a project's `WORKFLOW.md`, stop and warn them first.
  Explain that a local edit will drift from the shared file and that the next
  update may overwrite it. Only edit the project copy if the user explicitly
  confirms after the warning.
- If the user asks to add or change a workflow rule, or if you spot a missing
  rule, decide where it belongs and tell the user before editing:
  - **Could apply across projects:** Tell the user it belongs in the central
    `~/skills/WORKFLOW.md`, even if they asked to put it in `AGENTS.md` or the
    local `WORKFLOW.md`.
  - **Applies only to this project:** Tell the user it belongs under
    `## Workflow overrides` (or the matching section) in the project's
    `AGENTS.md`.
- Always suggest the exact wording and wait for confirmation before editing
  either file.
- For an approved change to `~/skills/WORKFLOW.md`, increment `# Workflow <N>`.
  Before updating a project copy, compare it with the previous version,
  preserve local exceptions in `AGENTS.md`, and copy the new file unchanged.

## Starting a task

- Treat questions and review requests as read-only. Answer first and wait for
  approval before editing.
- Identify the requested outcome and how to verify it. Read `AGENTS.md`,
  `PROPERTIES.md`, `Makefile` and `README.md` (when present), relevant code,
  tests and current Git state. Name the properties that the change touches
  before you edit.
- Permission to edit does not authorize a push, merge, deployment or
  destructive action on shared systems. Ask when an action falls outside the
  approved scope.
- Use one agent for work one pass can finish. Use subagents only for
  independent work or an adversarial second opinion. Assign file ownership
  before parallel edits.
- Load named skills from the agent's skill catalog. Apply `ste-writing` to
  English docs, PR text, error messages and UI copy (strict mode for procedures
  and errors). Never use em dashes.

## Git and worktrees

Keep `main` (or the project's default branch) in the primary checkout. Never
commit on `main`. Work in a task worktree at
`<repository-parent>/worktrees/<repository-name>/<branch-name>/`.

- Use `feature/<slug>` for a user-facing feature or work across multiple
  modules. Use a short English slug for smaller changes.
- Reuse an existing worktree for the task. Never force-remove a dirty or unmerged
  worktree.
- Before editing: fetch `origin/main`, fast-forward `main` in the primary
  checkout (`git pull --ff-only origin main`), then create the worktree from
  `origin/main` (or rebase an existing task worktree onto `origin/main`).
- Run all project commands from the task worktree. Preserve unrelated work.
  Stop and report conflicts instead of overwriting them.

## Planning and architecture decisions

- Apply YAGNI: solve the current problem with the simplest design that works.
  If a bold idea meaningfully simplifies the design or improves the product,
  propose it and wait for approval before expanding scope.
- Go straight to code for small changes. Use the `feature` skill for
  substantial features. For larger changes, trace one example from input to
  output, including invariants, affected users and likely failure cases.
- Before revisiting a design choice, read `docs/adr/`. For each costly-to-reverse
  decision, add one ADR in `docs/adr/` in the same change (problem, options,
  choice, rationale, consequences). Mark replaced ADRs as superseded and link
  to the new ADR.

## Implementation

- Reproduce a bug first. Write a focused failing test for testable behavior,
  check why it fails, then make the smallest change that passes it.
- Use types where they prevent errors or clarify contracts. Comment non-obvious
  behavior and constraints, and keep comments synchronized with code changes.
- Prefer a small local implementation over a new dependency. Keep unrelated
  refactors out. Update affected docs and config examples in the same change.
- Never write secrets, tokens, passwords or sensitive user data to logs,
  background job arguments or client bundles.
- Keep runtime secrets only in GitHub secrets, and other runtime config in GitHub
  variables or in the repository. Never set or change them directly in Bunny or
  on another hosting platform, neither in the dashboard nor with the CLI or API.
  The deploy workflow writes them to the platform on each deploy. To rotate a
  secret, run `gh secret set` and then the deploy workflow. If a project still
  keeps secrets only on the platform, move them to GitHub first.
- For external APIs, paid services, uploads and background jobs, set explicit
  timeouts, retry limits, size limits and idempotent behavior. Add structured
  error logs with enough context to diagnose failures quickly.
- Test against realistic or seeded data, not an empty application state.
  Replace paid services, outgoing mail and production APIs with test doubles.
  Worktrees often share one `.env`, dev database and storage zone: never reset
  a shared dev database, empty shared storage or run old cleanup scripts
  without checking what they match. Delete only test data you created, by exact
  ID.

## Hit every surface

Start with the project's surface checklist in `AGENTS.md`, then check for gaps:

| Area | Check |
| --- | --- |
| Entry points | UI, API, imports, CLI and background jobs |
| People | Actor, another user and signed-out visitor |
| State | Reload, retry, undo, partial failure and reverse actions (no one-way doors) |
| Output | Lists, details, exports, notifications and caches |
| Compatibility | Older clients and existing records |

## Visual changes

- Before a non-trivial UI, layout or copy change, create several distinct
  static mockups, show them to the user and wait for a selection before editing
  production components.
- Store all temporary mockups, screenshots, recordings and review reports in an
  OS temporary directory outside the repository and worktrees (never in ignored
  repo folders).
- Finish every UI change with `visual-qa` in an isolated browser across
  affected screen sizes, themes and languages.
- For marketing pages, include and verify `og:title`, `og:description`,
  `og:type`, `og:url`, `og:image` and `og:image:alt` in the initial HTML for
  each language, using absolute HTTPS URLs and checking wide and square crops.

## Native apps (iOS, Android and macOS)

Apply only when working on an iOS, Android or macOS app (or its backend):

- **Mobile API compatibility:** Shipped app versions must keep working without
  an update. Extend existing APIs backward-compatibly (preserve field types,
  status codes and errors) or add a new API version in parallel. Keep
  compatibility tests for shipped versions and run them before backend deploys.
- **iOS verification and screenshot archive:** Verify UI changes in a dedicated
  iOS Simulator not owned by another session, across supported device classes
  (iPhone, iPad) and app languages. Never use screenshots from a personal or
  family device. Every app build delivers a complete screenshot archive at
  `~/Downloads/<App>-<Version>-Build-<BuildNumber>-Screenshots.zip` covering
  all views and states (including loading, empty, error and purchase or
  subscription states where applicable), with matching screens across every
  device and language series. Update the screenshot run on every UI change.
- **Local iOS tests with a development server:** Start the server the
  installed build uses. Verify that the app can reach it from the target
  device or simulator and authenticate if required. Test the main workflow
  there before you report the build ready. If the app saves data, reopen
  the saved result after restarting the app. Keep the server available
  throughout the user’s test. If a check is blocked, report what remains
  unverified.
- **Android emulators and Gradle:** You can run several emulators at the same
  time. After the last test, shut down each emulator that you started, also when
  a test fails. Confirm that its process has ended. Keep the virtual devices for
  the next test. Set `org.gradle.daemon.idletimeout=600000` (10 minutes) in the
  `gradle.properties` of the project. Without this line, the Gradle daemon stays
  in memory for 3 hours after a build.
- **macOS UI:** Prefer native macOS controls, menus, dialogs, typography and
  interaction patterns, with restrained branding.

## Development servers

- Check what the start command does (stopping existing servers, migrating a
  shared database or opening a browser). The project's default dev port belongs
  to the user: never bind it and never run `make start` without an explicit
  `PORT` if it uses or stops the default port.
- Pick a random free port from `10001` through `29999` that is not bound
  locally, and pass it explicitly (`PORT=<port>` or `--port <port>`). Leave
  `TEST_PORT` and `E2E_PORT` to the `Makefile` unless running parallel test
  suites.
- Start servers and watchers as managed foreground processes and record each
  PID at startup. Stop only your own PIDs. Never kill by process name or path
  (`pkill -f`, `pgrep | kill`).
- Run the user preview with the normal project config (including the primary
  checkout's `.env`). Keep test overrides on a separate server and stop test
  servers after tests.
- Leave the verified worktree preview running for web or UI changes. End every
  reply with one line per running server: clickable URL, port, PID and sign-in
  credentials when required.

## Verification

**A green test is not the end.** Read the real output, not only the assertion:
text on screen, database row, storage object, generated file or live UI
controls. Delete temporary probes afterwards.

- Check `Makefile`, `mix.exs`, `package.json`, CI config and `AGENTS.md` for
  required checks. Run focused tests and the project's full check command (for
  example `make check`, `mix precommit`, `npm run build` or
  `go test -race ./... && go vet ./...`), wait for completion, and read output
  and exit status. Never lower coverage thresholds or weaken assertions to make
  a check pass.
- Repeat the original example and a relevant failure case on the current diff.
- **Prompt and model evals:** On every change to prompts, model rules or
  default models, run the repository's eval suite before committing and merging
  (paid evals rarely run in CI). Run image or multimodal evals whenever visual
  prompts or models change, and inspect generated outputs directly instead of
  relying on automated scores alone. If no eval suite exists, compare real
  outputs before and after on a small test set and report paid model spend. Add
  every new prompt or model bug as a regression case in the eval dataset.
- Treat CI-only failures as ordering or timing races until disproved. Rerunning
  proves nothing.
- If a fix fails after 2 to 3 attempts, stop patching symptoms. Re-examine the
  root cause or ask the user.
- Report results in chat. Never create verification summary files or commit
  temporary test output.

## Escapes and properties

A property is a statement about the system that must stay true after every
change. An escape is a defect that no check caught before merge.

- Keep the project's properties in `PROPERTIES.md`: one line for each property
  and its checks. Write `unchecked` when no automatic check exists.
- If the project has no `PROPERTIES.md`, do not create one for a small change.
  Create it with the first feature or the first escape fix, and start with the
  properties that this change touches.
- A new feature adds or changes properties. Write them down before the code
  and give each one a check.
- In each PR that fixes an escape, add the label `escape` and a section
  `## Escape` with these five lines:
  - **Introduced by:** PR or commit.
  - **Found:** in review, in CI, by the user or in production.
  - **Property:** the ID from `PROPERTIES.md`, or the new property.
  - **Missed because:** why the checks did not catch the defect.
  - **Guard:** the new check.
- Select the strongest guard that is practical: first a design that makes the
  defect impossible (one choke point, a type), then a test, lint rule or CI
  check, then a hook, then a workflow rule. Add a prose rule only when nothing
  mechanical is possible.
- Show that the guard fails on the commit before the fix. Record the result in
  the PR.
- When the user corrects the same kind of mistake a second time, propose a
  mechanical guard instead of one more correction.
- Never rewrite or delete the introducing commit or its PR branch. They are the
  test material for reviewers and checks.
- On request, review the escapes: list the PRs with the label `escape`, count
  them by property and by where they were found, and propose a guard for each
  group of two or more.

## Code review and pull requests

- Inspect the full diff and untracked files for unrelated edits, secrets,
  temporary files, regressions and missing tests.
- If the change touches routes, queries, uploads, authentication, jobs or
  external calls, check tenant and owner boundaries, input validation, secret
  hygiene, timeouts, retry limits and idempotency.
- Run `review-pr` on the raw diff before opening or updating a PR. Prefer a
  fresh subagent context or a second model. Fix confirmed defects and repeat
  affected checks. Never commit probes.
- Before opening or updating a PR, fast-forward `main` in the primary checkout,
  rebase the task branch onto `origin/main` and re-run affected checks.
- Keep one PR per conversation, opened ready for review (never draft). Use
  English for branches, commits and PRs (Conventional Commit titles when the
  repo uses them). Describe the problem, the change, the touched properties
  and verification. End commits and PR descriptions with the model and
  harness. Never add a `Co-authored-by` trailer.
- Always reference PRs as clickable Markdown links (`[PR #82](url)`), never
  bare numbers.

## Review monitoring, merge and deployment

- Use `babysit-pr` to monitor CI and reviews. Act only on feedback newer than
  the latest push and verify each finding against the source. Fix real defects,
  decline low-value bot suggestions with a written reason to avoid scope creep,
  and stay quiet when nothing changes.
- Merge only with approval (`full-send` authorizes squash-merge and the
  repository's existing deployment pipeline; `full-stop` leaves the PR open).
  Confirm all required checks, review bots and approvals passed on the latest
  head, then squash-merge.
- Immediately after a confirmed merge, fast-forward `main` in the primary
  checkout (`git pull --ff-only origin main`).
- When a project uses database migrations, keep them compatible with the
  previous build during rolling deploys, verify data migrations before deploy,
  and never import snapshots over existing data.
- For versioned apps, CI tags `main` as `v<major>.<minor>.<patch>` (patch by
  default; `minor` or `major` via PR label). Container image tags stay the
  commit SHA. Never hardcode a version in code.
- Follow the repository's delivery pipeline until the live URL serves the new
  build, and verify the exact running version and health check. Manual branch
  deploys via `gh workflow run <workflow> --ref <branch>` are allowed for
  probes when the workflow supports branch runs. After rollout, read production
  logs for new errors, 500 responses or failing background jobs, and run a
  read-only smoke check on the changed path when possible.

## Autonomous runs and handoff

- Use `STATUS.md` in the project root only when the user requests an unattended
  run: summarize what works, what was measured, decisions (linked to ADRs),
  open items and how to inspect results. Never include secret values.
- In handoff, state what changed, which paths you verified, what remains
  uncertain, decisions to revisit, clickable PR and preview links, and the
  exact release version (distinguishing publication from a verified live
  deployment).
- **App Store Connect steps:** When the user must do something in App Store
  Connect, give the direct URL and the exact menu path with the German labels
  shown in the interface (for example: Zugriffsrechte → Integration → App Store
  Connect-API → Teamschlüssel). Name every button to click and say what the
  user should send back.
