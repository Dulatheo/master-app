---
name: usa-canada-stage
description: Run one stage of the US/Canada work (stage ids A1…R3 in plan.md) from branch to pull request - sync feature/usa-canada with develop, cut the stage branch, implement with an Opus agent, review with a fresh Fable agent, fix, check, open the PR, move the Trello card. Use when the owner says "start the next stage", "run stage B2", or asks to continue the USA/Canada plan.
---

# Run one US/Canada stage

The work of opening Jazu to the USA and Canada is split into small stages, each one pull request the
owner reviews. `plan.md` (next to this file) has the design, the stage tables, the owner's own setup
steps and the assumptions. Read it before the first stage of a session. `AGENTS.md` rules apply to
every step.

One stage per run. Stop after the pull request is open: the owner reviews and merges it, then asks
for the next one. Never start two stages at once, and never merge a stage PR yourself.

## 1. Pick the stage

- The stage is the one the owner named, else the first one in plan order whose Trello card is not
  yet in Testing or later. Board "Jazu", cards titled `US/CA · <id> — <name>`.
- If the previous stage's PR is still open, say so and stop.
- Read the card's comments: findings from earlier stages that this stage must fix are noted there.
- If the stage needs something from the owner that is not done (Google, Apple, Twilio or staging
  setup, see `plan.md`), say what is missing before writing code.

## 2. Branches

```
git fetch origin --prune
git checkout feature/usa-canada && git pull --ff-only
git merge --no-edit origin/develop && git push origin feature/usa-canada
git checkout -b usa-canada/<id>-<short-name>      # e.g. usa-canada/a3-no-fixed-zones
```

- Stage branches are `usa-canada/…`, not `feature/usa-canada/…` (git cannot hold both names).
- If `develop` took a migration number that an unmerged stage also uses, renumber the stage's
  migration; it has never run in production.
- Move the stage's Trello card to "In progress".

## 3. Implement (Opus agent)

Start one general-purpose subagent on the Opus model. It knows nothing of this session, so the
brief must carry:

- the background in two or three sentences and the stage's goal, in your own words;
- "survey the code yourself; this list may be incomplete" next to any list of sites from the plan,
  and "report every site found and what was done with it";
- the constraints: Kazakhstan behaves the same (and say how that was checked), smallest diff that
  does the stage, nothing from later stages, tests for both a KZ and a US case;
- working rules: commit on the stage branch, do not push, do not open a PR;
- the checks to run and how (section 5);
- what to report: files, commits, exact check results, what was not verified, what the other
  platforms must mirror (AGENTS rule 7).

A US or Canada test master is created with the test-only `country` field on sign-in, as
`backend/test/countries.test.ts` does. It is rejected in production.

## 4. Review (fresh Fable agent, medium effort)

Start a new general-purpose subagent on the Fable model with medium effort. Not a fork: it must
not see this conversation. Give it the diff (`git diff feature/usa-canada..<stage branch>`), what
the change is meant to do, and what to look for in priority order: any change to Kazakhstan
behaviour, the wrong country's rule applied or none, sites the change missed, SQL scoping and
migration safety, whether the tests would fail if the code were wrong, AGENTS rule violations.
Do not give it the implementing agent's conclusions. It reviews only: no edits, commits or pushes.

Then decide on each finding:

- a defect in this stage's scope goes back to the implementing agent (continue the same agent) as
  a new commit, with the checks rerun;
- a real problem that belongs to a later stage is written as a comment on that stage's Trello
  card and listed in the PR under "Known gap";
- nits that would grow the diff are left, and the PR says so.

## 5. Checks

- Backend: the local database needs a UTF-8 locale on this Mac:
  `LC_ALL=en_US.UTF-8 npm run db:start`, `LC_ALL=en_US.UTF-8 npm test`, then `npm run db:stop`.
- From the repo root: `tools/check.sh` (or `tools/check.sh backend|android|ios`). Rerun it yourself
  after the last commit; an agent's report is not proof.
- `backend/dist` is not cleaned between branches. A failing test with no source file on the branch
  is a stale compiled file in `dist/test`.
- Android and iOS UI stages are also run in the emulator or simulator, once as a KZ master and once
  as a US master.
- A check that could not run is reported as not run.

## 6. Pull request and Trello

- Push the stage branch and open a PR into `feature/usa-canada`, titled `US/CA <id>: <name>`.
- The body has: what changed, Kazakhstan behaviour and how it was checked, check results with
  numbers, the review outcome and what was fixed, known gaps, what was not verified, what the
  other platforms must mirror, and a line when the diff touches files `docs/security.md` lists
  for security review.
- Move the card to "Testing" and comment the PR link, plus anything that differs from the card's
  description (a migration number, an extra file).
- When the owner has merged the PR: move the card to "Ready to deploy" with a comment that it is
  in `feature/usa-canada` only.

## 7. Report and stop

Tell the owner: the PR link, what the stage does, check results, review outcome, known gaps, what
was not verified, and which stage is next. Then stop.

## Rules that are easy to break

- Secrets go into `deploy/.env` on the server and `backend/.env` locally, by the owner. A hook
  blocks agents from reading env files; do not work around it.
- `render.yaml`, `backend/staging/`, `Info-*.plist`, keys and certificates are touched only in the
  stages where the owner approved it (sign-in stages C4, E7, E8).
- Staging runs in fixed-code mode and never sends a real SMS; real-SMS checks run from a local
  backend with the owner present.
- The first day of the week follows the device in every country; everything else about Kazakhstan
  stays as it is.
