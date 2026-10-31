# refactor: change the structure, keep the behavior. Claude plans the moves (lib/plan.sh with the
# refactor prompts), Codex reviews the plan against docs/architecture.md, a human approves it,
# Claude implements it; the review treats any change in behavior as high, and a changed test
# file is called out in the PR.

scenario_refactor() {
  run_steps plan arch_review approve_plan implement_plan review security commit publish copilot
}
