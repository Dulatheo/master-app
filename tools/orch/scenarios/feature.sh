# feature: a change worth planning. Codex gives an opinion, Claude gives its own after reading
# Codex's, an optional design comes from Claude Design, Claude plans, Codex reviews the plan's
# architecture, a human approves the plan; then the shared review, security, commit and publish
# steps.

scenario_feature() {
  run_steps codex_opinion claude_opinion design plan arch_review approve_plan implement_plan review security commit publish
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

step_plan() {
  local out="$RUN_DIR/plan-1.prompt.md"
  prompt_file plan-1 "$ORCH_DIR/prompts/plan.md"
  design_list >> "$out"
  claude_run plan-1 "$out" read
  cp "$RUN_DIR/plan-1.md" "$RUN_DIR/plan.md"
  PLAN_VERSION=1
}

# Codex checks the plan; on a medium or high finding Claude revises it once and Codex checks again.
step_arch_review() {
  arch_check
  if [ "$(jq -r '.verdict' "$ARCH_REVIEW")" = changes ]; then
    revise_plan "Architecture review" "$(arch_findings)"
    arch_check
  fi
}

arch_check() {
  local step="arch-review-$PLAN_VERSION" out images=()
  out="$RUN_DIR/$step.prompt.md"
  prompt_file "$step" "$ORCH_DIR/prompts/arch-review.md" task
  printf '\n## Plan\n\n' >> "$out"; cat "$RUN_DIR/plan.md" >> "$out"
  design_list >> "$out"
  while IFS= read -r image; do images+=("$image"); done < <(design_images)
  codex_run "$step" "$out" "$ORCH_DIR/schemas/arch-review.json" ${images[@]+"${images[@]}"}
  ARCH_REVIEW="$RUN_DIR/$step.json"
  log "architecture review of plan v$PLAN_VERSION: $(jq -r '.verdict' "$ARCH_REVIEW")"
}

arch_findings() {
  jq -r '.findings[] | "- [\(.severity)] \(.title)\n  \(.detail)"' "$ARCH_REVIEW"
}

revise_plan() { # <source> <feedback>
  local step="plan-$((PLAN_VERSION + 1))" out
  out="$RUN_DIR/$step.prompt.md"
  prompt_file "$step" "$ORCH_DIR/prompts/plan-revise.md"
  printf '\n## %s\n\n%s\n' "$1" "$2" >> "$out"
  claude_run "$step" "$out" read
  PLAN_VERSION=$((PLAN_VERSION + 1))
  cp "$RUN_DIR/$step.md" "$RUN_DIR/plan.md"
  save_state
}

# The human approves, rejects, or sends feedback that Claude folds in before Codex checks again.
# --approve-plan approves without asking unless a high finding is open.
step_approve_plan() {
  local answer feedback high
  while :; do
    high=$(jq '[.findings[] | select(.severity == "high")] | length' "$ARCH_REVIEW")
    if [ "$APPROVE_PLAN" = 1 ]; then
      [ "$high" = 0 ] || stop "the plan has an open high finding, so --approve-plan does not apply; see $ARCH_REVIEW. Resume without it to answer the plan with feedback: tools/orch/orch resume $RUN_ID"
      log "plan v$PLAN_VERSION approved by --approve-plan"
      return
    fi
    has_tty || pause "waiting for plan approval: $RUN_DIR/plan.md"
    {
      printf '\n===== Plan v%s (%s) =====\n\n' "$PLAN_VERSION" "$RUN_DIR/plan.md"
      cat "$RUN_DIR/plan.md"
      printf '\n===== Architecture review: %s =====\n' "$(jq -r '.verdict' "$ARCH_REVIEW")"
      arch_findings
    } > /dev/tty
    answer=$(ask "Approve the plan? [y]es / [n]o / [e]dit with feedback:")
    case "$answer" in
      y|Y|yes) log "plan v$PLAN_VERSION approved"; return ;;
      e|E|edit)
        feedback=$(ask "Your feedback (one line):")
        [ -n "$feedback" ] || continue
        revise_plan "Feedback from the human reviewer" "$feedback"
        arch_check
        save_state ;;
      *) stop "plan rejected; it stays in $RUN_DIR/plan.md" ;;
    esac
  done
}

step_implement_plan() {
  local out="$RUN_DIR/implement-plan.prompt.md"
  prompt_file implement-plan "$ORCH_DIR/prompts/implement-plan.md"
  plan_and_design "$out"
  claude_run implement-plan "$out"
}
