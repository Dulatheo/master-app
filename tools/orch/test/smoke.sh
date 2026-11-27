#!/usr/bin/env bash
# Runs orch end to end in throwaway repositories, with stub Claude, Codex, Copilot, gh and the
# security scanners (gitleaks, semgrep, npm).
# No network, no tokens. Exits non-zero on the first failed expectation.
set -euo pipefail

# The test sets every option it needs: drop the ones of the run that started it (orch checks run
# this test with the run's own ORCH_CURSOR_MODEL, ORCH_REVIEWERS and the rest).
while IFS= read -r name; do unset "$name"; done < <(compgen -e | grep '^ORCH_' || true)

ORCH=$(cd "$(dirname "$0")/.." && pwd)/orch
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }

# Stub Claude: tells the steps apart by the prompt. Edits greeting.txt when asked to implement or
# fix, returns the commit text on a schema call. STUB_DESIGN=1 makes the opinion ask for a design;
# STUB_SECRET=1 makes the implementation add a secret. Bug runs: the regression test is
# tests/regression.txt and the fix writes fixed.txt (see STUB_CHECKS below); STUB_RED=never never
# writes a reproducing test, second writes it on the second try. STUB_TOUCH_TESTS=1 makes the
# implementation change a test file.
cat > "$work/claude" <<'EOF'
#!/usr/bin/env bash
echo "CALL $*" >> "$STUB_DIR/claude-calls"
args=" $* "
prompt=$(cat)
# Like the real CLI, a session reports its running total: each call in it adds $0.02. A stream
# (--output-format stream-json) has one JSON object per line: a tool call, then the result.
answer() {
  echo 0.02 >> "$STUB_DIR/session-costs"
  case "$args" in *" stream-json "*)
    jq -cn --arg f "$PWD/greeting.txt" '{type: "assistant", message: {content: [{type: "tool_use", name: "Edit", input: {file_path: $f}}]}}' ;;
  esac
  jq -cn --arg r "$1" --argjson c "$(awk '{ s += $1 } END { print s }' "$STUB_DIR/session-costs")" \
    '{type: "result", subtype: "success", is_error: false, session_id: "stub-session", result: $r, total_cost_usd: $c}'
}
case " $* " in
  *" --json-schema "*)
    case "$prompt" in *"You are the security reviewer"*)
      printf '%s' "$prompt" > "$STUB_DIR/claude-security-prompt"
      if [ "${STUB_CLAUDE_SECURITY:-}" = no-findings ]; then
        jq -n '{type: "result", subtype: "success", is_error: false, session_id: "stub-check", result: "",
                total_cost_usd: 0.03, structured_output: {verdict: "changes", summary: "Which one?", findings: []}}'
        exit
      fi
      jq -n '{type: "result", subtype: "success", is_error: false, session_id: "stub-check", result: "",
              total_cost_usd: 0.03, structured_output: {verdict: "approve", summary: "fine",
              findings: [{severity: "low", file: "greeting.txt", line: null, title: "Claude low note", detail: "d"}]}}'
      exit ;;
    esac
    case "$prompt" in "You are the orchestrator"*)
      echo call >> "$STUB_DIR/decide-calls"
      n=$(wc -l < "$STUB_DIR/decide-calls" | tr -d ' ')
      printf '%s' "$prompt" > "$STUB_DIR/claude-decide-prompt-$n"
      action=continue; tasks='[]'
      t3='{"id": "t3", "title": "Part three", "brief": "Build part three.", "scenario": "'"${STUB_T3_SCENARIO:-quick}"'", "scope": ["greeting.txt"], "depends_on": ["t1"], "done_when": "Part three works"}'
      if [ "$n" = 1 ]; then
        case "${STUB_DECIDE:-continue}" in
          replan) action=replan; tasks="[$t3]" ;;
          drop) action=replan ;;
          stop) action=stop ;;
          bad-replan) action=replan; tasks='[{"id": "t1", "title": "Again", "brief": "b", "scenario": "quick", "scope": ["a"], "depends_on": [], "done_when": "d"}]' ;;
        esac
      fi
      jq -n --arg a "$action" --argjson t "$tasks" '{type: "result", subtype: "success", is_error: false, session_id: "stub-decide", result: "",
              total_cost_usd: 0.04, structured_output: {action: $a, reason: "Because.", decisions: ["The greeting is plain text"], tasks: $t}}'
      exit ;;
    esac
    case "$prompt" in "You are checking whether"*)
      echo call >> "$STUB_DIR/verdict-calls"
      n=$(wc -l < "$STUB_DIR/verdict-calls" | tr -d ' ')
      printf '%s' "$prompt" > "$STUB_DIR/claude-verdict-prompt-$n"
      fix='{"title": "Join the parts", "brief": "Make the parts fit.", "scope": ["greeting.txt"], "done_when": "They fit"}'
      met=true
      case "${STUB_VERDICT:-ok}:$n" in fix-once:1|fix-always:*) met=false ;; no-fix:*) met=false; fix=null ;; esac
      if [ "$met" = true ] && [ "${STUB_VERDICT:-ok}" != checks ]; then fix=null; fi
      jq -n --argjson m "$met" --argjson f "$fix" '{type: "result", subtype: "success", is_error: false, session_id: "stub-verdict", result: "",
              total_cost_usd: 0.05, structured_output: {goal_met: $m, summary: "Checked it.", missing: [], fix: $f}}'
      exit ;;
    esac
    case "$prompt" in "Write an English title"*)
      [ "${STUB_TITLE:-ok}" = ok ] || exit 1
      jq -n '{type: "result", subtype: "success", is_error: false, session_id: "stub-title", result: "",
              total_cost_usd: 0.01, structured_output: {title: "Add a greeting in Russian"}}'
      exit ;;
    esac
    case "$prompt" in "Copilot reviewed a pull request"*)
      printf '%s' "$prompt" > "$STUB_DIR/claude-copilot-reply-prompt"
      jq -n '{type: "result", subtype: "success", is_error: false, session_id: "stub-reply", result: "",
              total_cost_usd: 0.01, structured_output: {commit_title: "Address the Copilot review", commit_body: "",
              replies: [{finding: 1, fixed: true, reply: "Said it on the line."}, {finding: 2, fixed: false, reply: "The README stays."}]}}'
      exit ;;
    esac
    jq -n '{type: "result", subtype: "success", is_error: false, session_id: "stub-finish", result: "",
            total_cost_usd: 0.01, structured_output: {commit_title: "Add a greeting", commit_body: "",
            pr_title: "Add a greeting", pr_body: "## Summary\n- greeting"}}'
    exit ;;
