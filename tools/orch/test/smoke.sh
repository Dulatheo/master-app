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
chmod +x "$work/claude" "$work/codex"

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

echo "PASS orch smoke test"
