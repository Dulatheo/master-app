# epic: work that divides into tasks nobody can list in advance (the orchestrator-workers pattern).
# Claude on the plan model breaks the work into tasks (lib/epic.sh), the reviewer checks the
# breakdown and a human approves it. Then each task runs as its own orch run, one at a time, and
# the orchestrator reads each result and decides what happens next. The combined change gets the
# checks, a review and the orchestrator's verdict, then one PR and Copilot's rounds.

scenario_epic() {
  run_steps plan arch_review approve_plan epic_workers epic_verify epic_publish copilot
}

step_epic_workers() { epic_keep_approved; epic_run_queue; }

# The combined change passes, or one fix task is added and the check runs again on its result.
step_epic_verify() {
  local round
  while :; do
    epic_run_queue
    round=${EPIC_ROUND:-0}
    epic_verify "$round"
    if [ "$EPIC_NEEDS_FIX" = 0 ]; then LAST_ROUND=$round; return; fi
    epic_add_fix "$round"
    EPIC_ROUND=$((round + 1))
    save_state
  done
}

# Everything is committed by the workers, so this is only the PR text and the PR.
step_epic_publish() {
  local out="$RUN_DIR/finish.prompt.md" report
  REVIEW="$RUN_DIR/review-$LAST_ROUND.json"; CHECK_SUMMARY="$RUN_DIR/checks-$LAST_ROUND.txt"
  [ "$OPEN_PR" = 1 ] || return 0
  prompt_file finish "$ORCH_DIR/prompts/finish.md" task
  for report in "$RUN_DIR"/epic/t*.report.md; do printf '\n'; cat "$report"; done >> "$out"
  printf '\n## Changed files against %s\n\n```\n' "$BASE" >> "$out"
  git diff --stat=150 "$BASE" >> "$out"
  printf '```\n' >> "$out"
  claude_answer finish "$out" "$ORCH_DIR/schemas/finish.json"
  open_pr "$RUN_DIR/finish.out.json" "$LAST_ROUND"
}

# orch status <run-id>: where an epic stands.
status_command() {
  [ $# -ge 1 ] || die "status needs a run id (a folder in .orch/runs/)"
  RUN_ID=${1%/}; RUN_ID=${RUN_ID##*/}
  RUN_DIR="$REPO_ROOT/.orch/runs/$RUN_ID"
  [ -f "$RUN_DIR/state.env" ] || { RUN_DIR=; die "no run $RUN_ID in .orch/runs/"; }
  # Only reads: the state file is parsed as data here, never run.
  SCENARIO=$(sed -n 's/^SCENARIO=//p' "$RUN_DIR/state.env" | head -n 1)
  [ "$SCENARIO" = epic ] || die "run $RUN_ID is a $SCENARIO run; status shows epics"
  [ -f "$(epic_tasks)" ] || die "epic $RUN_ID has no task list yet"
  epic_status_view
  printf '\nClaude at API prices: $%s\n' "$(total_cost)"
  if [ -s "$RUN_DIR/epic/decisions.md" ]; then printf '\nDecisions so far:\n'; cat "$RUN_DIR/epic/decisions.md"; fi
}
