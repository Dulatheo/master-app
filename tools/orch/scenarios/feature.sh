# feature: a change worth planning. Codex gives an opinion, Claude gives its own after reading
# Codex's, an optional design comes from Claude Design; then the planned path (lib/plan.sh):
# Claude plans, Codex reviews the plan's architecture, a human approves it, Claude implements it;
# then the shared review, security, commit and publish steps.

scenario_feature() {
  run_steps codex_opinion claude_opinion design plan arch_review approve_plan implement_plan review security commit publish copilot
}

step_codex_opinion() {
  prompt_file codex-opinion "$ORCH_DIR/prompts/opinion-codex.md" task
  codex_run codex-opinion "$RUN_DIR/codex-opinion.prompt.md" "$ORCH_DIR/schemas/opinion.json"
  jq -r '"Summary: \(.summary)\n\nApproach:\n\(.approach)\n\nRisks:\n\(.risks | map("- " + .) | join("\n"))\n\nQuestions:\n\(.questions | map("- " + .) | join("\n"))"' \
    "$RUN_DIR/codex-opinion.json" > "$RUN_DIR/codex-opinion.md"
}

step_claude_opinion() {
  local out="$RUN_DIR/claude-opinion.prompt.md"
  prompt_file claude-opinion "$ORCH_DIR/prompts/opinion-claude.md" task
  printf '\n## Codex opinion\n\n' >> "$out"; cat "$RUN_DIR/codex-opinion.md" >> "$out"
  claude_run claude-opinion "$out" read
  log "claude: $(design_verdict)"
}

# The "Design: needed — ..." line that ends Claude's opinion.
design_verdict() {
  grep -iE '^\**design:' "$RUN_DIR/claude-opinion.md" | tail -n 1 | tr -d '*' || true
}

# Whether to wait for a design: --design and --no-design decide; otherwise the human chooses,
# with Claude's recommendation as the default. A design given up front is imported right away.
step_design() {
  local recommended=n
  if [ -n "$DESIGN_SRC" ]; then import_design "$DESIGN_SRC"; DESIGN_MODE=given; return; fi
  if [ "$DESIGN_MODE" = auto ]; then
    case "$(design_verdict | tr '[:upper:]' '[:lower:]')" in *"design: needed"*) recommended=y ;; esac
    if choose "Prepare a Claude Design prompt for this change?" "$recommended"; then DESIGN_MODE=force; else DESIGN_MODE=skip; fi
    save_state
  fi
  [ "$DESIGN_MODE" = force ] || return 0

  if [ ! -s "$RUN_DIR/design-brief.md" ]; then
    prompt_file design-brief "$ORCH_DIR/prompts/design-brief.md"
    claude_run design-brief "$RUN_DIR/design-brief.prompt.md" read
  fi
  if command -v pbcopy >/dev/null 2>&1 && has_tty; then
    pbcopy < "$RUN_DIR/design-brief.md"
    log "the Claude Design prompt is in the clipboard"
  fi
  pause "waiting for the design. Prompt for Claude Design: $RUN_DIR/design-brief.md" "--design <zip-or-folder>"
}