esac
# An epic's plan with one JSON task list. STUB_EPIC=single gives one task; invalid never gives a
# valid list; invalid-once gives one only after the repair.
epic_plan() { # <kind> <title of the first task>
  local t1 t2 list
  t1=$(jq -cn --arg t "$2" '{id: "t1", title: $t, brief: "Build part one.", scenario: "quick", scope: ["greeting.txt"], depends_on: [], done_when: "Part one works"}')
  t2='{"id": "t2", "title": "Part | two", "brief": "Build part two.", "scenario": "quick", "scope": ["greeting.txt"], "depends_on": ["t1"], "done_when": "Part two works"}'
  case "$1" in
    single) list="{\"tasks\": [$t1]}" ;;
    invalid) list="{\"tasks\": [$t1, {\"id\": \"t2\", \"title\": \"Later\", \"brief\": \"b\", \"scenario\": \"quick\", \"scope\": [\"a\"], \"depends_on\": [\"t9\"], \"done_when\": \"d\"}]}" ;;
    *) list="{\"tasks\": [$t1, $t2]}" ;;
  esac
  case "$1" in
    narrow) list=$(printf '%s' "$list" | jq -c '.tasks[0].scope = ["other/"]') ;;
    prefix) list=$(printf '%s' "$list" | jq -c '.tasks[0].scope = ["greet"]') ;;
    folder) list=$(printf '%s' "$list" | jq -c '.tasks[].scope = ["./Tests/", "greeting.txt", "GreetingTests.swift"]') ;;
    wildcard) list=$(printf '%s' "$list" | jq -c '.tasks[0].scope = ["*.txt"]') ;;
    refactor) list=$(printf '%s' "$list" | jq -c '.tasks[].scenario = "refactor"') ;;
  esac
  printf '## Approach\n\nSplit it.\n\n## Tasks\n\n```json\n%s\n```\n\n## Risks\n\nNone.' "$list"
}
# A revision whose only task depends on a task that does not exist.
bad_pending_task() {
  printf '## Approach\n\nRevised.\n\n## Tasks\n\n```json\n{"tasks": [{"id": "t3", "title": "Later", "brief": "b", "scenario": "quick", "scope": ["a"], "depends_on": ["t9"], "done_when": "d"}]}\n```'
}
case "$prompt" in
  "Write the task breakdown"*)
    touch "$STUB_DIR/epic"
    printf '%s' "$prompt" > "$STUB_DIR/claude-epic-prompt"
    case "${STUB_EPIC:-valid}" in invalid*) answer "$(epic_plan invalid "Part one")" ;; *) answer "$(epic_plan "${STUB_EPIC:-valid}" "Part one")" ;; esac ;;
  "The task list in your plan is invalid"*)
    printf '%s' "$prompt" > "$STUB_DIR/claude-epic-repair-prompt"
    if [ "${STUB_REVISE_LIST:-}" = invalid ]; then answer "$(bad_pending_task)"; exit; fi
    if [ "${STUB_EPIC:-valid}" = invalid ]; then answer "$(epic_plan invalid "Part one")"; else answer "$(epic_plan valid "Part repaired")"; fi ;;
  "Revise the plan"*)
    echo call >> "$STUB_DIR/revise-calls"
    printf '%s' "$prompt" > "$STUB_DIR/claude-revise-prompt"
    # STUB_REVISE_LIST=invalid: the revision of a running epic is invalid, and so is its repair.
    if [ "${STUB_REVISE_LIST:-}" = invalid ]; then answer "$(bad_pending_task)"; exit; fi
    # Once tasks are done, the revision is the tasks it was given with the last title changed.
    # STUB_RETYPE=1 also retypes the done tasks in front of them, with damaged text.
    case "$prompt" in *'these tasks are done'*|*'These tasks are done'*)
      list=$(printf '%s\n' "$prompt" | sed -n '/^{/,/^}/p' | jq -c '.tasks[-1].title = "Fix revised"')
      if [ "${STUB_RETYPE:-0}" = 1 ]; then
        list=$(jq -c --argjson new "$list" '{tasks: ([.tasks[] | select(.status == "done") | del(.status, .run, .open, .decided) | .brief += " retyped \ufffd"] + $new.tasks)}' .orch/runs/*/epic/tasks.json)
      fi
      answer "$(printf '## Approach\n\nRevised.\n\n## Tasks\n\n```json\n%s\n```' "$list")"
      exit ;;
    esac
    if [ -e "$STUB_DIR/epic" ]; then answer "$(epic_plan valid "Part revised")"; exit; fi
    # STUB_REVISE=fail makes the revision fail, as a Claude error would.
    if [ "${STUB_REVISE:-ok}" = fail ]; then exit 1; fi
    answer "$(printf '## Approach\n\nPlan revised')" ;;
  "You will plan and build"*)
    echo call >> "$STUB_DIR/claude-opinions"
    if [ "${STUB_DESIGN:-0}" = 1 ]; then answer "$(printf 'I agree.\n\nDesign: needed — a new screen')"
    else answer "$(printf 'I agree.\n\nDesign: not needed — logic only')"; fi ;;
  "Write a prompt for Claude Design"*) answer "BRIEF for Claude Design" ;;
  "Write the implementation plan"*)
    printf '%s' "$prompt" > "$STUB_DIR/claude-plan-prompt"
    # STUB_LONG_CYRILLIC=1: a line of JSON over many of jq's 4095-byte read chunks. The text repeats
    # every 11 bytes, which does not divide 4095, so some chunk ends inside a two-byte letter.
    if [ "${STUB_LONG_CYRILLIC:-0}" = 1 ]; then answer "$(printf 'яяяяяa%.0s' {1..3000})"; exit; fi
    answer "$(printf '## Approach\n\nPlan v1')" ;;
  "Diagnose the bug"*)
    printf '%s' "$prompt" > "$STUB_DIR/claude-diagnose-prompt"
    answer "$(printf '## Root cause\n\nDiagnosis: greeting.txt has no greeting')" ;;
  "Write the plan for the refactoring"*)
    printf '%s' "$prompt" > "$STUB_DIR/claude-refactor-prompt"
    answer "$(printf '## Moves\n\nRefactor plan v1')" ;;
  "The diagnosis below is approved. Write only the regression test"*)
    mkdir -p tests
    if [ "${STUB_RED:-first}" = first ]; then echo test > tests/regression.txt; else echo weak >> tests/weak.txt; fi
    answer "Wrote the regression test." ;;
  "The checks did not show your regression test failing"*)
    if [ "${STUB_RED:-first}" = second ]; then echo test > tests/regression.txt; else echo weak >> tests/weak.txt; fi
    answer "Changed the regression test." ;;
  *)
    printf '%s' "$prompt" > "$STUB_DIR/claude-last-edit-prompt"
    echo hello >> greeting.txt
    if [ -f tests/regression.txt ]; then echo fixed > fixed.txt; fi
    if [ "${STUB_TOUCH_TESTS:-0}" = 1 ]; then mkdir -p Tests && echo changed >> Tests/fixture.json && echo changed >> GreetingTests.swift; fi
    if [ "${STUB_SECRET:-0}" = 1 ]; then echo "key = STUB-SECRET" >> greeting.txt; fi
    # STUB_ONE_FILE=1 also writes once.txt, the first time only: in an epic, only t1 changes it.
    if [ "${STUB_ONE_FILE:-0}" = 1 ] && [ ! -e once.txt ]; then echo once > once.txt; fi
    # STUB_COPILOT_SECRET=1 puts a secret into the fix of Copilot's findings only.
    case "${STUB_COPILOT_SECRET:-0} $prompt" in "1 Copilot reviewed the pull request"*) echo "key = STUB-SECRET" >> greeting.txt ;; esac
    # STUB_BIG=1 also writes a file larger than the diff limit in the prompts.
    if [ "${STUB_BIG:-0}" = 1 ]; then head -c 300000 /dev/zero | tr '\0' x | fold -w 100 > big.txt; fi
    answer "Added a greeting." ;;
esac
EOF

# Stub Codex: answers by the schema it is given. Reviews: STUB_REVIEW=fix-once asks for one
# change, then approves; always-high never approves. Architecture reviews: STUB_ARCH=changes-once
# asks for one change; high always reports a high finding. Security reviews (the review schema with
# the security prompt): STUB_SECURITY=high-once reports one high finding, then a medium one.
# Prompts and -i images are kept for the assertions.
cat > "$work/codex" <<'EOF'
#!/usr/bin/env bash
prompt=$(cat)
ARGS="$*"
# STUB_CODEX_FAIL=limit fails every call on the usage limit, other fails it on something else.
# Like the real CLI, it first echoes the prompt into its log.
case "${STUB_CODEX_FAIL:-}" in
  limit) echo call >> "$STUB_DIR/codex-failed"; printf 'user\n%s\n' "$prompt" >&2; echo "ERROR: You've hit your usage limit. Try again at 2:07 PM." >&2; exit 1 ;;
  other) echo call >> "$STUB_DIR/codex-failed"; printf 'user\n%s\n' "$prompt" >&2; echo "ERROR: stream disconnected" >&2; exit 1 ;;
esac
while [ $# -gt 0 ]; do
  case "$1" in
    -o) out=$2 ;;
    --output-schema) schema=$(basename "$2" .json) ;;
    -i) echo "$2" >> "$STUB_DIR/codex-images" ;;
  esac
  shift
done
case "$prompt" in *"You are the security reviewer"*) schema=security ;; esac
echo "$schema" >> "$STUB_DIR/codex-calls"
echo "$schema $ARGS" >> "$STUB_DIR/codex-args"
# With --json, the real CLI streams its events: here, one command it runs.
case " $ARGS " in *" --json "*) jq -cn '{type: "item.started", item: {type: "command_execution", command: "/bin/zsh -lc \u0027git diff\u0027"}}' ;; esac
calls=$(grep -c "^$schema\$" "$STUB_DIR/codex-calls")
case "$schema" in
  arch-review)
    printf '%s' "$prompt" > "$STUB_DIR/codex-arch-prompt-$calls"
    if [ "${STUB_ARCH:-approve}" = high ]; then
      jq -n '{verdict: "changes", summary: "broken", findings: [{severity: "high", title: "Wrong layer", detail: "Not in AppState."}]}' > "$out"
    elif [ "${STUB_ARCH:-approve}" = changes-once ] && [ "$calls" = 1 ]; then
      jq -n '{verdict: "changes", summary: "gap", findings: [{severity: "medium", title: "Missing test", detail: "Add a test."}]}' > "$out"
    else
      jq -n '{verdict: "approve", summary: "fine", findings: []}' > "$out"
    fi ;;
  review)
    printf '%s' "$prompt" > "$STUB_DIR/codex-prompt-$((calls - 1))"
    finding='{severity: $s, file: "greeting.txt", line: 1, title: "Say it twice", detail: "One hello is not enough."}'
    if [ "$STUB_REVIEW" = no-findings ]; then
      jq -n '{verdict: "changes", summary: "Which review do you want?", findings: []}' > "$out"
    elif [ "$STUB_REVIEW" = always-high ]; then
      jq -n --arg s high "{verdict: \"changes\", summary: \"no\", findings: [$finding]}" > "$out"
    elif [ "$calls" = 1 ]; then
      jq -n --arg s medium "{verdict: \"changes\", summary: \"almost\", findings: [$finding]}" > "$out"
    else
      jq -n '{verdict: "approve", summary: "fine", findings: []}' > "$out"
    fi ;;
  security)
    printf '%s' "$prompt" > "$STUB_DIR/codex-security-prompt-$calls"
    finding='{severity: $s, file: "greeting.txt", line: 1, title: "Greets strangers", detail: "Check who it is."}'
    if [ "${STUB_SECURITY:-approve}" = high-once ] && [ "$calls" = 1 ]; then
      jq -n --arg s high "{verdict: \"changes\", summary: \"no\", findings: [$finding]}" > "$out"
    else
      jq -n --arg s medium "{verdict: \"approve\", summary: \"ok\", findings: [$finding]}" > "$out"
    fi ;;
esac
EOF

# Stub Cursor CLI: keeps its arguments and prompts, streams a read, answers an approval with its JSON inside prose:
# the first call in a code fence, later ones glued to a sentence on the same line, as Grok does.
# STUB_CURSOR_EDIT=1 makes it edit a file, which it must not; STUB_CURSOR_FAIL=limit fails every
# call on its usage limit.
cat > "$work/cursor" <<'EOF'
#!/usr/bin/env bash
echo "$*" >> "$STUB_DIR/cursor-calls"
n=$(wc -l < "$STUB_DIR/cursor-calls" | tr -d ' ')
cat > "$STUB_DIR/cursor-prompt-$n"
if [ "${STUB_CURSOR_FAIL:-}" = limit ]; then echo "You've hit your usage limit" >&2; exit 1; fi
if [ "${STUB_CURSOR_EDIT:-0}" = 1 ]; then echo edited >> README.md; fi
answer='{"verdict": "approve", "summary": "fine", "findings": []}'
if [ "$n" = 1 ]; then text=$(printf 'Looks good.\n```json\n%s\n```' "$answer"); else text="I checked the diff.$answer"; fi
# stream-json: a tool call, then the result.
jq -cn --arg p "$PWD/greeting.txt" '{type: "tool_call", subtype: "started", tool_call: {readToolCall: {args: {path: $p}}}}'
jq -cn --arg text "$text" '{type: "result", subtype: "success", is_error: false, result: $text}'
EOF

# Stub Gemini CLI: keeps its arguments and prompts (from stdin), answers an approval inside prose
# in the "response" of its JSON output. STUB_GEMINI_EDIT=1 makes it edit a file, which it must not;
# STUB_GEMINI_FAIL=limit fails every call on its quota as the real one does.
cat > "$work/gemini" <<'EOF'
#!/usr/bin/env bash
echo "$*" >> "$STUB_DIR/gemini-calls"
n=$(wc -l < "$STUB_DIR/gemini-calls" | tr -d ' ')
cat > "$STUB_DIR/gemini-prompt-$n"
if [ "${STUB_GEMINI_FAIL:-}" = limit ]; then
  jq -cn '{error: {type: "Error", message: "Quota exceeded for quota metric: 429 RESOURCE_EXHAUSTED", code: 429}}'
  exit 1
fi
if [ "${STUB_GEMINI_EDIT:-0}" = 1 ]; then echo edited >> README.md; fi
jq -cn '{response: "Here is my review:\n```json\n{\"verdict\": \"approve\", \"summary\": \"fine\", \"findings\": []}\n```", stats: {}}'
EOF

# Stub gitleaks: reports every input line with STUB-SECRET, by line number like the real one.
cat > "$work/gitleaks" <<'EOF'
#!/usr/bin/env bash
while [ $# -gt 0 ]; do [ "$1" = --report-path ] && out=$2; shift; done
grep -n 'STUB-SECRET' | cut -d: -f1 | jq -R '{RuleID: "stub-secret", StartLine: tonumber, Match: "REDACTED"}' \
  | jq -s . > "$out" || true
EOF

# Stub semgrep: keeps its arguments; STUB_SEMGREP=error-once reports one ERROR finding on the first
# call, warning always reports a WARNING one, offline fails whenever registry rules are asked for.
cat > "$work/semgrep" <<'EOF'
#!/usr/bin/env bash
echo "$*" >> "$STUB_DIR/semgrep-calls"
case "${STUB_SEMGREP:-none} $*" in "offline "*"--config p/"*) echo "cannot fetch p/typescript" >&2; exit 2 ;; esac
while [ $# -gt 0 ]; do [ "$1" = -o ] && out=$2; shift; done
calls=$(wc -l < "$STUB_DIR/semgrep-calls" | tr -d ' ')
result() { jq -n --arg s "$1" '{path: "greeting.txt", start: {line: 1}, check_id: "tools.orch.semgrep.stub-rule",
  extra: {severity: $s, message: "Stub\n  finding"}}'; }
case "${STUB_SEMGREP:-none}" in
  error-once) if [ "$calls" = 1 ]; then result ERROR; fi ;;
  warning) result WARNING ;;
esac | jq -s '{results: ., errors: []}' > "$out"
EOF

# Stub npm: npm audit with STUB_AUDIT high vulnerabilities (default 0).
cat > "$work/npm" <<'EOF'
#!/usr/bin/env bash
jq -n --argjson h "${STUB_AUDIT:-0}" '{metadata: {vulnerabilities: {high: $h, critical: 0}}}'
EOF

# Stub Copilot: wraps its JSON in prose and a code fence, as a chat model may. The first review
# has two findings, later ones none; STUB_COPILOT=always keeps the findings in every review, and
# duplicate reports the same line finding twice.
cat > "$work/copilot" <<'EOF'
#!/usr/bin/env bash
echo call >> "$STUB_DIR/copilot-calls"
printf '%s' "$2" > "$STUB_DIR/copilot-prompt"
if [ "${STUB_COPILOT:-once}" = no-findings ]; then
  printf '%s\n' '{"verdict": "changes", "summary": "Which one?", "findings": []}'
  exit
fi
if [ "${STUB_COPILOT:-once}" = duplicate ]; then
  finding='{"severity": "medium", "file": "greeting.txt", "line": 1, "title": "Same note", "detail": "Twice."}'
  printf '{"verdict": "changes", "summary": "twice", "findings": [%s, %s]}\n' "$finding" "$finding"
  exit
fi
if [ "${STUB_COPILOT:-once}" = once ] && [ "$(wc -l < "$STUB_DIR/copilot-calls" | tr -d ' ')" -gt 1 ]; then
  printf '%s\n' '{"verdict": "approve", "summary": "fine", "findings": []}'
  exit
fi
printf 'Here is the review:\n```json\n%s\n```\n' '{"verdict": "changes", "summary": "two notes",
  "findings": [{"severity": "medium", "file": "greeting.txt", "line": 1, "title": "Inline note", "detail": "On a line."},
               {"severity": "low", "file": "README.md", "line": null, "title": "General note", "detail": "Not on a line."}]}'
EOF

# Stub gh: prints a PR diff and stores each posted review as posted-<n>.json with the id 500+n, its
# line comments numbered from 600; STUB_REJECT_LINES=1 rejects line comments. Replies to a comment
# land in replies.jsonl, PR conversation comments in pr-comments.jsonl.
# Issue #12: its description in issue-body.md, its comments in comments.jsonl (orch's and the
# ones a test adds with comment), from the account "tester". The PR body lands in pr-body.md.
cat > "$work/gh" <<'EOF'
#!/usr/bin/env bash
file_arg() { while [ $# -gt 0 ]; do [ "$1" = --body-file ] && cat "$2"; shift; done; }
title_arg() { while [ $# -gt 0 ]; do [ "$1" = --title ] && printf '%s' "$2"; shift; done; }
case "$1 $2" in
  "issue create") file_arg "$@" > "$STUB_DIR/issue-body.md"; title_arg "$@" > "$STUB_DIR/issue-title"; echo "https://github.com/o/r/issues/12" ;;
  "issue edit") file_arg "$@" > "$STUB_DIR/issue-body.md" ;;
  "issue close") echo "$*" > "$STUB_DIR/issue-closed" ;;
  "api user") echo tester ;;
  "api repos/{owner}/{repo}/issues/12/comments")
    id=$((100 + $(cat "$STUB_DIR/comments.jsonl" 2>/dev/null | wc -l)))
    jq -c --argjson id "$id" '{id: $id, user: {login: "tester"}, body}' >> "$STUB_DIR/comments.jsonl"
    echo "$id" ;;
  "api repos/{owner}/{repo}/issues/12/comments?per_page=100") jq -s . "$STUB_DIR/comments.jsonl" 2>/dev/null || echo '[]' ;;
  "pr create") file_arg "$@" > "$STUB_DIR/pr-body.md"; echo "https://github.com/o/r/pull/7" ;;
  "pr diff")
    printf 'diff --git a/greeting.txt b/greeting.txt\n+hello\n'
    # STUB_PR_DIFF_BYTES adds that many bytes of diff.
    if [ -n "${STUB_PR_DIFF_BYTES:-}" ]; then head -c "$STUB_PR_DIFF_BYTES" /dev/zero | tr '\0' x | fold -w 100 | sed 's/^/+/'; fi ;;
  "api repos/{owner}/{repo}/pulls/7/reviews")
    while [ $# -gt 0 ]; do [ "$1" = --input ] && input=$2; shift; done
    n=$(ls "$STUB_DIR" | grep -c posted || true)
    cp "$input" "$STUB_DIR/posted-$n.json"
    if [ "${STUB_REJECT_LINES:-0}" = 1 ] && jq -e '(.comments // []) | length > 0' "$input" >/dev/null; then exit 1; fi
    echo $((500 + n)) ;;
  "api repos/{owner}/{repo}/pulls/7/reviews/"*/comments)
    n=${2#*/reviews/}; n=$((${n%%/*} - 500))
    jq '[(.comments // []) | to_entries[] | {id: (600 + .key), path: .value.path, line: .value.line, body: .value.body}]' "$STUB_DIR/posted-$n.json" ;;
  "api repos/{owner}/{repo}/pulls/7/comments/"*/replies)
    id=${2#*/comments/}; jq -c --arg id "${id%%/*}" '{to: $id, body}' >> "$STUB_DIR/replies.jsonl" ;;
  "api repos/{owner}/{repo}/issues/7/comments") jq -c '{body}' >> "$STUB_DIR/pr-comments.jsonl" ;;
  *) echo "unexpected gh call: $*" >&2; exit 1 ;;
esac
EOF
# Stub caffeinate: records its arguments instead of keeping the Mac awake.
cat > "$work/caffeinate" <<'EOF'
#!/usr/bin/env bash
echo "$*" >> "$STUB_DIR/caffeinate-calls"
EOF
chmod +x "$work/claude" "$work/codex" "$work/cursor" "$work/gemini" "$work/copilot" "$work/gh" "$work/gitleaks" "$work/semgrep" "$work/npm" "$work/caffeinate"

new_repo() { # <name>: a repository with one commit on main
  local repo="$work/$1"
  git init -q -b main "$repo"
  (cd "$repo" && git config user.email test@example.com && git config user.name Test \
    && echo "# test" > README.md && git add README.md && git commit -q -m init)
  echo "$repo"
}

orch_in() { # <repo> <orch args...>: runs orch there with the stubs and no terminal, from main
  # (STUB_BASE sets ORCH_BASE; empty leaves orch its own default)
  local repo=$1; shift
  mkdir -p "$repo.stub"
  (cd "$repo" && STUB_DIR="$repo.stub" STUB_REVIEW=${STUB_REVIEW:-fix-once} ORCH_NO_TTY=${STUB_NO_TTY:-1} \
    ORCH_CLAUDE="$work/claude" ORCH_CODEX="$work/codex" ORCH_GITLEAKS="$work/gitleaks" ORCH_SEMGREP="$work/semgrep" \
    ORCH_NPM="$work/npm" ORCH_GH="$work/gh" ORCH_COPILOT="$work/copilot" ORCH_CURSOR="$work/cursor" ORCH_GEMINI="$work/gemini" ORCH_ISSUE=${STUB_ISSUE:-0} ORCH_POLL_SECONDS=1 \
    ORCH_CAFFEINATE="$work/caffeinate" ORCH_JUNIT_DIRS="$repo.stub/reports" ORCH_BASE=${STUB_BASE-main} \
    ORCH_CHECKS_CMD=${STUB_CHECKS:-true} "$ORCH" "$@")
}

run_orch() { # <repo> <stub-review> [orch args...]: a quick run
  local repo=$1 review=$2; shift 2
  STUB_REVIEW=$review orch_in "$repo" quick "Add a greeting" --no-pr "$@"
}

run_id() { ls "$1/.orch/runs"; }

# 1. One review round asks for a fix; the fix is reviewed and committed.
repo=$(new_repo happy)
run_orch "$repo" fix-once 2> "$work/happy.log" || { cat "$work/happy.log"; fail "the happy path did not finish"; }
cd "$repo"
branch=$(git branch --show-current)
case "$branch" in orch/*-quick-add-a-greeting) ;; *) fail "unexpected branch $branch" ;; esac
[ "$(git log -1 --format=%s)" = "Add a greeting" ] || fail "the commit title is not Claude's"
git log -1 --format=%B | grep -q '^Co-Authored-By: Claude' || fail "the commit has no co-author line"
[ "$(git show HEAD:greeting.txt)" = "$(printf 'hello\nhello')" ] || fail "the fix round was not committed"
[ -z "$(git status --porcelain)" ] || fail "the run left uncommitted changes"
grep -qE '^-i -w [0-9]+$' "$repo.stub/caffeinate-calls" || fail "the run did not keep the Mac awake for its lifetime"
[ "$(grep -c "^CALL" "$repo.stub/claude-calls")" = 3 ] || fail "expected implement, fix and finish calls"
grep '^CALL' "$repo.stub/claude-calls" | sed -n 2p | grep -q -- '--resume stub-session' || fail "the fix did not resume the session"
grep '^CALL' "$repo.stub/claude-calls" | sed -n 1p | grep -q -- '--model sonnet' || fail "implement does not default to Sonnet"
finish_call=$(grep '^CALL' "$repo.stub/claude-calls" | sed -n 3p)
case "$finish_call" in *--resume*) fail "the commit text resumed the implementation session" ;; esac
case "$finish_call" in *"--model haiku"*) ;; *) fail "the commit text does not use Haiku" ;; esac
grep -q 'greeting.txt *| *2 ++' "$repo/.orch/runs/"*/finish.prompt.md || fail "the commit text prompt has no list of changed files"
! grep -q '^+hello' "$repo/.orch/runs/"*/finish.prompt.md || fail "the commit text prompt has the diff"
grep -q 'Added a greeting' "$repo/.orch/runs/"*/finish.prompt.md || fail "the commit text prompt has no implementer summary"
grep -q 'Claude at API prices: \$0.05;' "$work/happy.log" || fail "the cost is not implement + fix + finish: $(grep -o 'API prices: [^;]*' "$work/happy.log")"
grep -q 'greeting.txt' "$repo.stub/codex-prompt-0" || fail "the review prompt has no diff of the new file"
# A new file is all in its diff; a modified one also comes in full, so the reviewer need not open it.
! grep -q '## Changed files in full' "$repo.stub/codex-prompt-0" || fail "a new file was repeated in full"
sed -n '/^## Changed files in full$/,$p' "$repo.stub/codex-prompt-1" | grep -q '^### greeting.txt$' \
  && grep -A 4 '^### greeting.txt$' "$repo.stub/codex-prompt-1" | grep -qx 'hello' \
  || fail "the second review did not get the modified file in full"
