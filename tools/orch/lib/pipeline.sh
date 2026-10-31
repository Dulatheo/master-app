# Steps every scenario ends with: review and fix rounds, the commit, the push and PR (the security
# step between the review and the commit is in lib/security.sh).
# Each step_* function is one resumable step (see lib/state.sh).

# Up to MAX_ROUNDS times: the checks run, Codex reviews, Claude fixes. A failing check or a high
# finding after the last round stops the run with the changes left uncommitted for a human,
# who can fix them by hand and resume: the next attempt starts again from round 0.
step_review() {
  local round=0 checks_ok verdict
  git add -A -N
  [ -n "$(git status --porcelain)" ] || stop "Claude made no changes: $(tail -n 5 "$(last_summary 0)")"

  while :; do
    if run_checks "$round"; then checks_ok=1; else checks_ok=0; fi
    review_prompt "$round"
    codex_run "review-$round" "$RUN_DIR/review-$round.prompt.md" "$ORCH_DIR/schemas/review.json"
    REVIEW="$RUN_DIR/review-$round.json"
    verdict=$(jq -r '.verdict' "$REVIEW")
    log "round $round: checks $([ $checks_ok = 1 ] && echo passed || echo failed), review $verdict"
    if [ $checks_ok = 1 ] && [ "$verdict" = approve ]; then break; fi
    if [ "$round" -ge "$MAX_ROUNDS" ]; then break; fi
    round=$((round + 1))
    fix_prompt "$round"
    claude_run "fix-$round" "$RUN_DIR/fix-$round.prompt.md"
    git add -A -N
  done
  LAST_ROUND=$round

  if [ $checks_ok = 0 ]; then
    stop "checks still fail after $round fix round(s); see $CHECK_SUMMARY. Fix by hand and run: tools/orch/orch resume $RUN_ID"
  fi
  if jq -e '[.findings[] | select(.severity == "high")] | length > 0' "$REVIEW" >/dev/null; then
    stop "a high-severity finding is still open after $round fix round(s); see $REVIEW. Fix by hand and run: tools/orch/orch resume $RUN_ID"
  fi
}

step_commit() {
  finish_prompt
  claude_answer finish "$RUN_DIR/finish.prompt.md" "$ORCH_DIR/schemas/finish.json"
  commit_change "$RUN_DIR/finish.out.json"
}

step_publish() {
  REVIEW="$RUN_DIR/review-$LAST_ROUND.json"; CHECK_SUMMARY="$RUN_DIR/checks-$LAST_ROUND.txt"
  # A security fix reran the checks after the review.
  if [ -f "$RUN_DIR/checks-security.txt" ]; then CHECK_SUMMARY="$RUN_DIR/checks-security.txt"; fi
  if [ "$OPEN_PR" = 1 ]; then open_pr "$RUN_DIR/finish.out.json" "$LAST_ROUND"; fi
}

# The last step: Copilot's rounds on the PR (lib/copilot.sh), then the summary line.
step_copilot() {
  copilot_rounds
  log "done: branch $BRANCH${PR:+, PR #$PR}; Claude at API prices: \$$(total_cost); logs in $RUN_DIR"
}

# The implementer's latest summary: the last fix round's, or the implementation's.
last_summary() { # <round>
  if [ "$1" -gt 0 ]; then echo "$RUN_DIR/fix-$1.md"
  elif [ -f "$RUN_DIR/implement-plan.md" ]; then echo "$RUN_DIR/implement-plan.md"
  else echo "$RUN_DIR/implement.md"; fi
}

# The task, the implementer's summary and the diff: all the commit text is written from.
finish_prompt() {
  local out="$RUN_DIR/finish.prompt.md"
  prompt_file finish "$ORCH_DIR/prompts/finish.md" task
  printf '\n## Implementer summary\n\n' >> "$out"; cat "$(last_summary "$LAST_ROUND")" >> "$out"
  printf '\n## Diff against %s\n\n```diff\n' "$BASE" >> "$out"
  diff_excerpt >> "$out"
  printf '```\n' >> "$out"
}

