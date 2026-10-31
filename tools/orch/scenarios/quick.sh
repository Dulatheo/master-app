# quick: a small, clear change. Claude implements, then the shared review, security, commit and
# publish steps run (lib/pipeline.sh, lib/security.sh).

scenario_quick() { run_steps implement review security commit publish copilot; }

step_implement() {
  prompt_file implement "$ORCH_DIR/prompts/implement.md" task
  claude_run implement "$RUN_DIR/implement.prompt.md"
}