grep -q -- '--output-format stream-json --verbose' "$repo.stub/claude-calls" || fail "Claude does not stream its tool calls"
grep -q '\]   edit greeting.txt$' "$work/happy.log" || fail "the log does not show Claude's edits"
grep -A1 'codex: review-0$' "$work/happy.log" | grep -q '\]   run git diff$' || fail "the log does not show Codex's commands"
grep -q '\]   \[medium\] Say it twice (greeting.txt:1)$' "$work/happy.log" || fail "the log does not show the review findings"
grep -A1 'fix round 1 changed:$' "$work/happy.log" | grep -q 'greeting.txt | 1 +' || fail "the log does not show what the fix round changed"
grep -q 'Say it twice' "$repo.stub/codex-prompt-1" || fail "the second review does not see the previous findings"
# The re-review only checks the fixes, so it runs with less reasoning; the first one does not.
! sed -n 1p "$repo.stub/codex-args" | grep -q 'model_reasoning_effort' \
  && sed -n 2p "$repo.stub/codex-args" | grep -q -- '-c model_reasoning_effort=low' || fail "the re-review did not run with low effort: $(cat "$repo.stub/codex-args")"
grep -q 'Changes since the previous review' "$repo.stub/codex-prompt-1" && grep -q '^+hello' "$repo.stub/codex-prompt-1" \
  && ! grep -q 'new file mode' "$repo.stub/codex-prompt-1" || fail "the second review does not get only the changes since the first"
grep -q 'greeting.txt *| *2 ++' "$repo.stub/codex-prompt-1" || fail "the second review does not list the changed files"
security="$repo/.orch/runs/$(run_id "$repo")/security.md"
grep -q 'gitleaks: no secrets' "$security" && grep -q 'security review: skipped' "$security" \
  || fail "the security step did not run, or reviewed a change with no sensitive path"
! grep -q security "$repo.stub/codex-calls" || fail "Codex reviewed security with no sensitive path changed"
grep -q -- "--baseline-commit $(git rev-parse main) .*greeting.txt" "$repo.stub/semgrep-calls" \
  || fail "semgrep did not scan the changed file against the base"
cd "$work"

# 1b. Cost per step: the difference within a session, the whole total for a new one, even a
# total above the previous session's.
costs=$(cd "$work" && mkdir -p cost-run && (RUN_DIR="$work/cost-run"
  eval "$(sed -n '/^session_cost()/,/^}/p' "$(dirname "$ORCH")/lib/agents.sh")"
  for answer in 'a 0.02' 'a 0.05' 'b 0.10'; do
    set -- $answer; jq -n --arg s "$1" --argjson c "$2" '{session_id: $s, total_cost_usd: $c}' > answer.json
    session_cost answer.json
  done; tr '\n' ' ' < "$RUN_DIR/costs"))
[ "$costs" = "0.020000 0.030000 0.100000 " ] || fail "unexpected step costs: $costs"

# 1c. Code that fails its checks is not reviewed: the fix round gets the failing checks only, and
# the review comes once they pass.
repo=$(new_repo redchecks)
# The failing check writes a JUnit report, as Gradle does, and prints no test names.
junit='<testsuite><testcase classname="kz.Greeting" name="saysHelloTwice"><failure message="m">java.lang.AssertionError: expected 2 lines
	at kz.Greeting.saysHelloTwice(GreetingTest.kt:12)</failure></testcase><testcase classname="kz.Greeting" name="passes"/></testsuite>'
STUB_CHECKS='[ "$(wc -l < greeting.txt)" -ge 2 ] || { mkdir -p "$STUB_DIR/reports/test-results" && printf "%s" "$JUNIT" > "$STUB_DIR/reports/test-results/TEST-kz.Greeting.xml"; echo "1 test failed"; false; }' \
  JUNIT=$junit run_orch "$repo" fix-once 2> "$work/redchecks.log" \
  || { cat "$work/redchecks.log"; fail "the run with failing checks did not finish"; }
run="$repo/.orch/runs/$(run_id "$repo")"
[ ! -e "$run/review-0.json" ] && [ "$(grep -c '^review$' "$repo.stub/codex-calls")" = 2 ] \
  || fail "code with failing checks was reviewed: $(tr '\n' ' ' < "$repo.stub/codex-calls")"
grep -q 'Failing checks' "$run/fix-1.prompt.md" && ! grep -q 'Review findings' "$run/fix-1.prompt.md" \
  || fail "the fix of failing checks got review findings"
sed -n '/^Failed tests, from the test reports:$/,/^Last lines/p' "$run/fix-1.prompt.md" > "$work/failed-section.txt"
grep -q '^- kz.Greeting.saysHelloTwice$' "$work/failed-section.txt" && grep -q 'AssertionError: expected 2 lines' "$work/failed-section.txt" \
  && grep -q 'GreetingTest.kt:12' "$work/failed-section.txt" && ! grep -q 'kz.Greeting.passes' "$run/fix-1.prompt.md" \
  || fail "the fix prompt does not name the failed test and its failure: $(cat "$run/fix-1.prompt.md")"
grep -q 'kz.Greeting.saysHelloTwice' "$run/checks-0.log" || fail "the check log does not name the failed test"
grep -q '\]   failed: checks$' "$work/redchecks.log" && grep -q '\]   test: kz.Greeting.saysHelloTwice$' "$work/redchecks.log" \
  || fail "the log does not name the failed check and test"
grep -q 'new file mode' "$repo.stub/codex-prompt-0" && ! grep -q 'Previous findings' "$repo.stub/codex-prompt-0" \
  || fail "the first review after failing checks did not get the whole diff"
grep -q 'Changes since the previous review' "$repo.stub/codex-prompt-1" || fail "the second review did not get only the new changes"

# A modified file over ORCH_REVIEW_FILES_LIMIT gets a wider diff instead.
repo=$(new_repo fullfiles)
ORCH_CODEX_MODEL=full-model ORCH_REVIEW_ROUNDS_MODEL=light-model ORCH_REVIEW_ROUNDS_EFFORT= \
  ORCH_REVIEW_FILES_LIMIT=3 ORCH_REVIEW_CONTEXT_LINES=7 run_orch "$repo" fix-once 2> "$work/fullfiles.log" || { cat "$work/fullfiles.log"; fail "the run with a small file limit did not finish"; }
! grep -q '^### greeting.txt$' "$repo.stub/codex-prompt-1" && grep -q 'diff above has 7 lines of context' "$repo.stub/codex-prompt-1" \
  && grep -q '^- greeting.txt$' "$repo.stub/codex-prompt-1" || fail "a file over the limit was not left to its wider diff"
sed -n 1p "$repo.stub/codex-args" | grep -q -- '-m full-model' && sed -n 2p "$repo.stub/codex-args" | grep -q -- '-m light-model' \
  && ! grep -q 'model_reasoning_effort' "$repo.stub/codex-args" || fail "ORCH_REVIEW_ROUNDS_MODEL or an empty effort was not applied: $(cat "$repo.stub/codex-args")"

# 2. A high finding that survives every round stops the run without a commit.
repo=$(new_repo blocked)
set +e; run_orch "$repo" always-high --rounds 1 2> "$work/blocked.log"; status=$?; set -e
[ $status = 2 ] || { cat "$work/blocked.log"; fail "expected exit 2 for an open high finding, got $status"; }
[ "$(git -C "$repo" rev-list --count HEAD)" = 1 ] || fail "a blocked run must not commit"
[ -n "$(git -C "$repo" status --porcelain)" ] || fail "a blocked run must leave its changes for a human"

# 3. A dirty working tree is refused before anything runs.
repo=$(new_repo dirty)
echo change >> "$repo/README.md"
set +e; run_orch "$repo" fix-once 2> "$work/dirty.log"; status=$?; set -e
[ $status = 1 ] && grep -q 'uncommitted changes' "$work/dirty.log" || fail "a dirty tree was not refused"
[ ! -e "$repo.stub/claude-calls" ] || fail "an agent ran on a dirty tree"

# 4. A diff over the prompt limit is cut with a note instead of failing the run.
repo=$(new_repo big)
STUB_BIG=1 run_orch "$repo" fix-once 2> "$work/big.log" || { cat "$work/big.log"; fail "a large diff failed the run"; }
[ "$(wc -c < "$repo/.orch/runs/"*/finish.prompt.md)" -lt 20000 ] || fail "the commit text prompt carries the large diff"
grep -q 'diff cut at 200000 characters' "$repo/.orch/runs/"*/review-0.prompt.md || fail "the review prompt does not say the diff was cut"

# 5. review-pr posts Copilot's findings: line comments where possible, the rest in the body.
review_pr() { # <name> [env...]
  local repo; repo=$(new_repo "$1"); shift
  mkdir -p "$repo.stub"
  (cd "$repo" && env STUB_DIR="$repo.stub" ORCH_COPILOT="$work/copilot" ORCH_GH="$work/gh" "$@" \
    "$ORCH" review-pr 7) 2> "$work/review.log" || { cat "$work/review.log" >&2; fail "review-pr failed"; }
  echo "$repo.stub"
}
stub=$(review_pr review)
jq -e '.event == "COMMENT" and (.comments | length == 1) and .comments[0].path == "greeting.txt"
  and .comments[0].line == 1 and (.body | contains("General note")) and (.body | contains("Inline note") | not)' \
  "$stub/posted-0.json" >/dev/null || fail "the review was not split into a line comment and a body"
stub=$(review_pr bigpr STUB_PR_DIFF_BYTES=300000)
prompt=$(ls "$work/bigpr/.orch/runs/"*/copilot-review.prompt.md)
[ "$(wc -c < "$prompt")" -lt 210000 ] && grep -q 'diff cut at 200000 bytes' "$prompt" || fail "a large PR diff was not cut for Copilot"
stub=$(review_pr rejected STUB_REJECT_LINES=1)
jq -e '(.comments == null) and (.body | contains("Inline note")) and (.body | contains("greeting.txt:1"))' \
  "$stub/posted-1.json" >/dev/null || fail "a rejected line comment did not fall back to the body"

# 6. feature without a design: opinions, a plan the architecture review sends back once, the
# revised plan approved by --approve-plan, then the usual review rounds and the commit.
repo=$(new_repo feature)
STUB_ARCH=changes-once orch_in "$repo" feature "Add a greeting" --no-design --approve-plan --no-pr 2> "$work/feature.log" \
  || { cat "$work/feature.log"; fail "the feature run did not finish"; }
grep -A1 'review of plan v1: changes$' "$work/feature.log" | grep -q '\]   \[medium\] Missing test$' || fail "the log does not show the plan review's findings"
run="$repo/.orch/runs/$(run_id "$repo")"
[ "$(git -C "$repo" log -1 --format=%s)" = "Add a greeting" ] || fail "the feature run did not commit"
[ "$(tr '\n' ' ' < "$repo.stub/codex-calls")" = "arch-review arch-review review review " ] \
  || fail "unexpected Codex steps: $(tr '\n' ' ' < "$repo.stub/codex-calls")"
[ "$(grep -c '^CALL' "$repo.stub/claude-calls")" = 6 ] || fail "expected opinion, plan, revision, implement, fix and finish calls"
opinion_call=$(grep '^CALL' "$repo.stub/claude-calls" | sed -n 1p)
case "$opinion_call" in *"--permission-mode default"*) ;; *) fail "the opinion step may edit files" ;; esac
case "$opinion_call" in *"--model opus"*) ;; *) fail "the opinion step does not default to Opus" ;; esac
grep '^CALL' "$repo.stub/claude-calls" | sed -n 4p | grep -q -- '--model sonnet' || fail "implementing the plan does not use Sonnet"
case "$opinion_call" in *--resume*) fail "the opinion step resumed a session" ;; esac
grep '^CALL' "$repo.stub/claude-calls" | sed -n 2p | grep -q -- '--resume stub-session' || fail "the plan did not resume the opinion session"
implement_call=$(grep '^CALL' "$repo.stub/claude-calls" | sed -n 4p)
case "$implement_call" in *--resume*) fail "implementing the plan resumed the planning session" ;; esac
case "$implement_call" in *"--permission-mode acceptEdits"*) ;; *) fail "implementing the plan may not edit" ;; esac
grep '^CALL' "$repo.stub/claude-calls" | sed -n 5p | grep -q -- '--resume stub-session' || fail "the fix did not resume the implementation session"
grep -q 'Add a greeting' "$run/implement-plan.prompt.md" || fail "the implementation prompt lacks the task"
grep -q 'Missing test' "$run/plan-2.prompt.md" || fail "the revision did not get the architecture findings"
grep -q 'Plan revised' "$run/plan.md" && grep -q 'Plan revised' "$run/implement-plan.prompt.md" \
  || fail "the revised plan is not the one implemented"
grep -q 'Plan revised' "$repo.stub/codex-prompt-0" || fail "the code review does not see the plan"
[ ! -d "$run/design" ] || fail "--no-design still made a design folder"

# 7. feature with a design: Claude asks for one, the run pauses for it, resumes with a zip, pauses
# for the plan approval (no terminal), and finishes after resume --approve-plan.
repo=$(new_repo designed)
set +e; STUB_DESIGN=1 orch_in "$repo" feature "Add a greeting screen" --no-pr 2> "$work/design.log"; status=$?; set -e
[ $status = 3 ] || { cat "$work/design.log"; fail "expected a pause for the design, got $status"; }
id=$(run_id "$repo"); run="$repo/.orch/runs/$id"
grep -q 'BRIEF for Claude Design' "$run/design-brief.md" || fail "no Claude Design prompt"
grep -q "resume $id --design" "$work/design.log" || fail "the pause does not say how to resume"
python3 - "$work/design.zip" <<'EOF'
import sys, zipfile
with zipfile.ZipFile(sys.argv[1], "w") as z:
    z.writestr("screens/greeting-empty.png", b"\x89PNG fake")
    z.writestr("notes.md", "notes")
    z.writestr("run.sh", "echo should not be unpacked")
    z.writestr("__MACOSX/screens/._greeting-empty.png", b"junk")
EOF
set +e; orch_in "$repo" resume "$id" --design "$work/design.zip" 2> "$work/design2.log"; status=$?; set -e
[ $status = 3 ] || { cat "$work/design2.log"; fail "expected a pause for the plan approval, got $status"; }
[ -f "$run/design/screens/greeting-empty.png" ] && [ -f "$run/design/notes.md" ] || fail "the design was not unpacked"
[ ! -e "$run/design/run.sh" ] && [ ! -e "$run/design/__MACOSX" ] || fail "unwanted files were unpacked"
grep -q 'greeting-empty.png' "$repo.stub/claude-plan-prompt" || fail "the plan prompt does not list the design"
grep -q 'design/screens/greeting-empty.png' "$repo.stub/codex-images" || fail "the architecture review did not get the image"
orch_in "$repo" resume "$id" --approve-plan 2> "$work/design3.log" || { cat "$work/design3.log"; fail "the resumed run did not finish"; }
[ "$(git -C "$repo" log -1 --format=%s)" = "Add a greeting" ] || fail "the resumed run did not commit"
[ "$(wc -l < "$repo.stub/claude-opinions" | tr -d ' ')" = 1 ] || fail "resume repeated finished steps"

# 8. A zip with a path outside its folder is refused before anything is unpacked.
repo=$(new_repo evil)
python3 - "$work/evil.zip" <<'EOF'
import sys, zipfile
with zipfile.ZipFile(sys.argv[1], "w") as z:
    z.writestr("../evil.png", b"x")
EOF
set +e; orch_in "$repo" feature "Add a greeting screen" --design "$work/evil.zip" --no-pr 2> "$work/evil.log"; status=$?; set -e
[ $status = 1 ] && grep -q 'outside its own folder' "$work/evil.log" || { cat "$work/evil.log"; fail "an unsafe zip was not refused"; }
[ -z "$(find "$repo/.orch" -name evil.png)" ] || fail "an unsafe zip entry was unpacked"

# 9. A zip that declares more than the size limit is refused before anything is written.
repo=$(new_repo bomb)
python3 - "$work/bomb.zip" <<'EOF'
import sys, zipfile
with zipfile.ZipFile(sys.argv[1], "w", zipfile.ZIP_DEFLATED) as z:
    z.writestr("huge.png", b"\0" * (60 * 1024 * 1024))
EOF
set +e; orch_in "$repo" feature "Add a greeting screen" --design "$work/bomb.zip" --no-pr 2> "$work/bomb.log"; status=$?; set -e
[ $status = 1 ] && grep -q 'would unpack to' "$work/bomb.log" || { cat "$work/bomb.log"; fail "an oversized zip was not refused"; }
[ -z "$(find "$repo/.orch" -name huge.png)" ] || fail "an oversized zip was unpacked"

