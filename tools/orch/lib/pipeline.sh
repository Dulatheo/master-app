# Steps every scenario ends with: review and fix rounds, the commit, the push and PR (the security
# step between the review and the commit is in lib/security.sh).
# Each step_* function is one resumable step (see lib/state.sh).

# Up to MAX_ROUNDS times: the checks run, Codex reviews, Claude fixes. Code that fails its checks
# is not reviewed: Claude fixes the checks first, and the review comes once they pass. A failing
# check or a high finding after the last round stops the run with the changes left uncommitted for
# a human, who can fix them by hand and resume: the next attempt starts again from round 0.
step_review() {
  local round=0 checks_ok verdict before light
  git add -A -N
  [ -n "$(git status --porcelain)" ] || stop "Claude made no changes: $(tail -n 5 "$(last_summary 0)")"

  while :; do
    # A review left from an earlier attempt must not pass for this round's.
    rm -f "$RUN_DIR/review-$round.json" "$RUN_DIR/review-$round.tree"
    if run_checks "$round"; then
      checks_ok=1
      review_prompt "$round"
      snapshot_tree > "$RUN_DIR/review-$round.tree"
      # A review that follows an earlier one only checks the fixes (see ORCH_REVIEW_ROUNDS_EFFORT).
      light=0
      if [ -n "$(last_review_before "$round")" ]; then light=1; fi
      REVIEW_LIGHT=$light codex_run "review-$round" "$RUN_DIR/review-$round.prompt.md" "$ORCH_DIR/schemas/review.json"
      REVIEW="$RUN_DIR/review-$round.json"
      verdict=$(jq -r '.verdict' "$REVIEW")
      log "round $round: checks passed, review $verdict"
      log_findings "$REVIEW"
      if [ "$verdict" = approve ]; then break; fi
    else
      checks_ok=0
      log "round $round: checks failed; the review waits until they pass"
      log_failed_checks "$round"
    fi
    if [ "$round" -ge "$MAX_ROUNDS" ]; then break; fi
    round=$((round + 1))
    fix_prompt "$round"
    before=$(snapshot_tree)
    claude_run "fix-$round" "$RUN_DIR/fix-$round.prompt.md"
    git add -A -N
    log "fix round $round changed:"
    log_diff_stat "$before"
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

# log_failed_checks <round>: the checks that failed and the tests the JUnit reports name.
log_failed_checks() {
  sed -n 's/^FAIL /failed: /p' "$RUN_DIR/checks-$1.txt" | log_lines
  { grep '^- ' "$RUN_DIR/checks-$1.failures" 2>/dev/null || true; } | sed 's/^- /test: /' | log_lines
}

# The implementer's latest summary: the last fix round's, or the implementation's.
last_summary() { # <round>
  if [ "$1" -gt 0 ]; then echo "$RUN_DIR/fix-$1.md"
  elif [ -f "$RUN_DIR/implement-plan.md" ]; then echo "$RUN_DIR/implement-plan.md"
  else echo "$RUN_DIR/implement.md"; fi
}

# The task, the implementer's summaries and the changed files: all the commit text is written
# from. The diff itself would cost far more and adds little the summaries do not say.
finish_prompt() {
  local out="$RUN_DIR/finish.prompt.md" n=1
  prompt_file finish "$ORCH_DIR/prompts/finish.md" task
  printf '\n## Implementer summary\n\n' >> "$out"; cat "$(last_summary 0)" >> "$out"
  while [ $n -le "$LAST_ROUND" ]; do
    printf '\n## Fix round %s summary\n\n' $n >> "$out"; cat "$RUN_DIR/fix-$n.md" >> "$out"
    n=$((n + 1))
  done
  printf '\n## Changed files against %s\n\n```\n' "$BASE" >> "$out"
  git diff --stat=150 "$BASE" >> "$out"
  printf '```\n' >> "$out"
}

# snapshot_tree: the id of a git tree holding the working tree as it is now, written through a
# copy of the index so the real one stays as it was. Later rounds diff against it.
snapshot_tree() {
  local index="$RUN_DIR/snapshot.index"
  cp "$(git rev-parse --git-path index)" "$index"
  GIT_INDEX_FILE=$index git add -A
  GIT_INDEX_FILE=$index git write-tree
  rm -f "$index"
}

# last_review_before <round>: the round of the latest review before it, or nothing; rounds whose
# checks failed have none.
last_review_before() {
  local n=$(($1 - 1))
  while [ $n -ge 0 ]; do
    if [ -f "$RUN_DIR/review-$n.json" ] && [ -s "$RUN_DIR/review-$n.tree" ]; then echo $n; return; fi
    n=$((n - 1))
  done
}

# diff_excerpt [ref]: the diff against the base (or ref), cut at 200,000 characters.
diff_excerpt() { cut_diff "$(git diff "${1:-$BASE}")" "${1:-$BASE}"; }

# cut_diff <diff> <ref>: the diff, cut at 200,000 characters with a note. Cutting in the shell
# rather than with `| head` keeps git from dying of SIGPIPE, which pipefail would turn into a
# failed run.
cut_diff() {
  local limit=200000
  if [ ${#1} -gt $limit ]; then
    printf '%s\n[diff cut at %s characters; run git diff %s for the rest]\n' "${1:0:$limit}" "$limit" "$2"
  else
    printf '%s\n' "$1"
  fi
}
# The reviewer gets the changed files it would otherwise open itself: each command it runs resends
# the whole conversation, so a file in the prompt costs far less than a file read in a command.
# Modified files go in whole while they fit in ORCH_REVIEW_FILES_LIMIT characters together; the
# diff of a file that does not fit gets ORCH_REVIEW_CONTEXT_LINES lines of context instead of 3.
# New files are not repeated: their diff already holds all of them.
ORCH_REVIEW_FILES_LIMIT=${ORCH_REVIEW_FILES_LIMIT:-60000}
ORCH_REVIEW_CONTEXT_LINES=${ORCH_REVIEW_CONTEXT_LINES:-20}

# review_change [ref] [title]: the diff against the base (or ref) under the title (default: Diff)
# and the modified files in full, as prompt sections.
review_change() {
  local ref=${1:-$BASE} title=${2:-Diff} budget=$ORCH_REVIEW_FILES_LIMIT added deleted path size whole=() wide=() narrow=() diff
  while IFS=$'\t' read -r -d '' added deleted path; do
    if [ "$added" != - ] && [ -f "$path" ] && git cat-file -e "$ref:$path" 2>/dev/null; then
      size=$(wc -c < "$path" | tr -d ' ')
      if [ "$size" -le "$budget" ]; then whole+=("$path"); budget=$((budget - size)); narrow+=("$path")
      else wide+=("$path"); fi
    else
      narrow+=("$path")
    fi
  done < <(git -c core.quotepath=off diff --no-renames --numstat -z "$ref")
  diff=$(
    if [ ${#narrow[@]} -gt 0 ]; then git --literal-pathspecs diff --no-renames "$ref" -- "${narrow[@]}"; fi
    if [ ${#wide[@]} -gt 0 ]; then git --literal-pathspecs diff --no-renames -U"$ORCH_REVIEW_CONTEXT_LINES" "$ref" -- "${wide[@]}"; fi
  )
  printf '\n## %s\n\n```diff\n' "$title"
  cut_diff "$diff" "$ref"
  printf '```\n'
  [ ${#whole[@]} -gt 0 ] || [ ${#wide[@]} -gt 0 ] || return 0
  printf '\n## Changed files in full\n\nThe new version of each modified file, so you need not open it.\n'
  for path in ${whole[@]+"${whole[@]}"}; do
    printf '\n### %s\n\n````\n' "$path"
    cat "$path"
    if [ -n "$(tail -c 1 "$path")" ]; then printf '\n'; fi
    printf '````\n'
  done
  if [ ${#wide[@]} -gt 0 ]; then
    printf '\nNot shown in full (over the size limit); their diff above has %s lines of context:\n\n' "$ORCH_REVIEW_CONTEXT_LINES"
    printf -- '- %s\n' "${wide[@]}"
  fi
}

# prompt_file <name> <template> [task]: the template, plus the task when asked.
prompt_file() {
  local out="$RUN_DIR/$1.prompt.md"
  cat "$2" > "$out"
  if [ "${3:-}" = task ]; then printf '\n## Task\n\n' >> "$out"; cat "$RUN_DIR/task.md" >> "$out"; fi
}

# plan_language <prompt-file>: the plan is written in Russian, for the human who approves it in the issue.
plan_language() { cat "$ORCH_DIR/prompts/plan-language.md" >> "$1"; }

# Appends the approved plan and the design file list when the run has them.
plan_and_design() { # <prompt-file>
  if [ -f "$RUN_DIR/plan.md" ]; then printf '\n## Approved plan\n\n' >> "$1"; cat "$RUN_DIR/plan.md" >> "$1"; fi
  design_list >> "$1"
}

# The first review gets the whole diff and the modified files in full (review_change); a very
# large diff is cut and the reviewer reads the rest itself.
# A later review gets the findings of the previous one, the implementer's notes since then, and
# only the changes since then: the previous review read the rest.
review_prompt() { # <round>
  local out="$RUN_DIR/review-$1.prompt.md" previous n
  previous=$(last_review_before "$1")
  prompt_file "review-$1" "$ORCH_DIR/prompts/review.md" task
  plan_and_design "$out"
  scenario_review_notes >> "$out"
  printf '\n## Base\n\n%s\n\n## Checks\n\n' "$BASE" >> "$out"
  cat "$CHECK_SUMMARY" >> "$out"
  if [ -z "$previous" ]; then
    review_change >> "$out"
    return
  fi
  printf '\n## Previous findings\n\n' >> "$out"
  jq -r '.findings[] | "- \(.severity): \(.file):\(.line // "-") \(.title)"' "$RUN_DIR/review-$previous.json" >> "$out"
  printf '\n## Implementer notes\n\n' >> "$out"
  n=$((previous + 1))
  while [ $n -le "$1" ]; do cat "$RUN_DIR/fix-$n.md" >> "$out"; printf '\n' >> "$out"; n=$((n + 1)); done
  printf '\n## Changed files against %s\n\n```\n' "$BASE" >> "$out"
  git diff --stat=150 "$BASE" >> "$out"
  printf '```\n' >> "$out"
  review_change "$(cat "$RUN_DIR/review-$previous.tree")" "Changes since the previous review" >> "$out"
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


# failed_tests_section <failures-file>: the failed tests from the JUnit reports, or nothing.
failed_tests_section() {
  [ -s "$1" ] || return 0
  printf '\nFailed tests, from the test reports:\n\n```\n'; cat "$1"; printf '```\n'
}

fix_prompt() { # <round>
  local out="$RUN_DIR/fix-$1.prompt.md" previous=$(($1 - 1))
  prompt_file "fix-$1" "$ORCH_DIR/prompts/fix.md"
  if grep -q '^FAIL' "$RUN_DIR/checks-$previous.txt"; then
    printf '\n## Failing checks\n\n' >> "$out"
    grep '^FAIL' "$RUN_DIR/checks-$previous.txt" >> "$out"
    failed_tests_section "$RUN_DIR/checks-$previous.failures" >> "$out"
    printf '\nLast lines of the check output:\n\n```\n' >> "$out"
    tail -n 80 "$RUN_DIR/checks-$previous.log" >> "$out"
    printf '```\n' >> "$out"
  fi
  # A round whose checks failed had no review.
  if [ -f "$RUN_DIR/review-$previous.json" ]; then
    printf '\n## Review findings\n\n' >> "$out"
    jq -r '.findings[] | "- [\(.severity)] \(.file):\(.line // "-") \(.title)\n  \(.detail)"' "$RUN_DIR/review-$previous.json" >> "$out"
  fi
}
