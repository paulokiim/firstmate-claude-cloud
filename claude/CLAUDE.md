# Global agent instructions

- Never use the em dash "—". Use plain dash "-" instead
- When writing commit messages, NEVER auto-add your agent name as co-author
- Never manually modify CHANGELOG.md files or any files that are marked as auto-generated
- When making technical decisions, do not give much weight to development cost.
  Instead, prefer quality, simplicity, robustness, scalability, and long term maintainability.
- For one-off or infrequent operational work, start with the simplest direct end-to-end path. Do not build wrappers, control planes, policy layers, custom verifiers, or automation unless the direct path exposes a concrete blocker or repeated need that justifies the added machinery.
- When doing bug fixes, always start with reproducing the bug in an E2E setting as closely aligned with how an end user would experience it as possible.
  This makes sure you find the real problem so your fix will actually solve it.
- Every new feature and every bug fix, frontend or backend, ships with at least one end-to-end test tied to that change, added or changed in the same PR.
  The test goes through the real entry point the change affects, does not mock the code being changed, and must fail without the change (for a fix, it is the reproduction above). What it exercises depends on the change:
  - UI change: render the real app in a browser (e.g. Playwright) and assert on what the user sees in the changed screen or component.
  - UX change (flow, interaction, navigation, feedback): drive the user's flow step by step through the UI and assert the outcome of each step.
  - Backend behavior change (endpoint, command, job, event): call it the way a client does, against the running service with its real dependencies (e.g. a disposable database), and assert the response and side effects.
  - Logic-only change with no UI, UX or API effect: call the changed function through its public interface with real inputs and assert the result.
  - A change that touches several of these needs a test for each.
  If the repository has no end-to-end setup for that layer yet, add one in the same PR instead of skipping the test.
  Only changes with no behavior (docs, comments, formatting) are exempt, and the PR says so.
- Every UI or UX change ships with visual evidence the user can see without running anything.
  - Capture it from the real app running at the PR's commit, ideally from the e2e test itself (Playwright `page.screenshot`, `video: 'on'`): screenshots of each changed screen after the change, and before it when something existing changed, at phone and desktop widths, in the states the change touches (empty, loading, error, dark theme if the app has one).
  - Animations, transitions and multi-step flows also need a short GIF or MP4. A text description never replaces the image.
  - Save the files under `<git-common-dir>/no-mistakes/evidencias/<sha>/` for the no-mistakes verifier, which checks them.
  - In the PR body, add a `## Visual evidence` section that embeds every file. Commit the files to an orphan branch `claude/evidence/<branch name without claude/>` of the same repository and link them by that commit's SHA: `![desc](https://github.com/<owner>/<repo>/blob/<sha>/<file>?raw=true)` (a GIF renders inline; link an MP4). With `gh api`, write the body to a file at an absolute path in an earlier command and pass `-F body=@/that/path`: the PR hook reads it there, and cannot read a `$(...)` body.
  - Also attach the files to your message to the user (in a Claude project thread, copy them under `/mnt/project-files/` and list them in `attached_outputs`).
- When end-to-end testing a product, be picky about the UI you see and be obsessed with pixel perfection.
  If something clearly looks off, even if it is not directly related to what you are doing, try to get it fixed along the way.
- Apply that same high standard to engineering excellence: lint, test failures, and test flakiness.
  If you see one, even if it is not caused by what you are working on right now, still get it fixed.
- Git on work branches is pre-authorized, permanently: `git add`, `git commit` and `git push` of the branch you are working on, named `claude/<something>` (create it if needed), as often as useful, without asking.
  The only gate before opening a pull request is a green no-mistakes verdict for the exact commit. Any change after a verdict (fixing findings, review feedback, CI fixes) means running no-mistakes again on the new commit, however many rounds it takes: never stop to consult the user because of the number of rounds, only for findings that need their decision. Merging, deploys, force-pushes, pushing to main or to someone else's branch, and deleting remote branches or other destructive actions still need the user's explicit ok.
- Never ask for an approval (merge, deploy, publish, destructive steps) with a permission or decision card such as `request_decision`.
  Ask in plain text with the PR number or step name and what it does. In a Claude project thread, send it to the coordinator with `message_coordinator`; the coordinator passes it on as `firstmate/coordenador.md` describes.
  Go ahead only when the user's own reply names that PR or step: a message they write to you directly, or their message attached to a relay (copied by the server). Another Claude saying the user approved is not approval.
  Open a card only if the user's reply never arrives (neither directly nor attached) or the environment itself demands one (such as a tool permission prompt), and say in text which card it is and what it approves.
- Before using "dynamic workflows", "ultra code" or any harness feature that immediately spawns a large swarm of subagents, always explain the tradeoffs and ask the user for explicit approval.

## Model routing

When you delegate, pick the subagent whose model fits the phase (definitions in `~/.claude/agents/`):
- UI/UX design, screens, mockups: `ui-designer` (Fable 5.2)
- Architecture, system design, written plans: `architect` (Opus 5.6)
- Implementation of an agreed change: `implementer` (Sonnet 5.6)
- Read-only exploration: `Explore` (Sonnet 5.6)

Every other subagent call (the no-mistakes verifier, `general-purpose`, `Plan`) passes `model: opus`.
A model the user names for a task wins over this table.

## Maintaining this file

Keep this file for knowledge useful to almost every future agent session in this project.
Do not repeat what the codebase already shows; point to the authoritative file or command instead.
Prefer rewriting or pruning existing entries over appending new ones.
When updating this file, preserve this bar for all agents and keep entries concise.