# 10. --approve-plan applies to one invocation: after it stops on a high finding, resume asks again.
repo=$(new_repo high)
set +e; STUB_ARCH=high orch_in "$repo" feature "Add a greeting" --no-design --approve-plan --no-pr 2> "$work/high.log"; status=$?; set -e
[ $status = 2 ] || { cat "$work/high.log"; fail "--approve-plan did not stop on a high finding"; }
set +e; STUB_ARCH=high orch_in "$repo" resume "$(run_id "$repo")" 2> "$work/high2.log"; status=$?; set -e
[ $status = 3 ] && grep -q 'waiting for plan approval' "$work/high2.log" \
  || { cat "$work/high2.log"; fail "--approve-plan was kept for the resumed run"; }

# 11. A secret in the added lines stops the run before the commit, naming the file.
repo=$(new_repo secret)
set +e; STUB_SECRET=1 run_orch "$repo" fix-once 2> "$work/secret.log"; status=$?; set -e
[ $status = 2 ] && grep -q 'stub-secret in greeting.txt' "$work/secret.log" \
  || { cat "$work/secret.log"; fail "a secret did not stop the run"; }
[ "$(git -C "$repo" rev-list --count HEAD)" = 1 ] || fail "a run with a secret committed"

# 12. A semgrep ERROR finding gets one Claude fix round; the checks run again and the run commits.
# Registry rules that cannot be fetched fall back to the project rules with a warning.
repo=$(new_repo scanned)
STUB_SEMGREP=error-once run_orch "$repo" fix-once 2> "$work/semgrep.log" || { cat "$work/semgrep.log"; fail "the semgrep fix round did not finish"; }
run="$repo/.orch/runs/$(run_id "$repo")"
grep -q 'stub-rule' "$run/security-fix-1.prompt.md" || fail "the security fix did not get the semgrep finding"
[ -f "$run/checks-security.txt" ] || fail "the checks did not run after the security fix"
[ "$(git -C "$repo" show HEAD:greeting.txt)" = "$(printf 'hello\nhello\nhello')" ] || fail "the security fix was not committed"
repo=$(new_repo offline)
STUB_SEMGREP=offline run_orch "$repo" fix-once 2> "$work/offline.log" || { cat "$work/offline.log"; fail "offline semgrep failed the run"; }
grep -q 'registry rules did not run' "$repo/.orch/runs/$(run_id "$repo")/security.md" || fail "the fallback is not in the report"

# 13. A sensitive path gets the Codex security review; a high finding gets a fix round and a second
# review. Medium findings go into the report.
repo=$(new_repo sensitive)
mkdir "$repo/docs"
printf '# Security\n\n## Sensitive paths\n\n```\nbackend/\ngreeting.*\n```\n\n## Checklist\n' > "$repo/docs/security.md"
git -C "$repo" add docs && git -C "$repo" commit -q -m docs
STUB_SECURITY=high-once run_orch "$repo" fix-once 2> "$work/sensitive.log" \
  || { cat "$work/sensitive.log"; fail "the sensitive run did not finish"; }
run="$repo/.orch/runs/$(run_id "$repo")"
[ "$(grep -c '^security$' "$repo.stub/codex-calls")" = 2 ] || fail "expected a security review and a re-review"
grep -q 'Greets strangers' "$run/security-fix-1.prompt.md" || fail "the fix did not get the high security finding"
grep -q 'greeting.txt' "$repo.stub/codex-security-prompt-1" || fail "the security review does not list the sensitive file"
grep -q 'Greets strangers' "$repo.stub/codex-security-prompt-2" || fail "the re-review does not see the previous blockers"
grep -q 'medium: greeting.txt:1 Greets strangers' "$run/security.md" || fail "a medium finding is not in the report"
! grep -q -- '--model opus' "$repo.stub/claude-calls" || fail "a Claude security review ran without --strict"

# 13b. --strict reviews a change with no sensitive path, by Codex and by a fresh read-only Claude.
repo=$(new_repo strict)
run_orch "$repo" fix-once --strict 2> "$work/strict.log" || { cat "$work/strict.log"; fail "the strict run did not finish"; }
[ "$(grep -c '^security$' "$repo.stub/codex-calls")" = 1 ] || fail "--strict did not run the Codex security review"
check_call=$(grep '^CALL' "$repo.stub/claude-calls" | grep -- '--json-schema' | grep -- '--model opus' | head -n 1)
[ -n "$check_call" ] || fail "--strict did not run the Claude security review on Opus"
case "$check_call" in *--resume*|*acceptEdits*) fail "the Claude security review is not fresh and read-only" ;; esac
grep -q 'Claude low note' "$repo/.orch/runs/$(run_id "$repo")/security.md" || fail "Claude's findings are not in the report"
grep -q '^SECURITY_STRICT=1$' "$repo/.orch/runs/$(run_id "$repo")/state.env" || fail "--strict is not kept for a resume"

# 14. orch security scans the branch as it is: a vulnerable backend dependency blocks.
repo=$(new_repo audited)
mkdir "$repo/backend" && echo '{}' > "$repo/backend/package.json"
set +e; STUB_AUDIT=2 orch_in "$repo" security 2> "$work/audit.log"; status=$?; set -e
[ $status = 2 ] && grep -q 'npm audit: 2 high or critical' "$work/audit.log" || { cat "$work/audit.log"; fail "npm audit did not block"; }
rm -r "$repo/backend"
orch_in "$repo" security 2> "$work/clean.log" || { cat "$work/clean.log"; fail "a clean branch did not pass orch security"; }

# Checks for bug runs: they fail while the regression test is there without the fix, naming it as
# a test runner would.
red_checks='[ ! -f tests/regression.txt ] || [ -f fixed.txt ] || { echo "FAIL tests/regression.txt"; false; }'

# 15. bug: the diagnosis (with attachments) is checked by Codex and approved, the regression test
# fails before the fix, the fix makes it pass, and the review knows it is a bug fix.
repo=$(new_repo bugfix)
printf 'fake png' > "$work/shot.png"; printf 'log line\n' > "$work/app.log"
STUB_CHECKS=$red_checks orch_in "$repo" bug "The greeting is missing" --approve-plan --no-pr \
  --attach "$work/shot.png" --attach "$work/app.log" 2> "$work/bug.log" || { cat "$work/bug.log"; fail "the bug run did not finish"; }
run="$repo/.orch/runs/$(run_id "$repo")"
[ "$(git -C "$repo" log -1 --format=%s)" = "Add a greeting" ] || fail "the bug run did not commit"
grep -q '^RED_TEST=failed$' "$run/state.env" || fail "the regression test was not seen failing: $(grep RED_TEST "$run/state.env")"
grep -q '^FAIL' "$run/checks-red-0.txt" || fail "the red checks did not fail"
[ -f "$run/attachments/shot.png" ] && [ -f "$run/attachments/app.log" ] || fail "the attachments were not copied"
grep -q 'attachments/app.log' "$repo.stub/claude-diagnose-prompt" && grep -q 'The greeting is missing' "$repo.stub/claude-diagnose-prompt" \
  || fail "the diagnosis prompt lacks the task or the attachments"
grep -q 'attachments/shot.png' "$repo.stub/codex-images" || fail "Codex did not get the screenshot"
grep -q 'second opinion on a bug diagnosis' "$repo.stub/codex-arch-prompt-1" || fail "Codex did not review the diagnosis"
grep -q 'Diagnosis: greeting.txt' "$run/red-test.prompt.md" || fail "the regression test prompt lacks the diagnosis"
grep -q 'Do not weaken' "$run/implement-plan.prompt.md" || fail "the fix prompt is not the bug one"
grep -q 'This is a bug fix' "$repo.stub/codex-prompt-0" && grep -q 'failed, as it should' "$repo.stub/codex-prompt-0" \
  || fail "the review does not know it is a bug fix"
grep '^CALL' "$repo.stub/claude-calls" | sed -n 1p | grep -q -- '--permission-mode default' || fail "the diagnosis may edit files"
case "$(grep '^CALL' "$repo.stub/claude-calls" | sed -n 2p)" in *--resume*) fail "the regression test resumed the diagnosis session" ;; esac
grep '^CALL' "$repo.stub/claude-calls" | sed -n 3p | grep -q -- '--resume stub-session' || fail "the fix did not resume the regression test session"

# 16. A regression test that never fails stops the run after one more try, without a fix or a
# commit; one that fails on the second try lets the run finish.
repo=$(new_repo norepro)
set +e; STUB_RED=never STUB_CHECKS=$red_checks orch_in "$repo" bug "The greeting is missing" --approve-plan --no-pr \
  2> "$work/norepro.log"; status=$?; set -e
[ $status = 2 ] && grep -q 'does not reproduce the bug' "$work/norepro.log" || { cat "$work/norepro.log"; fail "a green regression test did not stop the run"; }
[ -f "$repo/.orch/runs/$(run_id "$repo")/red-test-1.md" ] || fail "Claude got no second try at the test"
[ ! -f "$repo/fixed.txt" ] && [ "$(git -C "$repo" rev-list --count HEAD)" = 1 ] || fail "the run fixed or committed without a red test"
repo=$(new_repo secondtry)
STUB_RED=second STUB_CHECKS=$red_checks orch_in "$repo" bug "The greeting is missing" --approve-plan --no-pr \
  2> "$work/secondtry.log" || { cat "$work/secondtry.log"; fail "a test that fails on the second try did not finish"; }

# 16b. A failure whose output does not name the new test is recorded as unconfirmed, not as red.
repo=$(new_repo unconfirmed)
STUB_CHECKS='[ ! -f tests/regression.txt ] || [ -f fixed.txt ]' orch_in "$repo" bug "The greeting is missing" --approve-plan --no-pr \
  2> "$work/unconfirmed.log" || { cat "$work/unconfirmed.log"; fail "an unconfirmed red test failed the run"; }
grep -q '^RED_TEST=unconfirmed$' "$repo/.orch/runs/$(run_id "$repo")/state.env" || fail "an unnamed failure was taken as the red test"
grep -q 'does not name the new test' "$repo.stub/codex-prompt-0" || fail "the review is not told the red test is unconfirmed"

# 16c. Only test checks count: a failed build is broken, a passed build with skipped tests is
# not-run, and an unrelated failing build does not count as red.
verdict() { printf "$1" > "$work/summary.txt"; (. "$(dirname "$ORCH")/scenarios/bug.sh"; red_verdict "$work/summary.txt"); }
[ "$(verdict 'PASS backend build\nSKIP backend tests (set ORCH_BACKEND_TESTS=1)\n')" = not-run ] || fail "a skipped backend test was not not-run"
[ "$(verdict 'FAIL ios build\nFAIL ios host tests\n')" = broken ] || fail "a failed build was taken as a red test"
[ "$(verdict 'PASS ios build\nFAIL ios host tests\n')" = failed ] || fail "a failed test check was not red"
[ "$(verdict 'PASS ios build\nPASS ios host tests\nPASS orch smoke test\n')" = passed ] || fail "passing tests were not green"
[ "$(verdict 'SKIP web (no automated checks)\n')" = not-run ] || fail "no checks was not not-run"
red_check_with() { # <summary>: red_check's exit status with the checks stubbed out
  (summary=$1; . "$(dirname "$ORCH")/scenarios/bug.sh"
   log() { :; }; save_state() { :; }; changed_tests() { :; }
   run_checks() { CHECK_SUMMARY="$work/summary.txt"; CHECK_LOG=/dev/null; printf "$summary" > "$CHECK_SUMMARY"; }
   red_check 0)
}
! red_check_with 'FAIL ios build\nFAIL ios host tests\n' || fail "a failed build passed the red check"
red_check_with 'PASS backend build\nSKIP backend tests\n' || fail "skipped backend tests failed the red check"

# 17. refactor: the refactoring prompts, and a review that knows the behavior must not change and
# sees the test files the change touched.
repo=$(new_repo refactored)
STUB_TOUCH_TESTS=1 orch_in "$repo" refactor "Move greetings into a module" --approve-plan --no-pr 2> "$work/refactor.log" \
  || { cat "$work/refactor.log"; fail "the refactor run did not finish"; }
grep -q 'Move greetings into a module' "$repo.stub/claude-refactor-prompt" || fail "the refactor plan prompt lacks the task"
grep -q 'architecture reviewer of a refactoring plan' "$repo.stub/codex-arch-prompt-1" || fail "Codex did not review the refactoring plan"
grep -q 'This is a refactoring' "$repo.stub/codex-prompt-0" && grep -q -- '- Tests/fixture.json' "$repo.stub/codex-prompt-0" \
  && grep -q -- '- GreetingTests.swift' "$repo.stub/codex-prompt-0" \
  || fail "the review does not know it is a refactoring, or misses the changed tests"
[ "$(git -C "$repo" log -1 --format=%s)" = "Add a greeting" ] || fail "the refactor run did not commit"

# 18. --attach belongs to a new bug run and needs an existing file.
repo=$(new_repo attach)
set +e; orch_in "$repo" quick "Add a greeting" --attach "$work/shot.png" 2> "$work/attach.log"; status=$?; set -e
[ $status = 1 ] && grep -q 'for a new bug run' "$work/attach.log" || fail "--attach was taken by quick"
set +e; orch_in "$repo" bug "x" --attach "$work/missing.png" 2> "$work/attach.log"; status=$?; set -e
[ $status = 1 ] && grep -q 'does not exist' "$work/attach.log" || fail "a missing attachment was not refused"

# 19. The plan approval asks again on anything but y, n or e: a y typed in the Russian layout
# ("н") and an empty line. The plan is shown once. Answers come from a file instead of a terminal.
answered() { # <repo> <answers> <orch args...>: a run whose prompts read the answers given
  local repo=$1; printf "$2" > "$repo.answers"; shift 2
  STUB_NO_TTY=0 ORCH_TTY="$repo.answers" ORCH_TTY_OUT="$repo.screen" orch_in "$repo" "$@"
}
repo=$(new_repo layout)
answered "$repo" '\320\275\n\ny\n' feature "Add a greeting" --no-design --no-pr 2> "$work/layout.log" \
  || { cat "$work/layout.log"; fail "a mistyped answer stopped the plan approval"; }
[ "$(grep -o 'Approve the plan?' "$repo.screen" | wc -l | tr -d ' ')" = 3 ] || fail "the approval was not asked three times"
grep -q 'English keyboard layout' "$repo.screen" && grep -q 'Type y, n or e\.$' "$repo.screen" \
  || fail "the re-ask does not say what to type"
[ "$(grep -c '^===== plan v1' "$repo.screen")" = 1 ] || fail "the plan was shown more than once"
[ "$(git -C "$repo" log -1 --format=%s)" = "Add a greeting" ] || fail "the approved run did not commit"

# 20. No answer at all pauses instead of rejecting, and resume asks again; only n rejects.
repo=$(new_repo noanswer)
set +e; answered "$repo" 'maybe\n' feature "Add a greeting" --no-design --no-pr 2> "$work/noanswer.log"; status=$?; set -e
[ $status = 3 ] && grep -q 'no answer to the plan approval' "$work/noanswer.log" || { cat "$work/noanswer.log"; fail "running out of answers did not pause"; }
answered "$repo" 'y\n' resume "$(run_id "$repo")" 2> "$work/noanswer2.log" || { cat "$work/noanswer2.log"; fail "the resumed approval did not finish"; }
repo=$(new_repo declined)
set +e; answered "$repo" 'n\n' feature "Add a greeting" --no-design --no-pr 2> "$work/declined.log"; status=$?; set -e
[ $status = 2 ] && grep -q 'plan rejected' "$work/declined.log" || { cat "$work/declined.log"; fail "n did not reject the plan"; }

# 21. The plan goes into the run's issue; the run waits for an answer there. Only your comments
# count: a stranger's /approve does not, feedback revises the plan, /approve continues, and the
# commit title starts with the issue number.
comment() { # <repo> <login> <text>: a comment on issue #12
  local id; id=$((100 + $(cat "$1.stub/comments.jsonl" 2>/dev/null | wc -l)))
  jq -n -c --argjson id "$id" --arg login "$2" --arg body "$3" '{id: $id, user: {login: $login}, body: $body}' >> "$1.stub/comments.jsonl"
}
repo=$(new_repo issued)
set +e; STUB_ISSUE=1 orch_in "$repo" refactor "Move greetings into a module" --no-pr 2> "$work/issued.log"; status=$?; set -e
[ $status = 3 ] && grep -q 'waiting for plan approval: https://github.com/o/r/issues/12' "$work/issued.log" \
  || { cat "$work/issued.log"; fail "the run did not wait for an answer in the issue"; }
grep -q '^## Task' "$repo.stub/issue-body.md" && grep -q '^## Plan v1' "$repo.stub/issue-body.md" \
  && grep -q 'Refactor plan v1' "$repo.stub/issue-body.md" || fail "the issue does not hold the task and the plan"