# diff_excerpt [ref]: the diff against the base (or ref), cut at 200,000 characters with a note.
# Cutting in the shell rather than with `| head` keeps git from dying of SIGPIPE, which pipefail
# would turn into a failed run.
diff_excerpt() {
  local limit=200000 diff ref=${1:-$BASE}
  diff=$(git diff "$ref")
  if [ ${#diff} -gt $limit ]; then
    printf '%s\n[diff cut at %s characters; run git diff %s for the rest]\n' "${diff:0:$limit}" "$limit" "$ref"
  else
    printf '%s\n' "$diff"
  fi
}

# prompt_file <name> <template> [task]: the template, plus the task when asked.
prompt_file() {
  local out="$RUN_DIR/$1.prompt.md"
  cat "$2" > "$out"
  if [ "${3:-}" = task ]; then printf '\n## Task\n\n' >> "$out"; cat "$RUN_DIR/task.md" >> "$out"; fi
}

# Appends the approved plan and the design file list when the run has them.
plan_and_design() { # <prompt-file>
  if [ -f "$RUN_DIR/plan.md" ]; then printf '\n## Approved plan\n\n' >> "$1"; cat "$RUN_DIR/plan.md" >> "$1"; fi
  design_list >> "$1"
}

# The diff goes into the prompt; a very large one is cut and Codex reads the files itself.
review_prompt() { # <round>
  local out="$RUN_DIR/review-$1.prompt.md"
  prompt_file "review-$1" "$ORCH_DIR/prompts/review.md" task
  plan_and_design "$out"
  scenario_review_notes >> "$out"
  printf '\n## Base\n\n%s\n\n## Checks\n\n' "$BASE" >> "$out"
  cat "$CHECK_SUMMARY" >> "$out"
  if [ "$1" -gt 0 ]; then
    printf '\n## Previous findings\n\n' >> "$out"
    jq -r '.findings[] | "- \(.severity): \(.file):\(.line // "-") \(.title)"' "$RUN_DIR/review-$(($1 - 1)).json" >> "$out"
    printf '\n## Implementer notes\n\n' >> "$out"
    cat "$RUN_DIR/fix-$1.md" >> "$out"
  fi
  printf '\n## Diff\n\n```diff\n' >> "$out"
  diff_excerpt >> "$out"
  printf '```\n' >> "$out"
}

# What a reviewer of a bug fix or a refactoring checks on top of the usual (prompts/review-*.md).
scenario_review_notes() {
  if [ -f "$ORCH_DIR/prompts/review-$SCENARIO.md" ]; then cat "$ORCH_DIR/prompts/review-$SCENARIO.md"; fi
  if [ "$SCENARIO" = bug ]; then
    printf '\nThe regression test before the fix: %s.\n' "$(red_test_note)"
  fi
  if [ "$SCENARIO" = refactor ] && [ -n "$(changed_tests)" ]; then
    printf '\nTest files this refactoring changes:\n\n'; changed_tests | sed 's/^/- /'
  fi
}

red_test_note() {
  case "${RED_TEST:-}" in
    failed) echo "failed, as it should" ;;
    unconfirmed) echo "a test check failed, but its output does not name the new test; check it fails for the right reason" ;;
    not-run) echo "not run (no test check covers it)" ;;
    *) echo "unknown" ;;
  esac
}

# Test files the change touches: the regression test of a bug; in a refactoring, files that
# should not need to change.
changed_tests() {
  { git diff --name-only "$BASE"; git ls-files --others --exclude-standard; } | sort -u \
    | grep -E '(^|/)(Tests?|tests?|__tests__)/|Tests?\.(swift|kt)$|\.(test|spec)\.[jt]s$' || true
}


fix_prompt() { # <round>
  local out="$RUN_DIR/fix-$1.prompt.md" previous=$(($1 - 1))
  prompt_file "fix-$1" "$ORCH_DIR/prompts/fix.md"
  if grep -q '^FAIL' "$RUN_DIR/checks-$previous.txt"; then
    printf '\n## Failing checks\n\n' >> "$out"
    grep '^FAIL' "$RUN_DIR/checks-$previous.txt" >> "$out"
    printf '\nLast lines of the check output:\n\n```\n' >> "$out"
    tail -n 80 "$RUN_DIR/checks-$previous.log" >> "$out"
    printf '```\n' >> "$out"
  fi
  printf '\n## Review findings\n\n' >> "$out"
  jq -r '.findings[] | "- [\(.severity)] \(.file):\(.line // "-") \(.title)\n  \(.detail)"' "$RUN_DIR/review-$previous.json" >> "$out"
}
