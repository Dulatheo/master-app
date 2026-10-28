#!/usr/bin/env bash
# Runs `orch quick` end to end in a throwaway repository, with stub Claude and Codex executables.
# No network, no tokens. Exits non-zero on the first failed expectation.
set -euo pipefail

ORCH=$(cd "$(dirname "$0")/.." && pwd)/orch
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }

# Stub Claude: edits greeting.txt on a plain call, returns the commit text on a schema call.
cat > "$work/claude" <<'EOF'
#!/usr/bin/env bash
echo "CALL $*" >> "$STUB_DIR/claude-calls"
cat > /dev/null
case " $* " in
  *" --json-schema "*)
    jq -n '{type: "result", subtype: "success", is_error: false, session_id: "stub-session", result: "",
            total_cost_usd: 0.01, structured_output: {commit_title: "Add a greeting", commit_body: "",
            pr_title: "Add a greeting", pr_body: "## Summary\n- greeting"}}' ;;
  *)
    echo hello >> greeting.txt
    # STUB_BIG=1 also writes a file larger than the diff limit in the prompts.
    if [ "${STUB_BIG:-0}" = 1 ]; then head -c 300000 /dev/zero | tr '\0' x | fold -w 100 > big.txt; fi
    jq -n '{type: "result", subtype: "success", is_error: false, session_id: "stub-session",
            result: "Added a greeting.", total_cost_usd: 0.02}' ;;
esac
EOF

# Stub Codex: STUB_REVIEW=fix-once asks for one change, then approves; always-high never approves.
cat > "$work/codex" <<'EOF'
#!/usr/bin/env bash
cat > "$STUB_DIR/codex-prompt-$(ls "$STUB_DIR" | grep -c codex-prompt)"
while [ $# -gt 0 ]; do [ "$1" = -o ] && out=$2; shift; done
calls=$(ls "$STUB_DIR" | grep -c codex-prompt)
finding='{severity: $s, file: "greeting.txt", line: 1, title: "Say it twice", detail: "One hello is not enough."}'
if [ "$STUB_REVIEW" = always-high ]; then
  jq -n --arg s high "{verdict: \"changes\", summary: \"no\", findings: [$finding]}" > "$out"
elif [ "$calls" = 1 ]; then
  jq -n --arg s medium "{verdict: \"changes\", summary: \"almost\", findings: [$finding]}" > "$out"
else
  jq -n '{verdict: "approve", summary: "fine", findings: []}' > "$out"
fi
EOF
# Stub Copilot: wraps its JSON in prose and a code fence, as a chat model may.
cat > "$work/copilot" <<'EOF'
#!/usr/bin/env bash
printf 'Here is the review:\n```json\n%s\n```\n' '{"verdict": "changes", "summary": "two notes",
  "findings": [{"severity": "medium", "file": "greeting.txt", "line": 1, "title": "Inline note", "detail": "On a line."},
               {"severity": "low", "file": "README.md", "line": null, "title": "General note", "detail": "Not on a line."}]}'
EOF

# Stub gh: prints a PR diff and stores each posted review; STUB_REJECT_LINES=1 rejects line comments.
cat > "$work/gh" <<'EOF'
#!/usr/bin/env bash
case "$1 $2" in
  "pr diff") printf 'diff --git a/greeting.txt b/greeting.txt\n+hello\n' ;;
  "api repos/{owner}/{repo}/pulls/7/reviews")
    while [ $# -gt 0 ]; do [ "$1" = --input ] && input=$2; shift; done
    n=$(ls "$STUB_DIR" | grep -c posted)
    cp "$input" "$STUB_DIR/posted-$n.json"
    if [ "${STUB_REJECT_LINES:-0}" = 1 ] && jq -e '(.comments // []) | length > 0' "$input" >/dev/null; then exit 1; fi ;;
  *) echo "unexpected gh call: $*" >&2; exit 1 ;;
esac
EOF
chmod +x "$work/claude" "$work/codex" "$work/copilot" "$work/gh"

new_repo() { # <name>: a repository with one commit on main
  local repo="$work/$1"
  git init -q -b main "$repo"
  (cd "$repo" && git config user.email test@example.com && git config user.name Test \
    && echo "# test" > README.md && git add README.md && git commit -q -m init)
  echo "$repo"
}

run_orch() { # <repo> <stub-review> [orch args...]
  local repo=$1 review=$2; shift 2
  mkdir -p "$repo.stub"
  (cd "$repo" && STUB_DIR="$repo.stub" STUB_REVIEW=$review ORCH_CLAUDE="$work/claude" ORCH_CODEX="$work/codex" \
    ORCH_CHECKS_CMD=true "$ORCH" quick "Add a greeting" --no-pr "$@")
}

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
[ "$(grep -c "^CALL" "$repo.stub/claude-calls")" = 3 ] || fail "expected implement, fix and finish calls"
grep '^CALL' "$repo.stub/claude-calls" | sed -n 2p | grep -q -- '--resume stub-session' || fail "the fix did not resume the session"
grep '^CALL' "$repo.stub/claude-calls" | sed -n 1p | grep -q -- '--model sonnet' || fail "implement does not default to Sonnet"
finish_call=$(grep '^CALL' "$repo.stub/claude-calls" | sed -n 3p)
case "$finish_call" in *--resume*) fail "the commit text resumed the implementation session" ;; esac
case "$finish_call" in *"--model haiku"*) ;; *) fail "the commit text does not use Haiku" ;; esac
grep -q '^+hello' "$repo/.orch/runs/"*/finish.prompt.md || fail "the commit text prompt has no diff"
grep -q 'greeting.txt' "$repo.stub/codex-prompt-0" || fail "the review prompt has no diff of the new file"
grep -q 'Say it twice' "$repo.stub/codex-prompt-1" || fail "the second review does not see the previous findings"
cd "$work"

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
grep -q 'diff cut at 200000 characters' "$repo/.orch/runs/"*/finish.prompt.md || fail "the commit text prompt does not say the diff was cut"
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
stub=$(review_pr rejected STUB_REJECT_LINES=1)
jq -e '(.comments == null) and (.body | contains("Inline note")) and (.body | contains("greeting.txt:1"))' \
  "$stub/posted-1.json" >/dev/null || fail "a rejected line comment did not fall back to the body"

echo "PASS orch smoke test"
