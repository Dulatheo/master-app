# orch — the agent pipeline

`tools/orch/orch` runs a task through the same steps a human would drive by hand:
Claude writes the code, the checks from `AGENTS.md` run, Codex reviews, Claude fixes, the
security scans run, and the result becomes a commit and a pull request; Copilot reviews the PR,
and Claude fixes what it finds and replies to it.

```bash
tools/orch/orch quick "Show the client's phone on the booking card"
tools/orch/orch feature "Let clients cancel a booking from the web page"
tools/orch/orch bug "Booking with a discount shows the full price" --attach ~/Desktop/shot.png
tools/orch/orch refactor "Move promotions out of AppState (iOS migration plan, module 2)"
tools/orch/orch epic "Let clients cancel a booking on the backend, the web page, iOS and Android"
tools/orch/orch status <run-id>  # an epic's task table, what it has cost and its decisions
tools/orch/orch resume <run-id> --design ~/Downloads/design.zip
tools/orch/orch review-pr 45     # a Copilot review of any open PR, posted on the PR, no fixes
tools/orch/orch security         # the security scans on the current branch, no fixes
```

## How it works

orch is a Bash script that drives other agents' CLIs. It never asks an agent to commit, push or
post: the agents read the code and answer, Claude edits the working tree, and the script does
everything else (checks, scans, commits, the PR, GitHub comments). Four rules shape it:

- **The author never reviews itself.** Claude plans and writes the code; Codex reviews the plan
  and the code (Gemini, then Cursor, take over at the usage limits); Copilot reviews the pull request.
- **A human approves the plan.** In `feature`, `bug` and `refactor` nothing is written before you
  answer the plan in the run's GitHub issue or in the terminal.
- **Every step is resumable.** Each finished step is recorded in `.orch/runs/<id>/state.env`; a
  run that pauses (exit 3) or stops for a human (exit 2) continues with `orch resume <id>`.
- **Tokens go where they matter.** Opus plans, Sonnet edits, Haiku writes the commit text. The
  implementation starts a new session instead of carrying the planning one; code that fails its
  checks is not reviewed; a repeated review reads only what changed since the last one.

### The whole run

```mermaid
flowchart TD
    task([Task from the command line]) --> issue[orch opens a GitHub issue for the run]
    issue --> scenario{Scenario}

    subgraph plan_phase [Plan: feature, bug, refactor]
        opinion["Claude, Opus: opinion<br/>and whether a design is needed"]
        design{Design needed?}
        brief["Claude: brief for Claude Design<br/>run pauses until you bring the design"]
        plan["Claude, Opus: plan<br/>bug: diagnosis, refactor: moves and<br/>the behavior that must not change"]
        arch["Codex: review of the plan"]
        revise["Claude: revise the plan"]
        approve{"You: /approve, /reject<br/>or feedback, in the issue<br/>or the terminal"}
        opinion --> design
        design -- yes --> brief --> plan
        design -- no --> plan
        plan --> arch
        arch -- "medium or high finding, once" --> revise --> arch
        arch --> approve
        approve -- feedback --> revise
    end

    scenario -- feature --> opinion
    scenario -- "bug, refactor" --> plan
    approve -- reject --> rejected([Stopped, issue closed])

    subgraph build_phase [Build]
        quick_impl["Claude, Sonnet: implement the task"]
        red["Claude, Sonnet: regression test only<br/>the checks must fail on it"]
        impl["Claude, Sonnet, new session:<br/>implement the approved plan"]
        loop["Checks, review and fix rounds"]
        security["Security scans and review"]
        quick_impl --> loop
        red --> impl
        impl --> loop
        loop --> security
    end

    scenario -- quick --> quick_impl
    approve -- "approve: bug" --> red
    approve -- "approve: feature, refactor" --> impl

    subgraph ship_phase [Ship]
        commit["Claude, Haiku: commit and PR text<br/>orch commits, pushes, opens the PR"]
        copilot["Copilot review rounds on the PR"]
        commit --> copilot
    end

    security --> commit
    copilot --> done([Done: PR ready for a human])
```

