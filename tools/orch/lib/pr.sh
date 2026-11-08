# Commit, push and pull request. The commit and PR text come from Claude (prompts/finish.md).
# ORCH_GH points at another executable in tests.

ORCH_GH=${ORCH_GH:-gh}

# commit_change <finish-json>: commits everything the run changed.
commit_change() {
  local finish=$1 body title
  body=$(jq -r '.commit_body' "$finish")
  title=$(commit_title "$finish")
  {
    printf '%s\n' "$title"
    if [ -n "$body" ]; then echo; echo "$body"; fi
    # Claude often adds its own co-author line; add one only when it did not.
    if ! printf '%s\n' "$body" | grep -qi '^Co-Authored-By: Claude'; then
      echo
      echo "Co-Authored-By: Claude <noreply@anthropic.com>"
    fi
  } > "$RUN_DIR/commit-message.txt"
  git add -A
  git commit -q -F "$RUN_DIR/commit-message.txt"
  log "committed $(git rev-parse --short HEAD): $title"
}

# commit_title <finish-json>: Claude's title, after the run's issue number ("#12: ...").
commit_title() {
  if [ -n "${ISSUE:-}" ]; then printf '#%s: ' "$ISSUE"; fi
  jq -r '.commit_title' "$1"
}

# open_pr <finish-json> <rounds>: pushes the branch and opens a PR against the base branch, without
# asking: the plan approval (or the task itself, for quick) is the go-ahead. --no-pr skips it.
open_pr() {
  local finish=$1 rounds=$2 base=${BASE#origin/} body="$RUN_DIR/pr-body.md" url
  {
    jq -r '.pr_body' "$finish"
    echo
    echo "## Orchestrator run"
    if [ -n "${ISSUE:-}" ]; then echo "- Closes #$ISSUE"; fi
    echo "- Run: \`$RUN_ID\`, $rounds fix round(s); Claude at API prices: \$$(total_cost) (a subscription is not billed per dollar)"
    echo "- Checks:"
    sed 's/^/  - /' "$CHECK_SUMMARY"
    echo "- $(reviewed_by "$REVIEW") review: $(jq -r '.verdict' "$REVIEW")"
    open_findings | sed 's/^/  - /'
    if [ -s "$RUN_DIR/security.md" ]; then echo "- Security:"; sed 's/^/  /' "$RUN_DIR/security.md"; fi
    if [ "$SCENARIO" = bug ]; then echo "- Regression test before the fix: $(red_test_note)"; fi
    if [ "$SCENARIO" = refactor ] && [ -n "$(changed_tests)" ]; then
      echo "- ⚠️ Test files changed in a refactoring (the tests should pin the behavior):"
      changed_tests | sed 's/^/  - /'
    fi
    if [ -n "${ISSUE:-}" ] && [ -f "$RUN_DIR/plan.md" ]; then
      printf -- '- Approved %s: v%s in #%s\n' "$(plan_label)" "$PLAN_VERSION" "$ISSUE"
    elif [ -f "$RUN_DIR/plan.md" ]; then
      printf '\n<details><summary>Approved %s (v%s)</summary>\n\n' "$(plan_label)" "$PLAN_VERSION"
      cat "$RUN_DIR/plan.md"
      printf '\n</details>\n'
    fi
    if [ "$SCENARIO" = epic ]; then
      printf '\n## Tasks\n\n'; epic_status_view
      if [ -s "$RUN_DIR/epic/decisions.md" ]; then printf '\n## Decisions\n\n'; cat "$RUN_DIR/epic/decisions.md"; fi
    fi
    echo
    echo "🤖 Generated with [Claude Code](https://claude.com/claude-code)"
  } > "$body"
  git push -q -u origin "$BRANCH"
  url=$("$ORCH_GH" pr create --base "$base" --head "$BRANCH" --title "$(jq -r '.pr_title' "$finish")" --body-file "$body")
  log "opened $url"
  PR=${url##*/}
  save_state
}

# One line per finding the last review left open.
open_findings() {
  jq -r '.findings[] | "\(.severity): \(.file)\(if .line then ":\(.line)" else "" end) \(.title)"' "$REVIEW"
}