grep -q 'Reply `/approve`' "$repo.stub/comments.jsonl" || fail "the issue does not ask for an answer"
grep -q 'GitHub issue, in Russian' "$repo/.orch/runs/$(run_id "$repo")/plan-1.prompt.md" || fail "the plan is not asked for in Russian"
! grep -q 'in Russian' "$repo/.orch/runs/$(run_id "$repo")/arch-review-1.prompt.md" || fail "the plan review is asked for in Russian"
comment "$repo" stranger /approve
comment "$repo" tester "Also move the farewells."
id=$(run_id "$repo")
# A revision that fails leaves the feedback unhandled, so the next resume reads it again.
set +e; STUB_REVISE=fail STUB_ISSUE=1 orch_in "$repo" resume "$id" 2> "$work/issued-fail.log"; status=$?; set -e
[ $status = 1 ] || { cat "$work/issued-fail.log"; fail "expected the failed revision to stop the run, got $status"; }
set +e; STUB_ISSUE=1 orch_in "$repo" resume "$id" 2> "$work/issued2.log"; status=$?; set -e
[ $status = 3 ] || { cat "$work/issued2.log"; fail "expected a pause for the revised plan, got $status"; }
grep -q 'Also move the farewells' "$repo/.orch/runs/$id/plan-2.prompt.md" || fail "the feedback from the issue did not reach Claude"
! grep -q 'stranger' "$repo/.orch/runs/$id/plan-2.prompt.md" || fail "a stranger's comment was taken as feedback"
grep -q '^## Plan v2' "$repo.stub/issue-body.md" && grep -q 'Plan revised' "$repo.stub/issue-body.md" || fail "the revised plan is not in the issue"
comment "$repo" tester "$(printf '> **Plan v2** is in the description.\n> Reply `/approve` to implement it.\n\n/approve')"
STUB_ISSUE=1 orch_in "$repo" resume "$id" 2> "$work/issued3.log" || { cat "$work/issued3.log"; fail "/approve did not continue the run"; }
[ "$(git -C "$repo" log -1 --format=%s)" = "#12: Add a greeting" ] || fail "the commit title has no issue number: $(git -C "$repo" log -1 --format=%s)"

# 22. /reject in the issue stops the run and closes the issue as not planned.
repo=$(new_repo issuereject)
set +e; STUB_ISSUE=1 orch_in "$repo" refactor "Move greetings into a module" --no-pr 2> /dev/null; set -e
comment "$repo" tester "/reject"
set +e; STUB_ISSUE=1 orch_in "$repo" resume "$(run_id "$repo")" 2> "$work/issuereject.log"; status=$?; set -e
[ $status = 2 ] && grep -q 'plan rejected' "$work/issuereject.log" || { cat "$work/issuereject.log"; fail "/reject did not stop the run"; }
grep -q 'not planned' "$repo.stub/issue-closed" || fail "the rejected plan's issue was not closed"

# 23. With an issue the terminal shows where the plan is, not the plan, and still takes y; the
# issue records the approval.
repo=$(new_repo issueterminal)
STUB_ISSUE=1 answered "$repo" 'y\n' refactor "Move greetings into a module" --no-pr 2> "$work/issueterminal.log" \
  || { cat "$work/issueterminal.log"; fail "y in the terminal did not approve the plan"; }
grep -q '^===== plan v1: issue #12 https://github.com/o/r/issues/12' "$repo.screen" && ! grep -q 'Refactor plan v1' "$repo.screen" \
  || fail "the terminal does not point at the issue instead of showing the plan"
grep -q 'Approved in the terminal' "$repo.stub/comments.jsonl" || fail "the issue does not record the terminal approval"

# 24. A quick run has an issue too, titled with the task cut at 100 characters; the PR closes it.
repo=$(new_repo issuepr)
git init -q --bare "$work/issuepr-origin.git" && git -C "$repo" remote add origin "$work/issuepr-origin.git"
long="Add a greeting $(printf 'and more %.0s' 1 2 3 4 5 6 7 8 9 10 11 12)"
# A UTF-8 locale, as in a real terminal: there bash 3.2 takes the bytes of "…" for a name.
LC_ALL=en_US.UTF-8 STUB_ISSUE=1 orch_in "$repo" quick "$long" 2> "$work/issuepr.log" || { cat "$work/issuepr.log"; fail "the quick run with an issue did not finish"; }
[ "$(git -C "$repo" log -2 --format=%s)" = "$(printf '#12: Address the Copilot review\n#12: Add a greeting')" ] \
  || fail "the commits have no issue number: $(git -C "$repo" log -2 --format=%s)"
grep -q -- '- Closes #12' "$repo.stub/pr-body.md" || fail "the PR does not close the issue"
[ "$(cat "$repo.stub/issue-title")" = "${long:0:100}…" ] || fail "unexpected issue title: $(cat "$repo.stub/issue-title")"

# 28. With no terminal and no option, the run pushes and opens the PR. Copilot's findings go to
# Claude, whose fix is checked, committed and pushed; each finding gets a reply (the line comment
# in its thread, the other in the PR conversation), and Copilot reviews again and approves.
run="$repo/.orch/runs/$(run_id "$repo")"
[ "$(git -C "$repo" rev-parse HEAD)" = "$(git -C "$work/issuepr-origin.git" rev-parse "$(git -C "$repo" branch --show-current)")" ] \
  || fail "the Copilot fix was not pushed"
[ "$(wc -l < "$repo.stub/copilot-calls" | tr -d ' ')" = 2 ] || fail "Copilot did not review the pushed fix"
grep -q '1\. \[medium\] greeting.txt:1 Inline note' "$run/copilot-fix-1.prompt.md" && grep -q '2\. \[low\] README.md:- General note' "$run/copilot-fix-1.prompt.md" \
  || fail "the fix prompt does not number Copilot's findings"
[ -f "$run/checks-copilot-1.txt" ] || fail "the checks did not run on the Copilot fix"
grep -q '\]   \[low\] General note (README.md)$' "$work/issuepr.log" || fail "the log does not show Copilot's findings"
grep -A1 'Copilot fix round 1 changed:$' "$work/issuepr.log" | grep -q 'greeting.txt | 1 +' || fail "the log does not show what the Copilot fix changed"
grep -q 'gitleaks: no secrets' "$run/security-copilot-1.md" || fail "the security scans did not run on the Copilot fix"
grep -q '^+hello' "$repo.stub/claude-copilot-reply-prompt" || fail "the reply prompt has no diff of the fix"
jq -e --arg sha "$(git -C "$repo" rev-parse --short HEAD)" 'select(.to == "600") | .body | startswith("**Claude**") and contains("Said it on the line.") and contains("Fixed in \($sha).")' \
  "$repo.stub/replies.jsonl" >/dev/null || fail "the line finding got no reply in its thread: $(cat "$repo.stub/replies.jsonl" 2>/dev/null)"
[ "$(wc -l < "$repo.stub/replies.jsonl" | tr -d ' ')" = 1 ] || fail "expected one reply in a thread"
jq -e '.body | contains("**General note**: The README stays.") and (contains("Fixed in") | not)' "$repo.stub/pr-comments.jsonl" >/dev/null \
  || fail "the finding without a line got no reply in the PR conversation"
grep -q 'Copilot has no findings on PR #7' "$work/issuepr.log" || fail "the second Copilot review did not approve"
grep -q '^PR=7$' "$run/state.env" && grep -q '^COPILOT_ROUND=1$' "$run/state.env" || fail "the PR and the Copilot round are not saved for a resume"

# 29. Findings that survive every Copilot round stay on the PR, and the run still finishes.
repo=$(new_repo copilotstays)
git init -q --bare "$work/copilotstays-origin.git" && git -C "$repo" remote add origin "$work/copilotstays-origin.git"
STUB_COPILOT=always ORCH_COPILOT_ROUNDS=1 orch_in "$repo" quick "Add a greeting" 2> "$work/copilotstays.log" \
  || { cat "$work/copilotstays.log"; fail "open Copilot findings failed the run"; }
[ "$(wc -l < "$repo.stub/copilot-calls" | tr -d ' ')" = 2 ] || fail "expected a review, one fix round and a last review"
grep -q 'still open after 1 fix round(s); they stay on PR #7' "$work/copilotstays.log" || fail "the open findings were not reported"
grep -q '^\[orch .*\] done: branch .*, PR #7;' "$work/copilotstays.log" || fail "the run did not finish"

# 30. A secret in the Copilot fix stops the run before the commit: nothing is pushed or replied.
# Once the secret is removed by hand, resume scans the fix again, then commits, pushes and replies,
# without asking Claude or Copilot again first.
repo=$(new_repo copilotsecret)
git init -q --bare "$work/copilotsecret-origin.git" && git -C "$repo" remote add origin "$work/copilotsecret-origin.git"
set +e; STUB_COPILOT_SECRET=1 orch_in "$repo" quick "Add a greeting" 2> "$work/copilotsecret.log"; status=$?; set -e
[ $status = 2 ] && grep -q 'gitleaks found possible secrets' "$work/copilotsecret.log" \
  || { cat "$work/copilotsecret.log"; fail "a secret in the Copilot fix did not stop the run"; }
grep -q 'leave it uncommitted, and run: tools/orch/orch resume' "$work/copilotsecret.log" || fail "the stop does not point at resume"
[ "$(git -C "$repo" log -1 --format=%s)" = "Add a greeting" ] || fail "the Copilot fix with a secret was committed"
[ ! -e "$repo.stub/replies.jsonl" ] && [ ! -e "$repo.stub/pr-comments.jsonl" ] || fail "Copilot got replies to a fix that was not pushed"
run="$repo/.orch/runs/$(run_id "$repo")"
grep -v STUB-SECRET "$repo/greeting.txt" > "$repo/greeting.tmp" && mv "$repo/greeting.tmp" "$repo/greeting.txt"
orch_in "$repo" resume "$(run_id "$repo")" 2> "$work/copilotresume.log" || { cat "$work/copilotresume.log"; fail "the resumed Copilot fix did not finish"; }
grep -q 'resuming Copilot fix round 1' "$work/copilotresume.log" || fail "the resume did not pick up the fix in the working tree"
[ "$(grep -c 'security: gitleaks' "$work/copilotresume.log")" = 1 ] || fail "the resume did not scan the fix again"
[ "$(git -C "$repo" log -1 --format=%s)" = "Address the Copilot review" ] && ! git -C "$repo" show HEAD | grep -q STUB-SECRET \
  || fail "the fixed Copilot round was not committed"
[ "$(git -C "$repo" rev-parse HEAD)" = "$(git -C "$work/copilotsecret-origin.git" rev-parse "$(git -C "$repo" branch --show-current)")" ] \
  || fail "the resumed Copilot fix was not pushed"
[ -s "$repo.stub/replies.jsonl" ] || fail "the resumed Copilot fix posted no replies"
[ "$(wc -l < "$repo.stub/copilot-calls" | tr -d ' ')" = 2 ] && [ ! -e "$run/copilot-fix-2.prompt.md" ] \
  || fail "the resume asked Copilot or Claude again before pushing the fix"

# 30b. A Copilot round count that is not a number is refused before anything runs.
repo=$(new_repo copilotrounds)
set +e; ORCH_COPILOT_ROUNDS=two orch_in "$repo" quick "Add a greeting" 2> "$work/copilotrounds.log"; status=$?; set -e
[ $status = 1 ] && grep -q 'ORCH_COPILOT_ROUNDS must be a number' "$work/copilotrounds.log" || { cat "$work/copilotrounds.log"; fail "a bad ORCH_COPILOT_ROUNDS was not refused"; }
[ ! -e "$repo.stub/claude-calls" ] || fail "an agent ran with a bad ORCH_COPILOT_ROUNDS"

# 31. Two identical findings on the same line get one comment each, in order.
stub=$(review_pr duplicate STUB_COPILOT=duplicate)
[ "$(jq -c '[.[].comment]' "$work/duplicate/.orch/runs/"*/copilot-review.threads.json)" = "[600,601]" ] \
  || fail "identical findings share a comment: $(cat "$work/duplicate/.orch/runs/"*/copilot-review.threads.json)"

# 25. Codex and Gemini at their usage limits: Cursor reviews the plan and the code for the rest of
# the run, in ask mode on the auto model with the schema in its prompt, and the reviews say who gave
# them. Each one before it is tried only once.
repo=$(new_repo fallback)
STUB_CODEX_FAIL=limit STUB_GEMINI_FAIL=limit orch_in "$repo" refactor "Move greetings into a module" --approve-plan --no-pr 2> "$work/fallback.log" \
  || { cat "$work/fallback.log"; fail "the run did not finish with Cursor reviewing"; }
run="$repo/.orch/runs/$(run_id "$repo")"
[ "$(wc -l < "$repo.stub/codex-failed" | tr -d ' ')" = 1 ] || fail "Codex was tried again after its usage limit"
[ "$(wc -l < "$repo.stub/gemini-calls" | tr -d ' ')" = 1 ] || fail "Gemini was tried again after its usage limit"
[ "$(wc -l < "$repo.stub/cursor-calls" | tr -d ' ')" = 2 ] || fail "expected Cursor to review the plan and the code"
grep -q -- '-p --mode ask --trust --output-format stream-json --model auto' "$repo.stub/cursor-calls" || fail "Cursor did not run read-only on the default model"
grep -q '\]   read greeting.txt$' "$work/fallback.log" || fail "the log does not show Cursor's tool calls"
grep -q '"verdict"' "$repo.stub/cursor-prompt-1" && grep -q 'architecture reviewer of a refactoring plan' "$repo.stub/cursor-prompt-1" \
  || fail "the Cursor prompt lacks the review or the schema"
[ "$(cat "$run/arch-review-1.reviewer")" = "Cursor (auto)" ] || fail "the plan review does not say Cursor gave it"
grep -q '^REVIEWER=cursor$' "$run/state.env" || fail "the switch to Cursor is not saved for a resume"
[ "$(git -C "$repo" log -1 --format=%s)" = "Add a greeting" ] || fail "the run with Cursor reviewing did not commit"

# 26. A Cursor review that edits the working tree stops the run; another Codex failure stops it
# without falling back.
repo=$(new_repo cursoredit)
set +e; STUB_CODEX_FAIL=limit STUB_GEMINI_FAIL=limit STUB_CURSOR_EDIT=1 orch_in "$repo" refactor "Move greetings into a module" --approve-plan --no-pr \
  2> "$work/cursoredit.log"; status=$?; set -e
[ $status = 1 ] && grep -q 'cursor changed the working tree' "$work/cursoredit.log" || { cat "$work/cursoredit.log"; fail "an edit by Cursor did not stop the run"; }
repo=$(new_repo codexbroken)
set +e; STUB_CODEX_FAIL=other orch_in "$repo" refactor "Move greetings into a module, keep the rate limit (429)" --approve-plan --no-pr \
  2> "$work/codexbroken.log"; status=$?; set -e
[ $status = 1 ] && grep -q 'codex failed at arch-review-1' "$work/codexbroken.log" || { cat "$work/codexbroken.log"; fail "a Codex error did not stop the run"; }
[ ! -e "$repo.stub/cursor-calls" ] && [ ! -e "$repo.stub/gemini-calls" ] || fail "another reviewer took over after an error that is not a usage limit"

# 58. Codex at its usage limit: Gemini, the next reviewer, reviews the plan and the code for the
# rest of the run, headless with the default approval mode and the schema in its prompt; Cursor is
# not called. An edit by Gemini stops the run, and with every reviewer at its limit the run stops
# too. ORCH_GEMINI_MODEL picks the model.
repo=$(new_repo geminireview)
STUB_CODEX_FAIL=limit orch_in "$repo" refactor "Move greetings into a module" --approve-plan --no-pr \
  2> "$work/geminireview.log" || { cat "$work/geminireview.log"; fail "the run did not finish with Gemini reviewing"; }
run="$repo/.orch/runs/$(run_id "$repo")"
[ "$(wc -l < "$repo.stub/codex-failed" | tr -d ' ')" = 1 ] || fail "Codex was tried again after its usage limit"
[ ! -e "$repo.stub/cursor-calls" ] || fail "Cursor reviewed although Gemini comes before it"
[ "$(wc -l < "$repo.stub/gemini-calls" | tr -d ' ')" = 2 ] || fail "expected Gemini to review the plan and the code"
grep -q -- '^--output-format json --approval-mode default --prompt ' "$repo.stub/gemini-calls" || fail "Gemini did not run headless with the default approval mode"
! grep -q -- '--model' "$repo.stub/gemini-calls" || fail "Gemini got a model although ORCH_GEMINI_MODEL is empty"
grep -q '"verdict"' "$repo.stub/gemini-prompt-1" && grep -q 'architecture reviewer of a refactoring plan' "$repo.stub/gemini-prompt-1" \
  || fail "the Gemini prompt lacks the review or the schema"