### Checks, review and fix rounds

The loop between the implementation and the commit, up to `--rounds` fix rounds (default 2):

```mermaid
flowchart TD
    change([Claude's change in the working tree]) --> checks["Checks from AGENTS.md<br/>for the changed areas"]
    checks -- fail --> left_f{Rounds left?}
    left_f -- yes --> fix_checks["Claude: fix the checks<br/>no review this round"] --> checks
    left_f -- no --> stop([Stop, exit 2: fix by hand, then resume])
    checks -- pass --> review["Codex review<br/>first: the whole diff<br/>later: previous findings and<br/>only the changes since then"]
    review -- approve --> scans
    review -- changes --> left_r{Rounds left?}
    left_r -- yes --> fix_review["Claude: fix each finding<br/>or say why not"] --> checks
    left_r -- "no, a high finding open" --> stop
    left_r -- "no, only medium or low" --> scans
    scans["gitleaks, npm audit, semgrep;<br/>Codex security review on sensitive paths"]
    scans -- clean --> commit([Commit and PR])
    scans -- blocker --> sec_fix["Claude: one security fix round,<br/>then the checks and scans again"]
    sec_fix -- clean --> commit
    sec_fix -- "still blocked" --> stop
```

Medium and low findings left open do not stop the run; they are listed in the PR.

### Copilot rounds on the pull request

```mermaid
sequenceDiagram
    participant O as orch
    participant GH as GitHub
    participant CP as Copilot
    participant C as Claude
    O->>GH: push the branch, open the PR (closes the run's issue)
    loop up to ORCH_COPILOT_ROUNDS fix rounds (default 2)
        O->>CP: the PR diff (read only)
        CP-->>O: findings as JSON
        O->>GH: one PR review, with line comments
        alt Copilot has findings
            O->>C: fix the findings (Sonnet)
            O->>O: checks and security scans
            O->>C: a reply per finding (Haiku)
            O->>GH: commit, push, reply in each thread
        else no findings
            O-->>O: done
        end
    end
```

Findings left after the last round stay on the PR for you; they never undo the finished run.

### Claude sessions

| Session | Steps | Model |
|---|---|---|
| Planning (read only) | opinion, design brief, plan, diagnosis, revisions | Opus |
| Editing | regression test, implementation, fix rounds, security fix, Copilot fix | Sonnet |
| One call each, no tools | commit and PR text, replies to Copilot | Haiku |
| One call, read only | security review with `--strict` | Opus |

Each step of a session resumes it, so it keeps the earlier context and the prompt cache. The
editing session starts from the task and the approved plan, not from the planning conversation.

## Roles

