# orch — the agent pipeline

`tools/orch/orch` runs a task through the same steps a human would drive by hand:
Claude writes the code, the checks from `AGENTS.md` run, Codex reviews, Claude fixes,
and the result becomes a commit and a pull request.

```bash
tools/orch/orch quick "Show the client's phone on the booking card"
tools/orch/orch review-pr 45     # a Copilot review of any open PR, posted on the PR
```

## Roles

| Step | Who | Can |
|---|---|---|
| Implement, fix | Claude (`claude -p`, Sonnet) | read and edit files; no commands, commits or pushes |
| Commit and PR text | Claude (`claude -p`, Haiku) | no tools; a fresh session that gets the task, the summary and the diff |
| Checks | the script | the build and test commands from `AGENTS.md` for the changed areas |
| Review | Codex (`codex exec`) | read only; answers in JSON (`schemas/review.json`) |
| Commit, push, PR | the script | push only after your yes |
| Final PR review | Copilot CLI (`copilot -p`) | read only, no GitHub tools; the script posts its findings as a PR review from your account |

The reviewer is never the author: Claude writes, Codex and Copilot review.

Copilot runs after the PR opens. Findings on a line become line comments; the rest, or all of
them when GitHub rejects a line outside the diff, go into the review body. A Copilot failure
(not installed, not logged in, out of free-plan requests) is only a warning: run
`orch review-pr <number>` later.

## Scenarios

- `quick` — a small, clear change. Implement → checks → review → up to `--rounds` (default 2)
  fix rounds → commit → PR after a yes.

`feature`, `bug`, `design` and `refactor` come next.

## When it stops

| Exit | Meaning |
|---|---|
| 0 | committed (and a PR opened, if you agreed) |
| 1 | could not start or an agent failed: a dirty working tree, a missing tool, a CLI error |
| 2 | needs a human: checks still fail or a high finding is still open after the last round, or Claude made no changes. The changes stay uncommitted on the run's branch. |

Medium and low findings that are still open do not stop the run; they are listed in the PR.

## Checks per area

| Changed | Checks |
|---|---|
| `backend/` | `npm run build`; `npm test` only with `ORCH_BACKEND_TESTS=1` (needs the local DB and auth) |
| `ios/` | `xcodebuild` build, `ios/MasterApp/Tests/run-host-tests.sh` |
| `android/`, `localization/` | `./gradlew test` |
| `localization/strings.json` | `tools/gen_localizable_xcstrings.py` first |
| `tools/orch/` | `tools/orch/test/smoke.sh` |
| only `*.md` | none |

## Options and settings

```
--base <ref>     start from and open the PR against this branch (default: main)
--rounds <n>     fix rounds after the first review (default: 2)
--no-pr          stop after the commit
--yes            do not ask before pushing
```

Models: `ORCH_CLAUDE_MODEL` (implement and fix, default `sonnet`), `ORCH_FINISH_MODEL` (commit
and PR text, default `haiku`), `ORCH_CODEX_MODEL` and `ORCH_COPILOT_MODEL` (CLI defaults).
For a large `quick` task, `ORCH_CLAUDE_MODEL=opus` is worth it.

Cost: orch prints Claude's cost at API prices. With a claude.ai subscription nothing is billed per
dollar; a run uses the subscription's usage limits instead. The commit text step once cost more
than the code ($0.64): resuming the implementation session with a schema missed the prompt cache.
As a fresh Haiku call with no tools it costs about $0.002.

Setup: the `claude`, `codex`, `copilot` and `gh` CLIs, each logged in once. Copilot CLI is
`npm install -g @github/copilot`; trust this folder when it asks.

## Run logs

Every run writes to `.orch/runs/<id>/` (excluded from git through `.git/info/exclude`):
each step's prompt (`*.prompt.md`), answer (`*.json`, `*.md`), check output (`checks-N.log`),
the commit message and the PR body. `costs` holds the Claude cost of each call at API prices.

## Tests

`tools/orch/test/smoke.sh` runs the whole `quick` flow and `review-pr` in a throwaway
repository with stub agents and a stub `gh`: no network, no tokens.

The script targets the macOS system Bash (3.2), so it avoids associative arrays and `mapfile`.
