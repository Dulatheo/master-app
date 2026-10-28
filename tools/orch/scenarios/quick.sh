# quick: a small, clear change. Claude implements; then up to MAX_ROUNDS times the checks run,
# Codex reviews and Claude fixes. A failing check or a high finding after the last round stops
# the run with the changes left uncommitted for a human.

scenario_quick() {
  local round=0 checks_ok verdict

  prompt_file implement "$ORCH_DIR/prompts/implement.md" task
  claude_run implement "$RUN_DIR/implement.prompt.md"
  git add -A -N
  [ -n "$(git status --porcelain)" ] || stop "Claude made no changes: $(tail -n 5 "$RUN_DIR/implement.md")"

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

  if [ $checks_ok = 0 ]; then
    stop "checks still fail after $round fix round(s); see $CHECK_SUMMARY. The changes are uncommitted on $BRANCH."
  fi
  if jq -e '[.findings[] | select(.severity == "high")] | length > 0' "$REVIEW" >/dev/null; then
    stop "a high-severity finding is still open after $round fix round(s); see $REVIEW. The changes are uncommitted on $BRANCH."
  fi

  finish_prompt "$round"
  claude_answer finish "$RUN_DIR/finish.prompt.md" "$ORCH_DIR/schemas/finish.json"
  commit_change "$RUN_DIR/finish.out.json"

  if [ "$OPEN_PR" = 1 ]; then
    if confirm "Push $BRANCH and open a PR against ${BASE#origin/}?"; then
      open_pr "$RUN_DIR/finish.out.json" "$round"
    else
      log "not pushed; the commit stays on $BRANCH"
    fi
  fi
  log "done: branch $BRANCH${PR_URL:+, $PR_URL}; Claude at API prices: \$$(total_cost); logs in $RUN_DIR"
}

# The task, the implementer's summary and the diff: all the commit text is written from.
finish_prompt() { # <last round>
  local out="$RUN_DIR/finish.prompt.md" last="$RUN_DIR/implement.md"
  if [ "$1" -gt 0 ]; then last="$RUN_DIR/fix-$1.md"; fi
  prompt_file finish "$ORCH_DIR/prompts/finish.md" task
  printf '\n## Implementer summary\n\n' >> "$out"; cat "$last" >> "$out"
  printf '\n## Diff against %s\n\n```diff\n' "$BASE" >> "$out"
  diff_excerpt >> "$out"
  printf '```\n' >> "$out"
}

# The diff against the base, cut at 200,000 characters with a note. Cutting in the shell rather
# than with `| head` keeps git from dying of SIGPIPE, which pipefail would turn into a failed run.
diff_excerpt() {
  local limit=200000 diff
  diff=$(git diff "$BASE")
  if [ ${#diff} -gt $limit ]; then
    printf '%s\n[diff cut at %s characters; run git diff %s for the rest]\n' "${diff:0:$limit}" "$limit" "$BASE"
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

# The diff goes into the prompt; a very large one is cut and Codex reads the files itself.
review_prompt() { # <round>
  local out="$RUN_DIR/review-$1.prompt.md"
  prompt_file "review-$1" "$ORCH_DIR/prompts/review.md" task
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
