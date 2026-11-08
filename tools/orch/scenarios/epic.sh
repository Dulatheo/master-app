# epic: work that divides into tasks nobody can list in advance (the orchestrator-workers pattern).
# Claude on the plan model breaks the work into tasks (lib/epic.sh), the reviewer checks the
# breakdown and a human approves it.

scenario_epic() {
  run_steps plan arch_review approve_plan
  stop "the task list is approved; running its workers is not built yet"
}