| Step | Who | Can |
|---|---|---|
| Opinion, design brief, plan (feature, refactor), diagnosis (bug) | Claude (Opus) | read only: edits are denied |
| Review of the plan or diagnosis | Codex | read only; JSON (`schemas/arch-review.json`); gets the design and attached images |
| Regression test (bug) | Claude (Sonnet) | edits the test only; the checks must fail on it |
| Implement, fix | Claude (`claude -p`, Sonnet) | read and edit files; no commands, commits or pushes; a new session, not the planning one |
| Commit and PR text | Claude (`claude -p`, Haiku) | no tools; a fresh session that gets the task, the summaries and the changed files (`git diff --stat`) |
| Checks | the script | the build and test commands from `AGENTS.md` for the changed areas |
| Review | Codex (`codex exec`) | read only; answers in JSON (`schemas/review.json`) |
| Security scans | the script | gitleaks, semgrep, npm audit (see [Security](#security)) |
| Security review | Codex; with `--strict` also a fresh Claude (Opus) | read only; JSON (`schemas/review.json`) |
| Commit, push, PR | the script | pushes and opens the PR without asking (`--no-pr` stops at the commit) |
| PR review | Copilot CLI (`copilot -p`) | read only, no GitHub tools; the script posts its findings as a PR review from your account |
| Copilot fix and replies | Claude (Sonnet for the fix, Haiku for the replies) | edits as in a fix round; the script runs the checks, commits, pushes and posts the replies |

The reviewer is never the author: Claude writes, Codex and Copilot review.

When Codex hits its usage limit, Gemini's CLI takes over every Codex step for the rest of the run,
and when Gemini hits its own, Cursor's CLI does (`ORCH_REVIEWERS`, default `codex gemini cursor`;
the switch is saved, so a resume keeps it, and `ORCH_REVIEWERS=gemini` skips the others for one
invocation). Gemini runs headless (`--output-format json`) with the default approval mode, where
the tools that need a confirmation (shell commands, edits) are not offered; `ORCH_GEMINI_MODEL`
picks its model (empty: the CLI's own). Cursor runs in ask mode, which does not edit, on
`ORCH_CURSOR_MODEL` (default `auto`: Cursor picks the model, and auto is open to the free plan
too; it may pick a Claude model, so set a model of another family when the plan allows one).
Neither has a schema option, so the schema and image paths go into their prompt, and the run
stops if the working tree changes during their call. Any other Codex error stops the run as
before. The issue, the terminal and the PR say who gave each review.

Copilot runs after the PR opens. Findings on a line become line comments; the rest, or all of
them when GitHub rejects a line outside the diff, go into the review body. While it has findings,
Claude works on them in the run's session: it fixes each one or says why not. The checks run on
the fix, and the security scans of [Security](#security). A failure or a blocker stops the run
with the fix uncommitted: finish it by hand, leave it uncommitted, and `orch resume <run-id>` runs
the checks and scans on it again before the commit and push. Then the fix is committed as
`#<issue>: ...` and pushed, and each finding gets Claude's reply: in the thread of its line
comment, or in one PR conversation comment for the rest. Then Copilot reviews the PR again, up to
`ORCH_COPILOT_ROUNDS` fix rounds (default 2). Findings left after the last round, or after a
round where Claude changed nothing, stay on the PR for you; they do not fail the run. A Copilot
failure (not installed, not logged in, out of free-plan requests) is only a warning: run
`orch review-pr <number>` later. The Copilot fixes get no Codex code review and no security fix
round: Copilot's next review checks the code.

## The run's issue

Every run opens a GitHub issue with the task (`--no-issue` or `ORCH_ISSUE=0` turns it off). The
commit title starts with its number (`#61: Move booking settings out of AppState`), and the PR
says `Closes #61`, so the issue closes when the PR is merged.

In `feature`, `bug`, `refactor` and `epic` the plan (a bug's diagnosis) goes into the issue
description, and a comment lists Codex's findings and asks for an answer. Answer with a comment:

- `/approve` — implement this plan;
- `/reject` — stop the run (exit 2) and close the issue as not planned;
- anything else — feedback: Claude revises the plan, Codex checks it again, and the new version
  replaces the description with a new comment asking again.

Only comments from your own GitHub account (the one `gh` is logged in with) count, and only
those after the latest question. orch reads the issue every `ORCH_POLL_SECONDS` (default 20)
while it waits; the terminal shows the issue link and still takes `y`, `n` or `e`, whichever
comes first. With no terminal, or after you close it, the run pauses (exit 3) and `orch resume`
reads the answer from the issue.

The plan is written in Russian, so you read it in your own language (`prompts/plan-language.md`):
its text, and in an epic the task table with each task's title, brief and "done when". Everything
else stays in English: the issue's title (a task written in another language gets an English
title from Claude on `ORCH_FINISH_MODEL`), orch's own text in the issue, Codex's review of the
plan, the orchestrator's reasons and decisions, code, commits, the PR text and the terminal.

A run started with `--no-issue` can still move to an issue: `orch resume <run-id> --issue` opens
one, puts the current plan into it and waits for your answer there.

## Scenarios

- `quick` — a small, clear change. Implement → checks → review → up to `--rounds` (default 2)
  fix rounds → security → commit → PR after a yes.

  In every scenario the review waits for passing checks: when they fail, Claude fixes them first
  and the round has no review. The first review gets the whole diff; a later one gets the
  previous findings, Claude's notes, `git diff --stat` and only the changes since the previous
  review.
- `feature` — a change worth planning:
  1. Claude gives its opinion (approach, risks, open questions) and says whether a design is
     needed. Codex does not give one: it reviews the plan in step 3.
  2. Design (optional, see below).
  3. Claude writes the plan; Codex reviews its architecture. On a medium or high finding Claude
     revises the plan once and Codex checks again.
  4. You approve the plan in its issue (see above) or in the terminal: `y`, `n`, or `e` to send
     one line of feedback that Claude folds in before Codex checks again. Only `n` rejects:
     anything else (Enter, or `н` from a `y` typed in the Russian layout) asks again.
     `--approve-plan` approves unless a high finding is open.
  5. Claude implements the approved plan in the same session, then the `quick` steps follow:
     checks, review and fix rounds, security, commit, PR, Copilot. The PR links the issue with
     the plan (without an issue, the PR body carries the plan).

- `bug` — find the cause before fixing:
  1. Claude diagnoses: reproduction, root cause with file:line references, the regression test
     to add, the fix, and whether the other platform has the same bug. `--attach` hands in
     screenshots and logs (files, or a zip or folder of them: `png jpg jpeg webp pdf txt log
     json md`, 50 MB at most), which Claude reads and Codex gets as images.
  2. Codex checks the diagnosis against the code; Claude revises it once on a medium or high
     finding. You approve it, as a plan in `feature`.
  3. Claude writes only the regression test, and a test check must fail on it. Only test checks
     count: a failing build means the test does not compile, and a passing build says nothing.
     If the test checks pass or a build fails, Claude gets one more try, then the run stops
     (exit 2). When no test check runs (backend tests without `ORCH_BACKEND_TESTS=1`, `web/`),
     the run goes on and the PR says the test was not run before the fix. When a test check
     fails but its output does not name the new test file, the run goes on and the reviewer
     and the PR are told to check that it fails for the right reason.
  4. Claude fixes the bug without touching the test; then checks, review (which knows it is a
     bug fix), security, commit, PR. The PR carries the diagnosis.
- `refactor` — change the structure, keep the behavior. Claude plans the moves, lists the
  behavior that must not change and the tests that pin it; Codex reviews the plan against
  `docs/architecture.md`; you approve; Claude implements. The review treats any behavior change,
  and a moved iOS file missing from `project.pbxproj` or `host-test-sources.txt`, as high. A
  changed test file is listed for the reviewer and flagged in the PR. Meant for the iOS
  migration plan: one module per run.

- `epic` — work that divides into tasks nobody can list in advance, such as one change across the
  backend and both apps. See [Epics](#epics).

## Epics

An epic follows the orchestrator-workers pattern: Claude on the plan model decides how the work
divides and what happens after each result, and each task is built by an ordinary orch run. The
loop stays in the script: the model's decisions are JSON that the script checks and carries out,
so the rules of a run (agents never commit or push, every step resumes) still hold.

```mermaid
flowchart TD
    plan["Claude, Opus: plan with a JSON task list<br/>the script checks it, one repair"] --> arch["Codex: review of the breakdown"]
    arch --> approve{"You: /approve the table,<br/>/reject or feedback"}
    approve -- feedback --> plan
    approve -- approve --> worker["Next task: its own orch run on its own branch<br/>implement, checks, review, security, commit"]
    worker -- "exit 2 or 3" --> human([Stops: fix it, then orch resume the epic])
    worker -- done --> merge["Fast-forward the epic's branch, write the task report"]
    merge --> decide{"Claude, Opus: read the report<br/>and record decisions"}
    decide -- continue --> more{Tasks left?}
    decide -- stop --> human
    decide -- "replan, only fewer or moved" --> more
    decide -- "replan, new or changed tasks" --> arch
    more -- yes --> worker
    more -- no --> check["The whole change: checks, Codex review,<br/>Claude, Opus: was the epic delivered?"]
    check -- "not ready, one fix task" --> arch
    check -- "not ready, no fix left" --> human
    check -- ready --> pr["One PR with the task table, Copilot rounds"]
```

**You approve a table.** The plan holds one JSON block; the script replaces it with a table of the
tasks, what each is told, what it touches and when it is done, in the issue and the terminal. What
you approve is what runs. Answer as for any plan: `/approve`, `/reject`, or feedback such as "merge
t3 and t4". If the work does not divide, the run stops and asks you to use `feature`.

**Feedback only touches what is not done.** Once tasks are done, Claude's revision holds only the
remaining tasks and the script joins them to the saved done ones, so a finished task cannot change.
If the revised list stays invalid after its one repair, the run does not stop: the plan stays as it
was, a comment in the issue says why, and orch asks again, so you can reword the feedback, `/approve`
this version or `/reject`. If Claude itself fails during a revision, the run stops and `orch resume`
applies the same comment again.

**Tasks run one at a time.** Each starts from the tip of the epic's branch, so it builds on what
came before, and a parallel writer can never conflict with it. A task is `quick` or `refactor`,
with no issue or PR of its own: `.orch/runs/<epic>-t1/` and the branch `orch/<epic>-t1`. A finished
task fast-forwards `orch/<epic>`, which ends up with one commit per task. A `refactor` task in the
list you first approved writes its own plan but skips its plan review and approval
(`--plan-approved`): the epic's review and your approval already covered it. A refactoring task a
replan brought in still gets its plan reviewed, approved without asking unless it has a high
finding.

**A task stays inside what you approved.** Before a finished task reaches the epic's branch, the
script compares its changes with the task's "Touches" list, of files or folders. A change outside
it stops the epic with nothing merged: undo it on the worker's branch and resume, or resume with
`ORCH_EPIC_SCOPE_CHECK=0` to accept it.

**A worker starts with a clean context** and gets the task's brief and "done when", the approved
plan, and `epic/decisions.md`: what the tasks before it settled (contracts, names, formats). The
orchestrator writes that list after each task, from a report that names the commit and the run
folder and a read-only session that can open them.

**After each task the orchestrator** continues, stops for you (a resume carries on with the next
task), or replans. New or changed tasks go back through the reviewer and your approval; only
dropping or moving tasks applies at once. Tasks already done cannot change.

**At the end**, the combined change gets the checks and a review with a clean context, and the
orchestrator says whether the epic was delivered. Each task's code already had its own review, so
this one (`prompts/epic-review.md`) looks only at what those could not see: contracts between the
tasks, the decisions in `epic/decisions.md`, and iOS/Android parity. It gets `git diff --stat`,
which commit changed which file, the decisions, and the diff of the files more than one task
changed; a combined diff under `ORCH_EPIC_REVIEW_FULL_DIFF` characters (default 40000) goes in
whole. Otherwise it may add one fix task, approved like
any other. If that does not settle it, the run stops on the epic's branch: commit a fix there and
resume. The PR carries the task table and the decisions, and only this PR gets Copilot's rounds.

| Limit | Default | When reached |
|---|---|---|
| `ORCH_EPIC_MAX_TASKS` | 6 | the list is invalid |
| `ORCH_EPIC_MAX_REPLANS` | 2 | exit 2 |
| `ORCH_EPIC_MAX_FIXES` | 1 | exit 2 |
| `ORCH_EPIC_MAX_COST` | 30, dollars at API prices, workers included | exit 2 before the next worker |

A stopped or paused worker stops the epic with its changes on its branch. `orch resume <epic>`
continues that worker, then the epic. `--approve-plan` also approves a replan or a fix task
unless it has a high finding, and is not saved, as usual.

## Design (feature)

After Claude's opinion, orch asks "Prepare a Claude Design prompt?", defaulting to Claude's
recommendation. `--design` and `--no-design` answer it up front; `--design <zip-or-folder>`
hands in a finished design and skips the wait.

When a design is needed, Claude writes a brief for Claude Design from the code (screens, every
state, real data, DesignSystem colors and components, iOS and Android, light and dark, ru/kk/en).
It lands in `.orch/runs/<id>/design-brief.md` and in the clipboard, and the run pauses. Paste the
brief into Claude Design, export the screens as PNG (`<screen>-<state>[-dark].png`) plus HTML if
there is one, and continue:

```bash
tools/orch/orch resume <run-id> --design ~/Downloads/design.zip
```

orch unpacks the zip or copies the folder into `.orch/runs/<id>/design/`, and only takes
`png jpg jpeg webp pdf html css svg json md`. It refuses a zip with absolute or `..` paths or
symbolic links, and anything over 50 MB (the sizes a zip declares are checked before
unpacking, the real size again after), skips `__MACOSX`, runs nothing, and lists the files
for your yes. Claude reads the images while planning and implementing; Codex gets them with
`-i` for the architecture review.

## Security

After the review passes and before the commit, `lib/security.sh` runs the checks from
`docs/security.md`:

| Check | When | On a finding |
|---|---|---|
| `gitleaks` on the added lines | always | stop (exit 2): remove the secret, rotate a real one |
| `npm audit --omit=dev` | `backend/package*.json` changed | stop on a high or critical vulnerability |
| `semgrep`: the project rules in `semgrep/` and `p/typescript`, `p/nodejs` | changed files | ERROR: a Claude fix round; others go into the PR |
| Codex security review | a changed file is under "Sensitive paths" in `docs/security.md`, or `--strict` | high: a Claude fix round; medium and low go into the PR |
| Claude (Opus) security review, a fresh read-only session | `--strict` | as above |

semgrep reports only findings the base did not have (`--baseline-commit`). Without the network
the registry rules cannot be fetched; the project rules still run and the PR says so. Claude gets
one fix round for the blockers; the checks and the scans run again, and a blocker that is still
there stops the run. The report goes into the PR body under "Security".

The project rules (`semgrep/*.yml`) cover SQL built from interpolated values (ERROR for a
member access, call or index; WARNING for a variable not bound to a literal in scope), phone numbers,
codes and tokens in logs, tokens in `UserDefaults` / plain `SharedPreferences`, and ATS or
cleartext exceptions. Each rule has test cases next to it: `semgrep --test --metrics off tools/orch/semgrep`.

`orch security [--base <ref>] [--strict]` runs the same scans on the current branch and
working tree (against `develop` unless `--base` or `ORCH_BASE` says otherwise) without fixing anything: exit 0 when nothing blocks, 2 otherwise.

## When it stops

| Exit | Meaning |
|---|---|
| 0 | committed, and unless `--no-pr`, pushed with a PR and Copilot's rounds on it |
| 1 | could not start or an agent failed: a dirty working tree, a missing tool, a CLI error |
| 2 | needs a human: checks still fail or a high finding is still open after the last round, a security blocker remains, a bug's regression test does not fail before the fix, Claude made no changes, or you rejected the plan. The changes stay uncommitted on the run's branch: fix them by hand and `orch resume <run-id>`. |
| 3 | paused: waiting for a design or a plan approval with no terminal to ask in. `orch resume <run-id>` with what it asks for (`--design`, `--approve-plan`), or after you answer the plan in its issue. |

`--approve-plan` applies only to the invocation that passes it; it is not saved,
so a resume after a stop asks again. Every finished step is recorded in
`.orch/runs/<id>/state.env`, so `resume` skips it. A resumed
review starts again from round 0 on the current working tree.

Medium and low findings that are still open do not stop the run; they are listed in the PR.

## Checks per area

| Changed | Checks |
|---|---|
| `backend/` | `npm run build`; `npm test` only with `ORCH_BACKEND_TESTS=1` (needs the local DB and auth) |
| `ios/` | `xcodebuild` build, `ios/MasterApp/Tests/run-host-tests.sh` |
| `android/`, `localization/` | `./gradlew :core:test :app:testDebugUnitTest` (`test` would also build the release variant, which needs `MASTERAPP_API_URL`) |
| `localization/strings.json` | `tools/gen_localizable_xcstrings.py` first |
| `tools/orch/` | `tools/orch/test/smoke.sh` |
| `tools/orch/semgrep/` | `semgrep --test` on the project rules |
| only `*.md` | none |

When a check fails, the fix round gets the last lines of its output and, for Android, the failed
tests from Gradle's JUnit reports (`build/test-results`): each test's name and the start of its
failure. Gradle with `-q` prints only how many tests failed.

## Reviewer token budget

Codex runs on a subscription whose usage limit is counted in tokens, and a review call costs far
more than its prompt: every command the reviewer runs resends the whole conversation so far. One
epic (6 tasks) made 23 Codex calls of 110k to 560k input tokens each (about 4.6M in all, 75%
cached) for prompts of 15k to 37k tokens; the rest came from 3 to 7 commands per call that read
`AGENTS.md`, the docs (`docs/architecture.md` alone is about 40 KB) and the changed files. So:

- **The rules come with the prompt.** `prompts/review-rules.md` is a digest of what a reviewer
  checks: the `AGENTS.md` core rules, the invariants of `docs/security.md`, and the architecture
  and style rules of `docs/architecture.md` and `docs/code-style.md`. Every reviewer prompt starts
  with `prompts/reviewer-preface.md` and this digest, the same bytes in every call, so the
  provider's prompt cache can serve that prefix. The reviewer is told not to read the docs (only one
  section, for a detail the digest lacks) and to run at most 2 commands in a code review and 3
  in a plan or security review. **Keep the digest in step with the documents it summarizes.**
- **The changed files come with the prompt.** After the diff, a code or security review gets the
  new version of each modified file, up to `ORCH_REVIEW_FILES_LIMIT` characters together (default
  60000). A file that does not fit gets `ORCH_REVIEW_CONTEXT_LINES` lines of diff context (default
  20). A new file is all in its diff and is not repeated.
- **Re-reviews think less.** review-1 and later only check the fixes, so Codex runs them with
  `-c model_reasoning_effort=$ORCH_REVIEW_ROUNDS_EFFORT` (default `low`; empty keeps your Codex
  setting) and on `ORCH_REVIEW_ROUNDS_MODEL` when it is set. First reviews, plan reviews and
  security reviews keep the full setting. Gemini and Cursor ignore both.
- **An epic does not review twice.** A refactoring worker whose task you approved in the epic's
  table skips its own plan review, and the epic's final review covers only cross-task concerns
  (see [Epics](#epics)).

## Options and settings

```
--base <ref>     start from and open the PR against this branch (default: ORCH_BASE, else develop)
--rounds <n>     fix rounds after the first review (default: 2)
--no-pr          stop after the commit (by default the branch is pushed and a PR opened)
--no-issue       no GitHub issue: the plan is approved in the terminal, no issue number in the commit
--issue          resume: open an issue for a run started with --no-issue and answer the plan there
--design [<path>]  feature: a design is needed, or here it is (zip or folder)
--no-design      feature: no design
--approve-plan   feature, bug, refactor: approve the plan (diagnosis) unless a high finding is open
--attach <path>  bug: a screenshot or log, or a zip or folder of them (repeatable)
--strict         always run the security review, by Codex and by a fresh Claude session
```

`--strict` is saved with the run, so a resume keeps it.

`ORCH_RUN_ID` gives a new run a known id instead of a generated one, so a script that starts orch
knows the run's folder (`.orch/runs/<id>/`) and branch (`orch/<id>`). It may hold letters, digits,
dots, dashes and underscores, and an id already used is refused.

Models: `ORCH_PLAN_MODEL` (opinion, design brief, plan, diagnosis and the `--strict` review, default `opus`), `ORCH_CLAUDE_MODEL`
(implement and fix, default `sonnet`), `ORCH_FINISH_MODEL` (commit
and PR text, default `haiku`), `ORCH_CODEX_MODEL` and `ORCH_COPILOT_MODEL` (CLI defaults).
`ORCH_COPILOT_ROUNDS` sets the Copilot fix rounds (default 2; 0 only posts the review).
For a large task, `ORCH_CLAUDE_MODEL=opus` is worth it.

Cost: orch prints Claude's cost at API prices. With a claude.ai subscription nothing is billed per
dollar; a run uses the subscription's usage limits instead. The commit text step once cost more
than the code ($0.64): resuming the implementation session with a schema missed the prompt cache.
As a fresh Haiku call with no tools it costs about $0.002. The implementation used to resume the
Opus planning session: switching to Sonnet rewrote the prompt cache, and every turn carried the
files the planner had read (10 to 24 million cached tokens per implementation). It now starts a
new session with the task and the approved plan; the fix rounds resume that one.

Setup: the `claude`, `codex`, `copilot` and `gh` CLIs, each logged in once, and for the fallback
reviewers Cursor's CLI (`curl https://cursor.com/install -fsS | bash`, then `agent login`; orch
finds it in `PATH` or `~/.local/bin`, or at `ORCH_CURSOR`), Gemini's CLI
(`npm install -g @google/gemini-cli`, then run `gemini` once to sign in; or at `ORCH_GEMINI`), and
`brew install gitleaks semgrep`. While it runs, orch keeps the Mac from idle sleep with
`caffeinate -i` (built into macOS; `ORCH_CAFFEINATE=` turns it off): a Mac that slept mid-run cut
Claude's answers short. The display may still turn off, and closing the lid still sleeps. `ORCH_SEMGREP_REGISTRY` sets the registry rulesets (empty: none). Copilot CLI is
`npm install -g @github/copilot`; trust this folder when it asks. orch runs each npm-installed
CLI with the Node it was installed under, so another Node first in `PATH` (an older nvm version)
does not break it.

## Run logs

Every run writes to `.orch/runs/<id>/` (excluded from git through `.git/info/exclude`):
each step's prompt (`*.prompt.md`), answer (`*.json`, `*.md`), check output (`checks-N.log`),
the commit message and the PR body. `costs` holds the Claude cost of each call at API prices.
A resumed Claude session reports its running total, so orch records the difference from the
previous step's total.

The terminal (and `orch.log`) shows the run as it goes:
- each tool call of Claude's editing and planning steps, such as `edit android/.../HistoryViewModel.kt`
  or `run git diff` (Claude runs with `--output-format stream-json`; the raw stream is kept in
  `<step>.stream.jsonl`);
- each command or file read of the reviewer, Codex (`--json`, events in `<step>.log`) or Cursor
  (`--output-format stream-json`, events in `<step>.cursor.jsonl`); Gemini shows no tool calls,
  its answer is kept in `<step>.gemini.json`. Cursor's and Gemini's errors go to
  `<step>.cursor.log` and `<step>.gemini.log`, so a fallback does not overwrite the error of the
  reviewer before it;
- the findings of every plan review, code review and Copilot review, with severity, title, file
  and line;
- for failed checks, which check failed and the failed tests the JUnit reports name;
- after each fix round and Copilot fix round, the files it changed (`git diff --stat`).

## Tests

`tools/orch/test/smoke.sh` runs `quick`, `feature` (with and without a design, pauses and
resume, an unsafe zip), `bug` (attachments, a regression test that fails first, one that never
does), `refactor`, the security step (a secret, a semgrep fix round, offline semgrep, a
sensitive path, `--strict`), Gemini taking over from Codex at its usage limit and Cursor from Gemini, plan approval in the run's issue (feedback, `/approve`, `/reject`,
a stranger's comment, the terminal), the PR with Copilot's fix rounds and replies, `orch security` `review-pr`, and `epic` (a task list that is invalid or does not divide, workers, what reaches them, a stopped worker, replans, limits, the final check, a fix task and the PR) in throwaway repositories with stub
agents, scanners and `gh`: no network, no tokens. `ORCH_NO_TTY=1` makes a run behave as if no terminal were there.

The script targets the macOS system Bash (3.2), so it avoids associative arrays and `mapfile`.