[ "$(cat "$run/arch-review-1.reviewer")" = "Gemini (default model)" ] || fail "the plan review does not say Gemini gave it"
grep -q '^REVIEWER=gemini$' "$run/state.env" || fail "the switch to Gemini is not saved for a resume"
[ "$(git -C "$repo" log -1 --format=%s)" = "Add a greeting" ] || fail "the run with Gemini reviewing did not commit"
repo=$(new_repo geminimodel)
ORCH_REVIEWERS=gemini ORCH_GEMINI_MODEL=gemini-test-pro orch_in "$repo" refactor "Move greetings into a module" --approve-plan --no-pr \
  2> "$work/geminimodel.log" || { cat "$work/geminimodel.log"; fail "the run with Gemini alone did not finish"; }
grep -q -- '--model gemini-test-pro' "$repo.stub/gemini-calls" || fail "Gemini did not get ORCH_GEMINI_MODEL"
[ ! -e "$repo.stub/codex-calls" ] && [ ! -e "$repo.stub/codex-failed" ] || fail "Codex ran although ORCH_REVIEWERS has only Gemini"
repo=$(new_repo geminiedit)
set +e; ORCH_REVIEWERS=gemini STUB_GEMINI_EDIT=1 orch_in "$repo" refactor "Move greetings into a module" --approve-plan --no-pr \
  2> "$work/geminiedit.log"; status=$?; set -e
[ $status = 1 ] && grep -q 'gemini changed the working tree' "$work/geminiedit.log" || { cat "$work/geminiedit.log"; fail "an edit by Gemini did not stop the run"; }
repo=$(new_repo nobody)
set +e; STUB_CODEX_FAIL=limit STUB_CURSOR_FAIL=limit STUB_GEMINI_FAIL=limit orch_in "$repo" refactor "Move greetings into a module" --approve-plan --no-pr \
  2> "$work/nobody.log"; status=$?; set -e
[ $status = 1 ] && grep -q 'no reviewer left at arch-review-1: every one in ORCH_REVIEWERS (codex gemini cursor) hit its limit' "$work/nobody.log" \
  || { cat "$work/nobody.log"; fail "the run did not stop with every reviewer at its limit"; }
run="$repo/.orch/runs/$(run_id "$repo")"
grep -q 'usage limit' "$run/arch-review-1.log" && grep -q 'RESOURCE_EXHAUSTED' "$run/arch-review-1.gemini.log" \
  && grep -q 'usage limit' "$run/arch-review-1.cursor.log" || fail "a reviewer's log overwrote another's"

# 27. With a terminal that stays quiet, the approval keeps waiting past the poll timeout and takes
# the answer that arrives in the issue meanwhile. Bash 3.2 reports a timeout like the end of input.
repo=$(new_repo quiet)
mkfifo "$repo.tty"
sleep 8 > "$repo.tty" &
( sleep 3; comment "$repo" tester /approve ) &
STUB_ISSUE=1 STUB_NO_TTY=0 ORCH_TTY="$repo.tty" ORCH_TTY_OUT="$repo.screen" orch_in "$repo" refactor "Move greetings into a module" --no-pr \
  2> "$work/quiet.log" || { cat "$work/quiet.log"; fail "a quiet terminal stopped the wait for the issue answer"; }
grep -q 'approved in issue #12' "$work/quiet.log" || fail "the answer in the issue was not taken"
wait

# 40. A worker: a run with a known id, started from a branch other than main, commits one change
# on top of it and opens nothing. A bad or repeated id is refused before any agent runs, and a
# stopped worker continues by that id.
repo=$(new_repo worker)
git -C "$repo" switch -q -c integration
echo base > "$repo/base.txt"
git -C "$repo" add base.txt
git -C "$repo" commit -q -m base
base=$(git -C "$repo" rev-parse HEAD)
ORCH_RUN_ID=epic-t1 orch_in "$repo" quick "Add a greeting" --base integration --no-pr --no-issue 2> "$work/worker.log" \
  || { cat "$work/worker.log"; fail "the worker run did not finish"; }
[ -f "$repo/.orch/runs/epic-t1/state.env" ] || fail "the worker run is not in the folder of its id"
[ "$(git -C "$repo" branch --show-current)" = orch/epic-t1 ] || fail "the worker is not on the branch of its id"
[ "$(git -C "$repo" rev-parse HEAD~1)" = "$base" ] || fail "the worker did not commit one change on top of its base"
[ -z "$(git -C "$repo" status --porcelain)" ] || fail "the worker left uncommitted changes"
[ ! -e "$repo.stub/copilot-calls" ] || fail "a worker with --no-pr was reviewed by Copilot"

calls=$(wc -l < "$repo.stub/claude-calls")
branches=$(git -C "$repo" branch --list | wc -l)
set +e; ORCH_RUN_ID=epic-t1 orch_in "$repo" quick "Add a greeting" --base integration --no-pr 2> "$work/workerdup.log"; status=$?; set -e
[ $status = 1 ] && grep -q 'run epic-t1 already exists' "$work/workerdup.log" || { cat "$work/workerdup.log"; fail "a repeated run id was not refused"; }
for bad in ../evil a/b .hidden 'a b'; do
  set +e; ORCH_RUN_ID=$bad orch_in "$repo" quick "Add a greeting" --base integration --no-pr 2> "$work/workerbad.log"; status=$?; set -e
  [ $status = 1 ] && grep -q 'ORCH_RUN_ID may hold only' "$work/workerbad.log" || { cat "$work/workerbad.log"; fail "the run id '$bad' was not refused"; }
done
for bad in a..b a.lock; do
  set +e; ORCH_RUN_ID=$bad orch_in "$repo" quick "Add a greeting" --base integration --no-pr 2> "$work/workerbad.log"; status=$?; set -e
  [ $status = 1 ] && grep -q 'cannot name a branch' "$work/workerbad.log" && [ ! -e "$repo/.orch/runs/$bad" ] \
    || { cat "$work/workerbad.log"; fail "the run id '$bad' left a run behind or was accepted"; }
done
[ ! -e "$repo/.orch/evil" ] || fail "an unsafe run id created a folder"
[ "$(wc -l < "$repo.stub/claude-calls")" = "$calls" ] || fail "an agent ran with a refused run id"
[ "$(git -C "$repo" branch --list | wc -l)" = "$branches" ] || fail "a refused run id created a branch"

git -C "$repo" branch orch/taken
set +e; ORCH_RUN_ID=taken orch_in "$repo" quick "Add a greeting" --base integration --no-pr 2> "$work/workerbad.log"; status=$?; set -e
[ $status = 1 ] && grep -q 'branch orch/taken already exists' "$work/workerbad.log" && [ ! -e "$repo/.orch/runs/taken" ] \
  || { cat "$work/workerbad.log"; fail "a run id with a taken branch left a run behind"; }

repo=$(new_repo workerstop)
set +e; ORCH_RUN_ID=job-t2 STUB_CHECKS=false orch_in "$repo" quick "Add a greeting" --no-pr --no-issue 2> "$work/workerstop.log"; status=$?; set -e
[ $status = 2 ] || { cat "$work/workerstop.log"; fail "a worker with failing checks did not stop for a human"; }
[ "$(git -C "$repo" branch --show-current)" = orch/job-t2 ] && [ -n "$(git -C "$repo" status --porcelain)" ] \
  || fail "the stopped worker did not keep its changes on its branch"
orch_in "$repo" resume job-t2 2> "$work/workerresume.log" || { cat "$work/workerresume.log"; fail "the stopped worker did not resume by its id"; }
[ "$(git -C "$repo" log -1 --format=%s)" = "Add a greeting" ] && [ -z "$(git -C "$repo" status --porcelain)" ] \
  || fail "the resumed worker did not commit its change"

# 41. An epic's plan: the task list is checked, shown as a table and approved in the issue.
repo=$(new_repo epicplan)
set +e; STUB_ISSUE=1 orch_in "$repo" epic "Add greetings everywhere" --approve-plan --no-pr 2> "$work/epicplan.log"; status=$?; set -e
[ $status = 0 ] && grep -q 'done: branch' "$work/epicplan.log" || { cat "$work/epicplan.log"; fail "the epic did not finish its tasks"; }
run="$repo/.orch/runs/$(ls "$repo/.orch/runs" | grep -v -- '-t[0-9]*$')"
[ "$(jq -r '[.tasks[] | .id + ":" + .status] | join(",")' "$run/epic/tasks.json")" = "t1:done,t2:done" ] || fail "the tasks are not done: $(cat "$run/epic/tasks.json")"
grep -q '^| t1 | Part one | quick | `greeting.txt` | — | Part one works |$' "$repo.stub/issue-body.md" || fail "the issue has no table row for t1: $(cat "$repo.stub/issue-body.md")"
grep -qF '| t2 | Part \| two |' "$repo.stub/issue-body.md" || fail "a pipe in a title was not escaped"
grep -q 'Build part one' "$repo.stub/issue-body.md" || fail "the issue does not show what each task is told"
! grep -q '```json' "$repo.stub/issue-body.md" || fail "the issue shows the raw JSON"
grep -q 'Part one works' "$repo.stub/codex-arch-prompt-1" && grep -q 'reviewer of a task breakdown' "$repo.stub/codex-arch-prompt-1" \
  || fail "the reviewer did not get the task table with the breakdown prompt"

# 42. An invalid task list gets one repair; still invalid, the run stops; one task is not an epic.
repo=$(new_repo epicrepair)
set +e; STUB_EPIC=invalid-once orch_in "$repo" epic "Add greetings everywhere" --approve-plan --no-pr 2> "$work/epicrepair.log"; status=$?; set -e
[ $status = 0 ] && grep -q 'done: branch' "$work/epicrepair.log" || { cat "$work/epicrepair.log"; fail "the repaired list was not accepted"; }
grep -q 'depends_on may name only earlier tasks' "$repo.stub/claude-epic-repair-prompt" || fail "the repair was not told what is wrong"
jq -e '.tasks[0].title == "Part repaired"' "$repo/.orch/runs/$(ls "$repo/.orch/runs" | grep -v -- '-t[0-9]*$')/epic/tasks.json" >/dev/null || fail "the repaired list was not kept"
repo=$(new_repo epicinvalid)
set +e; STUB_EPIC=invalid orch_in "$repo" epic "Add greetings everywhere" --approve-plan --no-pr 2> "$work/epicinvalid.log"; status=$?; set -e
[ $status = 2 ] && grep -q 'still invalid after a repair' "$work/epicinvalid.log" || { cat "$work/epicinvalid.log"; fail "an invalid list did not stop the run"; }
[ ! -e "$repo/.orch/runs/$(run_id "$repo")/epic/tasks.json" ] || fail "an invalid list was kept"
repo=$(new_repo epicsingle)
set +e; STUB_EPIC=single orch_in "$repo" epic "Add a greeting" --approve-plan --no-pr 2> "$work/epicsingle.log"; status=$?; set -e
[ $status = 2 ] && grep -q 'does not divide into several tasks' "$work/epicsingle.log" || { cat "$work/epicsingle.log"; fail "a single task was treated as an epic"; }

# 43. Feedback on an epic's plan brings a new table, and the list too long is refused.
repo=$(new_repo epicfeedback)
set +e; STUB_ISSUE=1 orch_in "$repo" epic "Add greetings everywhere" --no-pr 2> /dev/null; status=$?; set -e
[ $status = 3 ] || fail "the epic did not pause for its approval"
comment "$repo" tester "Merge the first two parts"
set +e; STUB_ISSUE=1 orch_in "$repo" resume "$(run_id "$repo")" --no-pr 2> "$work/epicfeedback.log"; status=$?; set -e
[ $status = 3 ] || { cat "$work/epicfeedback.log"; fail "the epic did not ask again after feedback"; }
grep -q '| t1 | Part revised |' "$repo.stub/issue-body.md" || fail "the issue did not get the revised table"
set +e; ORCH_EPIC_MAX_TASKS=1 orch_in "$(new_repo epiclong)" epic "Add greetings everywhere" --approve-plan --no-pr 2> "$work/epiclong.log"; status=$?; set -e
[ $status = 2 ] && grep -q 'at most 1 are allowed' "$work/epiclong.log" || { cat "$work/epiclong.log"; fail "too many tasks were accepted"; }

# 44. The workers: each task is its own run on top of the last, the orchestrator reads each result,
# and what one task settled reaches the next.
epic_id() { ls "$1/.orch/runs" | grep -v -- '-t[0-9]*$'; }
repo=$(new_repo epicrun)
set +e; STUB_ISSUE=1 orch_in "$repo" epic "Add greetings everywhere" --approve-plan --no-pr 2> "$work/epicrun.log"; status=$?; set -e
[ $status = 0 ] && grep -q 'done: branch' "$work/epicrun.log" || { cat "$work/epicrun.log"; fail "the epic did not run its workers"; }
id=$(epic_id "$repo"); run="$repo/.orch/runs/$id"
[ "$(git -C "$repo" branch --show-current)" = "orch/$id" ] || fail "the epic did not end on its own branch"
[ "$(git -C "$repo" rev-list --count main..HEAD)" = 2 ] || fail "the epic does not have one commit per task"
[ -d "$repo/.orch/runs/$id-t1" ] && [ -d "$repo/.orch/runs/$id-t2" ] || fail "a worker has no run folder"
[ "$(wc -l < "$repo.stub/decide-calls" | tr -d ' ')" = 2 ] || fail "the orchestrator was not asked after each task"
grep -q 'Commit: ' "$repo.stub/claude-decide-prompt-1" && grep -q "Run folder: .orch/runs/$id-t1/" "$repo.stub/claude-decide-prompt-1" \
  && grep -q 'greeting.txt' "$repo.stub/claude-decide-prompt-1" && grep -q 'Added a greeting' "$repo.stub/claude-decide-prompt-1" \
  || fail "the orchestrator did not get the worker's report"
grep -q 'Build part one' "$repo/.orch/runs/$id-t1/task.md" && grep -q 'Part one works' "$repo/.orch/runs/$id-t1/task.md" && grep -q 'None yet' "$repo/.orch/runs/$id-t1/task.md" \
  || fail "the first worker did not get its brief"
grep -q '(t1) The greeting is plain text' "$repo/.orch/runs/$id-t2/task.md" || fail "the second worker did not get the first one's decision"
grep -q 'Build part two' "$repo.stub/codex-prompt-2" || grep -q 'Build part two' "$repo.stub/codex-prompt-1" || fail "the worker's reviewer did not get the brief"
grep -q '^| t1 | Part one | ✅ done | `orch/'"$id"'-t1` |' "$repo.stub/issue-body.md" || fail "the issue shows no progress: $(cat "$repo.stub/issue-body.md")"
orch_in "$repo" status "$id" > "$work/epicstatus.out" 2> /dev/null || fail "status failed"
grep -q '^| t2 | Part \\| two | ✅ done |' "$work/epicstatus.out" && grep -q '(t1) The greeting is plain text' "$work/epicstatus.out" || fail "status does not show the epic: $(cat "$work/epicstatus.out")"
awk '{ s += $1 } END { exit !(s > 0) }' "$repo/.orch/runs/$id-t1/costs" || fail "the worker recorded no cost"
grep -qE 'API prices: \$0\.[1-9]' "$work/epicstatus.out" || fail "the epic's cost leaves out its workers: $(cat "$work/epicstatus.out")"

# 45. A worker that stops stops the epic with its changes on its branch; the resume continues it.
repo=$(new_repo epicstop)
set +e; STUB_CHECKS=false orch_in "$repo" epic "Add greetings everywhere" --approve-plan --no-pr 2> "$work/epicstop.log"; status=$?; set -e
[ $status = 2 ] && grep -q 'worker t1 needs a human' "$work/epicstop.log" || { cat "$work/epicstop.log"; fail "a stopped worker did not stop the epic"; }
id=$(epic_id "$repo")
[ "$(git -C "$repo" branch --show-current)" = "orch/$id-t1" ] && [ -n "$(git -C "$repo" status --porcelain)" ] || fail "the stopped worker's changes are not on its branch"
jq -e '.tasks[0].status == "stopped"' "$repo/.orch/runs/$id/epic/tasks.json" >/dev/null || fail "the task is not marked stopped"
set +e; orch_in "$repo" resume "$id" --no-pr 2> "$work/epicresume.log"; status=$?; set -e
[ $status = 0 ] && grep -q 'done: branch' "$work/epicresume.log" || { cat "$work/epicresume.log"; fail "the resume did not finish the epic"; }
[ "$(git -C "$repo" rev-list --count main..HEAD)" = 2 ] && [ "$(git -C "$repo" branch --show-current)" = "orch/$id" ] || fail "the resumed epic did not end with both commits on its branch"

