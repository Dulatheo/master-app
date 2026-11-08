# epic: work that divides into tasks nobody can list in advance (the orchestrator-workers pattern).
# Claude on the plan model breaks the work into tasks (lib/epic.sh), the reviewer checks the
# breakdown and a human approves it. Then each task runs as its own orch run, one at a time, and
# the orchestrator reads each result and decides what happens next.

scenario_epic() {
  run_steps plan arch_review approve_plan epic_workers
  stop "every task is done; the final review of the epic is not built yet"
}

step_epic_workers() { epic_run_queue; }

# orch status <run-id>: where an epic stands.
status_command() {
  [ $# -ge 1 ] || die "status needs a run id (a folder in .orch/runs/)"
  RUN_ID=${1%/}; RUN_ID=${RUN_ID##*/}
  RUN_DIR="$REPO_ROOT/.orch/runs/$RUN_ID"
  [ -f "$RUN_DIR/state.env" ] || { RUN_DIR=; die "no run $RUN_ID in .orch/runs/"; }
  . "$RUN_DIR/state.env"
  [ "$SCENARIO" = epic ] || die "run $RUN_ID is a $SCENARIO run; status shows epics"
  [ -f "$(epic_tasks)" ] || die "epic $RUN_ID has no task list yet"
  epic_status_view
  printf '\nClaude at API prices: $%s\n' "$(total_cost)"
  if [ -s "$RUN_DIR/epic/decisions.md" ]; then printf '\nDecisions so far:\n'; cat "$RUN_DIR/epic/decisions.md"; fi
}