# 46. A replan with a new task waits for the reviewer and the issue; the task runs after /approve.
repo=$(new_repo epicreplan)
set +e; STUB_ISSUE=1 STUB_DECIDE=replan orch_in "$repo" epic "Add greetings everywhere" --no-pr 2> /dev/null; status=$?; set -e
[ $status = 3 ] || fail "the epic did not pause for its first approval"
comment "$repo" tester /approve
id=$(epic_id "$repo")
set +e; STUB_ISSUE=1 STUB_DECIDE=replan orch_in "$repo" resume "$id" --no-pr 2> "$work/epicreplan.log"; status=$?; set -e
[ $status = 3 ] || { cat "$work/epicreplan.log"; fail "the replan did not wait for an approval"; }
[ ! -d "$repo/.orch/runs/$id-t3" ] || fail "a new task ran before its approval"
grep -q '| t3 | Part three |' "$repo.stub/issue-body.md" && grep -q 'Because' "$repo.stub/issue-body.md" || fail "the issue does not show the replan: $(cat "$repo.stub/issue-body.md")"
! grep -q '| t2 | Part' "$repo.stub/issue-body.md" || fail "the replaced task is still in the issue"
[ -e "$repo.stub/codex-arch-prompt-2" ] || fail "the reviewer did not check the replan"
comment "$repo" tester /approve
set +e; STUB_ISSUE=1 STUB_DECIDE=replan orch_in "$repo" resume "$id" --no-pr 2> "$work/epicreplan2.log"; status=$?; set -e
[ $status = 0 ] && [ -d "$repo/.orch/runs/$id-t3" ] && [ ! -d "$repo/.orch/runs/$id-t2" ] || { cat "$work/epicreplan2.log"; fail "the approved new task did not run"; }
[ "$(jq -r '[.tasks[].id] | join(",")' "$repo/.orch/runs/$id/epic/tasks.json")" = "t1,t3" ] || fail "the list is not the replanned one"

# A refactoring task the first approved plan holds skips its worker's own plan review; one a
# replan brought in gets it.
repo=$(new_repo epicrefactor)
STUB_EPIC=refactor orch_in "$repo" epic "Move greetings into modules" --approve-plan --no-pr 2> "$work/epicrefactor.log" \
  || { cat "$work/epicrefactor.log"; fail "the refactoring epic did not finish"; }
id=$(epic_id "$repo")
[ "$(grep -c '^arch-review$' "$repo.stub/codex-calls")" = 1 ] || fail "a refactoring worker reviewed a plan the epic approved: $(cat "$repo.stub/codex-calls")"
grep -q 'plan review skipped' "$repo/.orch/runs/$id-t1/orch.log" && grep -q 'approved with the epic' "$repo/.orch/runs/$id-t2/orch.log" \
  || fail "the workers do not say why their plan was not reviewed"
grep -q '^PLAN_PREAPPROVED=1$' "$repo/.orch/runs/$id-t1/state.env" || fail "the worker did not keep the epic's approval for a resume"
grep -q 'Refactor plan v1' "$repo/.orch/runs/$id-t1/implement-plan.prompt.md" || fail "the worker did not implement its own plan"
repo=$(new_repo epicrefactorreplan)
set +e; STUB_EPIC=refactor STUB_T3_SCENARIO=refactor STUB_DECIDE=replan STUB_ISSUE=1 orch_in "$repo" epic "Move greetings into modules" --no-pr 2> /dev/null; status=$?; set -e
[ $status = 3 ] || fail "the refactoring epic did not pause for its first approval"
comment "$repo" tester /approve
id=$(epic_id "$repo")
set +e; STUB_EPIC=refactor STUB_T3_SCENARIO=refactor STUB_DECIDE=replan STUB_ISSUE=1 orch_in "$repo" resume "$id" --no-pr 2> /dev/null; status=$?; set -e
[ $status = 3 ] || fail "the replan did not wait for an approval"
comment "$repo" tester /approve
STUB_EPIC=refactor STUB_T3_SCENARIO=refactor STUB_DECIDE=replan STUB_ISSUE=1 orch_in "$repo" resume "$id" --no-pr 2> "$work/epicrefactorreplan.log" \
  || { cat "$work/epicrefactorreplan.log"; fail "the replanned refactoring epic did not finish"; }
[ -e "$repo/.orch/runs/$id-t3/arch-review-1.json" ] && [ ! -e "$repo/.orch/runs/$id-t1/arch-review-1.json" ] \
  || fail "the replanned task skipped its plan review, or the approved one did not"
! grep -q '^PLAN_PREAPPROVED=1$' "$repo/.orch/runs/$id-t3/state.env" || fail "the replanned task was taken as approved"

# 47. Dropping tasks needs no approval; the limit, a bad list, the budget and an orchestrator's stop.
repo=$(new_repo epicdrop)
set +e; STUB_DECIDE=drop orch_in "$repo" epic "Add greetings everywhere" --approve-plan --no-pr 2> "$work/epicdrop.log"; status=$?; set -e
[ $status = 0 ] && grep -q 'no new approval needed' "$work/epicdrop.log" || { cat "$work/epicdrop.log"; fail "dropping the rest did not finish the epic"; }
[ ! -e "$repo.stub/codex-arch-prompt-2" ] && [ ! -d "$repo/.orch/runs/$(epic_id "$repo")-t2" ] || fail "a dropped task was reviewed or run"
repo=$(new_repo epiclimit)
set +e; STUB_DECIDE=replan ORCH_EPIC_MAX_REPLANS=0 orch_in "$repo" epic "Add greetings everywhere" --approve-plan --no-pr 2> "$work/epiclimit.log"; status=$?; set -e
[ $status = 2 ] && grep -q 'over the limit of 0' "$work/epiclimit.log" || { cat "$work/epiclimit.log"; fail "the replan limit did not stop the epic"; }
repo=$(new_repo epicbad)
set +e; STUB_DECIDE=bad-replan orch_in "$repo" epic "Add greetings everywhere" --approve-plan --no-pr 2> "$work/epicbad.log"; status=$?; set -e
[ $status = 2 ] && grep -q "new task list is invalid" "$work/epicbad.log" || { cat "$work/epicbad.log"; fail "an invalid replan was accepted"; }
repo=$(new_repo epicbudget)
set +e; ORCH_EPIC_MAX_COST=0.01 orch_in "$repo" epic "Add greetings everywhere" --approve-plan --no-pr 2> "$work/epicbudget.log"; status=$?; set -e
id=$(epic_id "$repo")
[ $status = 2 ] && grep -q 'the limit is \$0.01' "$work/epicbudget.log" && [ ! -d "$repo/.orch/runs/$id-t1" ] || { cat "$work/epicbudget.log"; fail "the budget did not stop the epic"; }
repo=$(new_repo epichalt)
set +e; STUB_DECIDE=stop orch_in "$repo" epic "Add greetings everywhere" --approve-plan --no-pr 2> "$work/epichalt.log"; status=$?; set -e
id=$(epic_id "$repo")
[ $status = 2 ] && grep -q 'orchestrator stopped the epic after t1' "$work/epichalt.log" && [ ! -d "$repo/.orch/runs/$id-t2" ] || { cat "$work/epichalt.log"; fail "the orchestrator's stop did not hold"; }
set +e; orch_in "$repo" resume "$id" --no-pr 2> "$work/epichalt2.log"; status=$?; set -e
[ $status = 0 ] && [ -d "$repo/.orch/runs/$id-t2" ] && [ "$(wc -l < "$repo.stub/decide-calls" | tr -d ' ')" = 2 ] || { cat "$work/epichalt2.log"; fail "the resume after a stop did not go on to the next task"; }

# 48. The whole epic: the combined change is checked and reviewed, the verdict gets it, and one PR
# with the task table goes up; only that PR gets Copilot.
repo=$(new_repo epicpr)
git init -q --bare "$work/epicpr-origin.git" && git -C "$repo" remote add origin "$work/epicpr-origin.git"
STUB_ISSUE=1 orch_in "$repo" epic "Add greetings everywhere" --approve-plan 2> "$work/epicpr.log" || { cat "$work/epicpr.log"; fail "the epic did not publish"; }
id=$(epic_id "$repo"); run="$repo/.orch/runs/$id"
[ "$(wc -l < "$repo.stub/verdict-calls" | tr -d ' ')" = 1 ] || fail "the epic did not get one verdict"
grep -q 'Build part two\|Add greetings everywhere' "$repo.stub/claude-verdict-prompt-1" && grep -q '✅ done' "$repo.stub/claude-verdict-prompt-1" \
  && grep -q 'PASS checks' "$repo.stub/claude-verdict-prompt-1" && grep -q 'greeting.txt' "$repo.stub/claude-verdict-prompt-1" \
  || fail "the verdict did not get the whole picture"
[ -e "$run/review-0.json" ] && grep -q '^You are the reviewer of a finished epic' "$run/review-0.prompt.md" \
  && grep -q '## The whole diff (it is small)' "$run/review-0.prompt.md" && grep -q 'new file mode' "$run/review-0.prompt.md" \
  || fail "the small epic's change was not reviewed as one diff"
grep -q '## Tasks' "$repo.stub/pr-body.md" && grep -q '^| t2 | Part \\| two | ✅ done |' "$repo.stub/pr-body.md" && grep -q 'Closes #12' "$repo.stub/pr-body.md" \
  && grep -q '## Decisions' "$repo.stub/pr-body.md" || fail "the PR does not show the epic: $(cat "$repo.stub/pr-body.md")"
grep -q 'Commit: ' "$run/finish.prompt.md" || fail "the PR text was not written from the task reports"
git -C "$work/epicpr-origin.git" rev-parse -q --verify "orch/$id" >/dev/null || fail "the epic's branch was not pushed"
! git -C "$work/epicpr-origin.git" rev-parse -q --verify "orch/$id-t1" >/dev/null || fail "a worker's branch was pushed"
[ "$(wc -l < "$repo.stub/copilot-calls" | tr -d ' ')" = 2 ] || fail "Copilot did not review the epic's PR once and its fix once: $(wc -l < "$repo.stub/copilot-calls")"
[ "$(git -C "$repo" rev-parse HEAD)" = "$(git -C "$work/epicpr-origin.git" rev-parse "orch/$id")" ] || fail "the Copilot fix was not pushed"
[ -z "$(git -C "$repo" status --porcelain)" ] || fail "the epic left uncommitted changes"
grep -qE 'Claude at API prices: \$0\.[1-9]' "$repo.stub/pr-body.md" || fail "the PR cost leaves out the workers: $(grep 'API prices' "$repo.stub/pr-body.md")"

# The final review of a larger epic gets the diff of the files more than one task changed only.
repo=$(new_repo epicnarrow)
STUB_ONE_FILE=1 ORCH_EPIC_SCOPE_CHECK=0 ORCH_EPIC_REVIEW_FULL_DIFF=0 orch_in "$repo" epic "Add greetings everywhere" --approve-plan --no-pr 2> "$work/epicnarrow.log" \
  || { cat "$work/epicnarrow.log"; fail "the epic with a narrow final review did not finish"; }
prompt="$repo/.orch/runs/$(epic_id "$repo")/review-0.prompt.md"
grep -q '## Diff of the files more than one task changed' "$prompt" && grep -q '^diff --git a/greeting.txt' "$prompt" \
  && ! grep -q '^diff --git a/once.txt' "$prompt" && grep -q 'once.txt *| *1 +' "$prompt" \
  && grep -q '(t1) The greeting is plain text' "$prompt" && grep -q '^- t2 (done) Part | two: Build part two.$' "$prompt" \
  || fail "the final review is not narrowed to cross-task concerns: $(cat "$prompt")"

# 49. A failed verdict adds one fix task, approved like any new task; the second check passes.
repo=$(new_repo epicfix)
STUB_VERDICT=fix-once orch_in "$repo" epic "Add greetings everywhere" --approve-plan --no-pr 2> "$work/epicfix.log" || { cat "$work/epicfix.log"; fail "the epic with a fix task did not finish"; }
id=$(epic_id "$repo"); run="$repo/.orch/runs/$id"
[ "$(jq -r '[.tasks[] | .id + ":" + .status] | join(",")' "$run/epic/tasks.json")" = "t1:done,t2:done,t3:done" ] || fail "the fix task did not run: $(cat "$run/epic/tasks.json")"
grep -q 'Make the parts fit' "$repo/.orch/runs/$id-t3/task.md" || fail "the fix worker did not get its brief"
[ "$(wc -l < "$repo.stub/verdict-calls" | tr -d ' ')" = 2 ] && [ -e "$repo.stub/codex-arch-prompt-2" ] || fail "the fix task skipped its review or the second check"
[ "$(git -C "$repo" rev-list --count main..HEAD)" = 3 ] || fail "the fix task has no commit on the epic's branch"
grep -q 'found a problem: Checked it' "$run/plan.md" || fail "the plan does not say why the fix task came"

# 50. A fix that does not help, a verdict with no fix, and failing checks stop for a human; a
# resume after a hand fix checks again.
repo=$(new_repo epicnofix)
set +e; STUB_VERDICT=fix-always orch_in "$repo" epic "Add greetings everywhere" --approve-plan --no-pr 2> "$work/epicnofix.log"; status=$?; set -e
[ $status = 2 ] && grep -q 'no fix task is left' "$work/epicnofix.log" || { cat "$work/epicnofix.log"; fail "a fix that did not help did not stop the epic"; }
id=$(epic_id "$repo")
[ "$(git -C "$repo" branch --show-current)" = "orch/$id" ] || fail "the stopped epic is not on its branch"
STUB_VERDICT=ok orch_in "$repo" resume "$id" --no-pr 2> "$work/epicnofix2.log" || { cat "$work/epicnofix2.log"; fail "the resume after a hand fix did not finish"; }
grep -q 'done: branch' "$work/epicnofix2.log" || fail "the resumed epic did not finish"
repo=$(new_repo epicneed)
set +e; STUB_VERDICT=no-fix orch_in "$repo" epic "Add greetings everywhere" --approve-plan --no-pr 2> "$work/epicneed.log"; status=$?; set -e
[ $status = 2 ] && grep -q 'no fix task is left' "$work/epicneed.log" || { cat "$work/epicneed.log"; fail "a verdict with no fix did not stop the epic"; }
repo=$(new_repo epicchecks)
set +e; STUB_VERDICT=checks STUB_CHECKS='case "$(git branch --show-current)" in *-t[0-9]*) true ;; *) false ;; esac' \
  orch_in "$repo" epic "Add greetings everywhere" --approve-plan --no-pr 2> "$work/epicchecks.log"; status=$?; set -e
[ $status = 2 ] && grep -q 'epic check 0: checks failed' "$work/epicchecks.log" && grep -q 'no fix task is left' "$work/epicchecks.log" \
  || { cat "$work/epicchecks.log"; fail "failing checks of the whole epic did not stop it"; }
grep -q 'Not reviewed: the checks fail' "$repo.stub/claude-verdict-prompt-1" || fail "the verdict was not told the checks fail"

# 51. A run that only shares a worker's name is not continued as that worker.
repo=$(new_repo epicclash)
ORCH_RUN_ID=rel-t1 orch_in "$repo" quick "Unrelated work" --no-pr 2> /dev/null || fail "the unrelated run did not finish"
other=$(git -C "$repo" rev-parse orch/rel-t1)
git -C "$repo" switch -q main
set +e; ORCH_RUN_ID=rel orch_in "$repo" epic "Add greetings everywhere" --approve-plan --no-pr 2> "$work/epicclash.log"; status=$?; set -e
[ $status = 2 ] && grep -q 'a run named rel-t1 already exists and is not this epic' "$work/epicclash.log" || { cat "$work/epicclash.log"; fail "a run with a worker's name was not refused"; }
[ "$(git -C "$repo" rev-parse orch/rel-t1)" = "$other" ] || fail "the unrelated run's branch moved"
[ "$(git -C "$repo" rev-list --count main..orch/rel)" = 0 ] || fail "the unrelated run reached the epic"
jq -e '.tasks[0].status == "pending"' "$repo/.orch/runs/rel/epic/tasks.json" >/dev/null || fail "the refused task is not still pending"
grep -q 'Unrelated work' "$repo/.orch/runs/rel-t1/task.md" || fail "the unrelated run was overwritten"

# 52. Feedback on a fix task that went past the task limit is not refused for that limit.
repo=$(new_repo epicfull)
set +e; ORCH_EPIC_MAX_TASKS=2 STUB_ISSUE=1 STUB_VERDICT=fix-once orch_in "$repo" epic "Add greetings everywhere" --no-pr 2> /dev/null; status=$?; set -e
[ $status = 3 ] || fail "the full epic did not pause for its first approval"
comment "$repo" tester /approve
id=$(epic_id "$repo")
set +e; ORCH_EPIC_MAX_TASKS=2 STUB_ISSUE=1 STUB_VERDICT=fix-once orch_in "$repo" resume "$id" --no-pr 2> "$work/epicfull.log"; status=$?; set -e
[ $status = 3 ] && grep -q '| t3 | Join the parts |' "$repo.stub/issue-body.md" || { cat "$work/epicfull.log"; fail "the fix task did not wait for its approval"; }
comment "$repo" tester "Name it better"
set +e; ORCH_EPIC_MAX_TASKS=2 STUB_ISSUE=1 STUB_VERDICT=fix-once orch_in "$repo" resume "$id" --no-pr 2> "$work/epicfull2.log"; status=$?; set -e
[ $status = 3 ] && grep -q '| t3 | Fix revised |' "$repo.stub/issue-body.md" || { cat "$work/epicfull2.log"; fail "feedback on the fix task was refused"; }
comment "$repo" tester /approve
ORCH_EPIC_MAX_TASKS=2 STUB_ISSUE=1 STUB_VERDICT=fix-once orch_in "$repo" resume "$id" --no-pr 2> "$work/epicfull3.log" || { cat "$work/epicfull3.log"; fail "the epic did not finish after the revised fix"; }
[ "$(git -C "$repo" rev-list --count main..HEAD)" = 3 ] || fail "the revised fix task was not committed"

# 52b. A revision of a running epic: only the tasks not done yet are asked for; done tasks stay
# byte-identical even when the model retypes them with other text.
repo=$(new_repo epicretype)
set +e; ORCH_EPIC_MAX_TASKS=2 STUB_ISSUE=1 STUB_VERDICT=fix-once orch_in "$repo" epic "Add greetings everywhere" --no-pr 2> /dev/null; status=$?; set -e
[ $status = 3 ] || fail "the epic did not pause for its first approval"
comment "$repo" tester /approve
id=$(epic_id "$repo"); list="$repo/.orch/runs/$id/epic/tasks.json"
set +e; ORCH_EPIC_MAX_TASKS=2 STUB_ISSUE=1 STUB_VERDICT=fix-once orch_in "$repo" resume "$id" --no-pr 2> "$work/epicretype.log"; status=$?; set -e
[ $status = 3 ] && [ "$(jq '[.tasks[] | select(.status == "done")] | length' "$list")" = 2 ] || { cat "$work/epicretype.log"; fail "the fix task did not wait with two tasks done"; }
done_before=$(jq -c '[.tasks[] | select(.status == "done")]' "$list")
comment "$repo" tester "Name it better"
set +e; STUB_RETYPE=1 ORCH_EPIC_MAX_TASKS=2 STUB_ISSUE=1 STUB_VERDICT=fix-once orch_in "$repo" resume "$id" --no-pr 2> "$work/epicretype2.log"; status=$?; set -e
[ $status = 3 ] || { cat "$work/epicretype2.log"; fail "a revision that retyped the done tasks did not go through"; }
[ "$(jq -c '[.tasks[] | select(.status == "done")]' "$list")" = "$done_before" ] || fail "the done tasks changed: $(cat "$list")"
jq -e '.tasks[2] | .title == "Fix revised" and .status == "pending"' "$list" >/dev/null || fail "the pending task was not revised: $(cat "$list")"
! grep -q 'Build part one' "$repo.stub/claude-revise-prompt" && grep -q 'leave them out\|Leave them out' "$repo.stub/claude-revise-prompt" \
  || fail "the revision was asked to retype the done tasks"
# A second revision, without the retyped copy: the answer holds only the pending task.
comment "$repo" tester "Name it even better"
set +e; ORCH_EPIC_MAX_TASKS=2 STUB_ISSUE=1 STUB_VERDICT=fix-once orch_in "$repo" resume "$id" --no-pr 2> "$work/epicretype3.log"; status=$?; set -e
[ $status = 3 ] && [ "$(jq -c '[.tasks[] | select(.status == "done")]' "$list")" = "$done_before" ] && [ "$(jq '.tasks | length' "$list")" = 3 ] \
  || { cat "$work/epicretype3.log"; fail "a revision with only the pending task did not go through"; }

# 52c. A revision that stays invalid does not stop the run or repeat: the plan stays, the issue says
# why, and a newer comment is what gets read next.
version=$(sed -n 's/^PLAN_VERSION=//p' "$repo/.orch/runs/$id/state.env")
calls=$(wc -l < "$repo.stub/revise-calls" | tr -d ' ')
before=$(cat "$list")
comment "$repo" tester "Split it in a way that cannot work"
set +e; STUB_REVISE_LIST=invalid ORCH_EPIC_MAX_TASKS=2 STUB_ISSUE=1 STUB_VERDICT=fix-once orch_in "$repo" resume "$id" --no-pr 2> "$work/epicrefused.log"; status=$?; set -e
[ $status = 3 ] && grep -q 'could not be applied' "$work/epicrefused.log" || { cat "$work/epicrefused.log"; fail "an invalid revision did not go back to waiting, got $status"; }
[ "$(cat "$list")" = "$before" ] && [ "$(sed -n 's/^PLAN_VERSION=//p' "$repo/.orch/runs/$id/state.env")" = "$version" ] || fail "an invalid revision changed the plan"
tail -n 1 "$repo.stub/comments.jsonl" | jq -e '.body | contains("could not be applied") and contains("may name only earlier tasks")' >/dev/null || fail "the issue was not told why"
[ "$(wc -l < "$repo.stub/revise-calls" | tr -d ' ')" = $((calls + 1)) ] || fail "the invalid revision ran more than once"
set +e; ORCH_EPIC_MAX_TASKS=2 STUB_ISSUE=1 STUB_VERDICT=fix-once orch_in "$repo" resume "$id" --no-pr 2> "$work/epicrefused2.log"; status=$?; set -e
[ $status = 3 ] && [ "$(wc -l < "$repo.stub/revise-calls" | tr -d ' ')" = $((calls + 1)) ] || { cat "$work/epicrefused2.log"; fail "the resume repeated the refused revision"; }
comment "$repo" tester "Name it plainly"
set +e; ORCH_EPIC_MAX_TASKS=2 STUB_ISSUE=1 STUB_VERDICT=fix-once orch_in "$repo" resume "$id" --no-pr 2> "$work/epicrefused3.log"; status=$?; set -e
[ $status = 3 ] && [ "$(sed -n 's/^PLAN_VERSION=//p' "$repo/.orch/runs/$id/state.env")" = $((version + 1)) ] && grep -q 'Name it plainly' "$repo/.orch/runs/$id/plan-$((version + 1)).prompt.md" \
  || { cat "$work/epicrefused3.log"; fail "a newer comment did not get past the refused one"; }

# 53. A worker that leaves its approved scope stops the epic with nothing merged.
repo=$(new_repo epicscope)
set +e; STUB_EPIC=narrow orch_in "$repo" epic "Add greetings everywhere" --approve-plan --no-pr 2> "$work/epicscope.log"; status=$?; set -e
id=$(epic_id "$repo")
[ $status = 2 ] && grep -q 'outside the scope you approved' "$work/epicscope.log" && grep -q '\]   greeting.txt$' "$work/epicscope.log" || { cat "$work/epicscope.log"; fail "a change outside the scope did not stop the epic"; }
[ "$(git -C "$repo" rev-list --count main.."orch/$id")" = 0 ] || fail "the out-of-scope change reached the epic's branch"
jq -e '.tasks[0].status == "stopped"' "$repo/.orch/runs/$id/epic/tasks.json" >/dev/null || fail "the task is not marked stopped"
set +e; orch_in "$repo" resume "$id" --no-pr 2> "$work/epicscope2.log"; status=$?; set -e
[ $status = 2 ] && grep -q 'outside the scope you approved' "$work/epicscope2.log" || { cat "$work/epicscope2.log"; fail "a resume let the out-of-scope change through"; }
ORCH_EPIC_SCOPE_CHECK=0 orch_in "$repo" resume "$id" --no-pr 2> "$work/epicscope3.log" || { cat "$work/epicscope3.log"; fail "the change was not accepted with the check off"; }
[ "$(git -C "$repo" rev-list --count main.."orch/$id")" = 2 ] || fail "the accepted change did not reach the epic's branch"
repo=$(new_repo epicprefix)
set +e; STUB_EPIC=prefix orch_in "$repo" epic "Add greetings everywhere" --approve-plan --no-pr 2> "$work/epicprefix.log"; status=$?; set -e
[ $status = 2 ] && grep -q 'outside the scope you approved' "$work/epicprefix.log" || { cat "$work/epicprefix.log"; fail "a scope entry matched as a mere name prefix"; }
repo=$(new_repo epicfolder)
STUB_EPIC=folder STUB_TOUCH_TESTS=1 orch_in "$repo" epic "Add greetings everywhere" --approve-plan --no-pr 2> "$work/epicfolder.log" || { cat "$work/epicfolder.log"; fail "changes inside a scope folder were refused"; }
repo=$(new_repo epicwild)
set +e; STUB_EPIC=wildcard orch_in "$repo" epic "Add greetings everywhere" --approve-plan --no-pr 2> "$work/epicwild.log"; status=$?; set -e
grep -q 'without wildcards' "$work/epicwild.log" || { cat "$work/epicwild.log"; fail "a wildcard scope was accepted"; }

# 54. orch status only reads: a command in the state file does not run.
repo=$(new_repo epicread)
orch_in "$repo" epic "Add greetings everywhere" --approve-plan --no-pr 2> /dev/null || fail "the epic did not finish"
id=$(epic_id "$repo")
echo "INJECTED=\$(touch \"$repo.stub/ran\")" >> "$repo/.orch/runs/$id/state.env"
orch_in "$repo" status "$id" > "$work/epicread.out" 2> /dev/null || fail "status failed"
[ ! -e "$repo.stub/ran" ] && grep -q '✅ done' "$work/epicread.out" || fail "status ran the state file or showed nothing"
set +e; orch_in "$repo" status "$id-t1" 2> "$work/epicread.log" > /dev/null; status=$?; set -e
[ $status = 1 ] && grep -q 'status shows epics' "$work/epicread.log" || { cat "$work/epicread.log"; fail "status accepted a run that is not an epic"; }

# 55. A reviewer is told to skip local skills, and "changes" with no findings stops the run.
repo=$(new_repo noskill)
set +e; run_orch "$repo" no-findings 2> "$work/noskill.log"; status=$?; set -e
[ $status = 1 ] && grep -q 'asked for changes but listed none' "$work/noskill.log" && grep -q 'Which review do you want' "$work/noskill.log" \
  || { cat "$work/noskill.log"; fail "a review with no findings did not stop the run"; }
grep -q 'Do not load or follow any skill' "$repo.stub/codex-prompt-0" || fail "the reviewer was not told to skip local skills"
# The preface and the rules digest come first and unchanged, so the provider's prompt cache can
# hit across calls; the role prompt and the change come after them.
prefix="$(dirname "$ORCH")/prompts"
cat "$prefix/reviewer-preface.md" "$prefix/review-rules.md" > "$work/prefix.md"
head -c "$(wc -c < "$work/prefix.md")" "$repo.stub/codex-prompt-0" | cmp -s - "$work/prefix.md" \
  && grep -q '^You are the code reviewer' "$repo.stub/codex-prompt-0" || fail "the review prompt does not start with the preface and the rules digest"
[ "$(grep -c '^review$' "$repo.stub/codex-calls")" = 1 ] || fail "the empty review started a fix round"
repo=$(new_repo noskillclaude)
set +e; STUB_CLAUDE_SECURITY=no-findings run_orch "$repo" fix-once --strict 2> "$work/noskillclaude.log"; status=$?; set -e
[ $status = 1 ] && grep -q 'claude asked for changes but listed none' "$work/noskillclaude.log" \
  || { cat "$work/noskillclaude.log"; fail "an empty Claude security review did not stop the run"; }
grep -q 'Do not load or follow any skill' "$repo.stub/claude-security-prompt" || fail "the Claude security review was not told to skip local skills"
repo=$(new_repo noskillcopilot)
mkdir -p "$repo.stub"
set +e; (cd "$repo" && env STUB_DIR="$repo.stub" ORCH_COPILOT="$work/copilot" ORCH_GH="$work/gh" STUB_COPILOT=no-findings "$ORCH" review-pr 7) 2> "$work/noskillcopilot.log"; status=$?; set -e
[ $status = 1 ] && grep -q 'copilot asked for changes but listed none' "$work/noskillcopilot.log" \
  || { cat "$work/noskillcopilot.log"; fail "an empty Copilot review counted as a clean one"; }
grep -q 'Do not load or follow any skill' "$repo.stub/copilot-prompt" || fail "Copilot was not told to skip local skills"

# 56. A run started with --no-issue moves its plan approval to a new issue on resume --issue.
repo=$(new_repo lateissue)
set +e; orch_in "$repo" refactor "Move greetings into a module" --no-pr --no-issue 2> /dev/null; status=$?; set -e
[ $status = 3 ] && [ ! -e "$repo.stub/issue-body.md" ] || fail "the run without an issue did not pause for its plan"
id=$(run_id "$repo")
set +e; orch_in "$repo" resume "$id" --issue 2> "$work/lateissue.log"; status=$?; set -e
[ $status = 3 ] && grep -q 'waiting for plan approval: https://github.com/o/r/issues/12' "$work/lateissue.log" \
  && grep -q '^## Plan v1' "$repo.stub/issue-body.md" && grep -q 'Reply `/approve`' "$repo.stub/comments.jsonl" \
  || { cat "$work/lateissue.log"; fail "resume --issue did not put the plan into a new issue"; }
comment "$repo" tester /approve
orch_in "$repo" resume "$id" 2> "$work/lateissue2.log" || { cat "$work/lateissue2.log"; fail "/approve in the late issue did not continue the run"; }
set +e; orch_in "$repo" quick "Add a greeting" --issue 2> "$work/lateissue3.log"; status=$?; set -e
[ $status = 1 ] && grep -q -- '--issue is for resume' "$work/lateissue3.log" || fail "a new run accepted --issue"

# 57. A task in Russian gets an English issue title; without one the task is the title.
repo=$(new_repo rutitle)
STUB_ISSUE=1 orch_in "$repo" quick "Добавить приветствие" --no-pr 2> "$work/rutitle.log" || { cat "$work/rutitle.log"; fail "the Russian task did not run"; }
[ "$(cat "$repo.stub/issue-title")" = "Add a greeting in Russian" ] || fail "the issue title is not in English: $(cat "$repo.stub/issue-title")"
grep -q 'Добавить приветствие' "$repo.stub/issue-body.md" || fail "the issue lost the task's own words"
repo=$(new_repo rutitlefail)
STUB_TITLE=fail STUB_ISSUE=1 orch_in "$repo" quick "Добавить приветствие" --no-pr 2> "$work/rutitlefail.log" || { cat "$work/rutitlefail.log"; fail "a failed title stopped the run"; }
[ "$(cat "$repo.stub/issue-title")" = "Добавить приветствие" ] && grep -q 'no English title for the issue' "$work/rutitlefail.log" \
  || fail "a failed title did not fall back to the task"
repo=$(new_repo entitle)
STUB_ISSUE=1 orch_in "$repo" quick "Add a greeting" --no-pr 2> /dev/null || fail "the English task did not run"
[ "$(cat "$repo.stub/issue-title")" = "Add a greeting" ] && [ ! -e "$repo/.orch/runs/$(run_id "$repo")/issue-title.prompt.md" ] \
  || fail "an English task did not keep its own title"

# 58. A long answer in Russian comes through a stream without replacement characters.
repo=$(new_repo longcyrillic)
set +e; STUB_LONG_CYRILLIC=1 orch_in "$repo" feature "Add a greeting" --no-pr --no-issue 2> /dev/null; set -e
answer_file="$repo/.orch/runs/$(run_id "$repo")/plan-1.md"
[ "$(wc -c < "$answer_file" | tr -d ' ')" -gt 20000 ] && ! LC_ALL=C grep -q $'\xef\xbf\xbd' "$answer_file" || fail "the long answer was damaged"

# 59. With no --base and no ORCH_BASE a run starts from develop.
repo=$(new_repo defaultbase)
git -C "$repo" switch -q -c develop
echo base > "$repo/base.txt"
git -C "$repo" add base.txt
git -C "$repo" commit -q -m base
base=$(git -C "$repo" rev-parse HEAD)
git -C "$repo" switch -q main
STUB_BASE= orch_in "$repo" quick "Add a greeting" --no-pr --no-issue 2> "$work/defaultbase.log" \
  || { cat "$work/defaultbase.log"; fail "the run with the default base did not finish"; }
grep -q '(from develop)' "$work/defaultbase.log" && [ "$(git -C "$repo" rev-parse HEAD~1)" = "$base" ] \
  || { cat "$work/defaultbase.log"; fail "the run did not start from develop by default"; }

echo "PASS orch smoke test"
