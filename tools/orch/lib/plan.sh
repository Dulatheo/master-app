# The planned path shared by feature, bug and refactor: Claude plans (a bug's plan is its
# diagnosis), Codex reviews the plan, a human approves it, Claude implements it. The prompts
# differ by scenario (scenario_prompt); the steps do not.

# scenario_prompt <role>: the prompt file name (in prompts/) for plan, plan-review or implement.
scenario_prompt() {
  case "$SCENARIO:$1" in
    bug:plan) echo diagnose ;;
    bug:plan-review) echo diagnosis-review ;;
    bug:implement) echo implement-fix ;;
    refactor:plan) echo refactor-plan ;;
    refactor:plan-review) echo refactor-plan-review ;;
    epic:plan) echo epic-plan ;;
    epic:plan-review) echo epic-plan-review ;;
    *:plan-review) echo arch-review ;;
    *:implement) echo implement-plan ;;
    *) echo "$1" ;;
  esac
}

plan_label() { if [ "$SCENARIO" = bug ]; then echo diagnosis; else echo plan; fi; }

# plan_accept <answer-file>: an epic's plan holds its task list, which must be valid (lib/epic.sh).
# With PLAN_MAY_REFUSE=1 an invalid one sets PLAN_REFUSED instead of stopping the run.
plan_accept() { if [ "$SCENARIO" = epic ]; then epic_accept "$1"; fi; }

step_plan() {
  local out="$RUN_DIR/plan-1.prompt.md"
  prompt_file plan-1 "$ORCH_DIR/prompts/$(scenario_prompt plan).md" task
  design_list >> "$out"
  plan_language "$out"
  claude_run plan-1 "$out" read
  plan_accept "$RUN_DIR/plan-1.md"
  cp "$RUN_DIR/plan-1.md" "$RUN_DIR/plan.md"
  PLAN_VERSION=1
}

# Codex checks the plan; on a medium or high finding Claude revises it once and Codex checks again.
# A refactoring worker of an epic (--plan-approved) skips it: the epic's review and approval
# already covered its task.
step_arch_review() {
  if [ "${PLAN_PREAPPROVED:-0}" = 1 ]; then
    log "plan review skipped: the epic's approved plan covers this task"
    return
  fi
  arch_check
  if [ "$(jq -r '.verdict' "$ARCH_REVIEW")" = changes ]; then
    revise_plan "Review" "$(arch_findings)"
    arch_check
  fi
}

arch_check() {
  local step="arch-review-$PLAN_VERSION" out images=()
  out="$RUN_DIR/$step.prompt.md"
  prompt_file "$step" "$ORCH_DIR/prompts/$(scenario_prompt plan-review).md" task
  printf '\n## Plan\n\n' >> "$out"; cat "$RUN_DIR/plan.md" >> "$out"
  design_list >> "$out"
  while IFS= read -r image; do images+=("$image"); done < <(design_images)
  codex_run "$step" "$out" "$ORCH_DIR/schemas/arch-review.json" ${images[@]+"${images[@]}"}
  ARCH_REVIEW="$RUN_DIR/$step.json"
  log "review of $(plan_label) v$PLAN_VERSION: $(jq -r '.verdict' "$ARCH_REVIEW")"
  log_findings "$ARCH_REVIEW"
}

arch_findings() {
  jq -r '.findings[] | "- [\(.severity)] \(.title)\n  \(.detail)"' "$ARCH_REVIEW"
}

revise_plan() { # <source> <feedback>
  local step="plan-$((PLAN_VERSION + 1))" out
  out="$RUN_DIR/$step.prompt.md"
  prompt_file "$step" "$ORCH_DIR/prompts/plan-revise.md"
  printf '\n## %s\n\n%s\n' "$1" "$2" >> "$out"
  if [ "$SCENARIO" = epic ]; then epic_revise_context >> "$out"; fi
  plan_language "$out"
  claude_run "$step" "$out" read
  plan_accept "$RUN_DIR/$step.md"
  if [ -n "${PLAN_REFUSED:-}" ]; then return 0; fi
  PLAN_VERSION=$((PLAN_VERSION + 1))
  cp "$RUN_DIR/$step.md" "$RUN_DIR/plan.md"
  save_state
}

# plan_feedback <feedback>: the human's feedback becomes the next version, which the reviewer
# checks. A failure of Claude or the network dies before the comment is marked handled, so a resume
# tries it again. A task list that stays invalid after its repair is different: the same revision
# would most likely fail the same way, and issue_answer reads the oldest comment first, so a newer
# one could never get past it. The plan stays as it was, the human is told why in the issue and the
# run asks again; the comment is still there to reword.
plan_feedback() {
  PLAN_REFUSED=; PLAN_MAY_REFUSE=1
  revise_plan "Feedback from the human reviewer" "$1"
  PLAN_MAY_REFUSE=0
  issue_handled
  if [ -n "$PLAN_REFUSED" ]; then
    log "the feedback could not be applied, $(plan_label) v$PLAN_VERSION stays: $PLAN_REFUSED"
    issue_note "$(printf 'The last comment could not be applied: the revised task list stayed invalid after a repair.\n\n%s\n\n**%s v%s** stays as it was. Reply with what to change again, `/approve` this version or `/reject`.' \
      "$PLAN_REFUSED" "$(plan_title)" "$PLAN_VERSION")"
    PLAN_REFUSED=
    return 0
  fi
  arch_check
  save_state
}

# The human approves, rejects, or sends feedback that Claude folds in before Codex checks again.
# With an issue the plan goes there and the answer comes from the issue or the terminal, whichever
# is first; without one the plan is shown in the terminal. --approve-plan approves without asking
# unless a high finding is open. Only an explicit n rejects: anything else typed (Enter, or a y in
# another keyboard layout) asks again.
step_approve_plan() {
  local feedback high show=1
  if [ "${PLAN_PREAPPROVED:-0}" = 1 ]; then
    log "$(plan_label) v$PLAN_VERSION approved with the epic's plan"
    return
  fi
  while :; do
    high=$(jq '[.findings[] | select(.severity == "high")] | length' "$ARCH_REVIEW")
    post_plan
    if [ "$APPROVE_PLAN" = 1 ]; then
      [ "$high" = 0 ] || stop "the plan has an open high finding, so --approve-plan does not apply; see $ARCH_REVIEW. Resume without it to answer the plan with feedback: tools/orch/orch resume $RUN_ID"
      issue_note "Approved with \`--approve-plan\`."
      log "$(plan_label) v$PLAN_VERSION approved by --approve-plan"
      return
    fi
    if [ $show = 1 ]; then show_plan; show=0; fi
    plan_answer
    case "$PLAN_ANSWER" in
      approve)
        issue_handled
        log "$(plan_label) v$PLAN_VERSION approved in issue #$ISSUE"; return ;;
      y|Y|yes)
        issue_note "Approved in the terminal."
        log "$(plan_label) v$PLAN_VERSION approved"; return ;;
      reject|n|N|no)
        issue_handled
        issue_reject
        stop "$(plan_label) rejected; it stays in $RUN_DIR/plan.md" ;;
      feedback)
        log "feedback on the $(plan_label) from issue #$ISSUE"
        plan_feedback "$ISSUE_FEEDBACK"
        show=1 ;;
      e|E|edit)
        feedback=$(ask "Your feedback (one line):") || feedback=
        [ -n "$feedback" ] || continue
        plan_feedback "$feedback"
        show=1 ;;
      *)
        if printf '%s' "$PLAN_ANSWER" | LC_ALL=C grep -q '[^ -~]'; then
          printf 'Type y, n or e in the English keyboard layout ("%s" is not Latin).\n' "$PLAN_ANSWER" >> "$ORCH_TTY_OUT"
        else
          printf 'Type y, n or e.\n' >> "$ORCH_TTY_OUT"
        fi ;;
    esac
  done
}

# The plan for the terminal: the whole plan, or with an issue only where to read it.
show_plan() {
  has_tty || return 0
  {
    if [ -n "${ISSUE:-}" ]; then
      printf '\n===== %s v%s: issue #%s %s =====\n' "$(plan_label)" "$PLAN_VERSION" "$ISSUE" "$ISSUE_URL"
      printf '%s review: %s\n' "$(reviewed_by "$ARCH_REVIEW")" "$(jq -r '.verdict' "$ARCH_REVIEW")"
    else
      printf '\n===== %s v%s (%s) =====\n\n' "$(plan_label)" "$PLAN_VERSION" "$RUN_DIR/plan.md"
      cat "$RUN_DIR/plan.md"
      printf '\n===== %s review: %s =====\n' "$(reviewed_by "$ARCH_REVIEW")" "$(jq -r '.verdict' "$ARCH_REVIEW")"
    fi
    arch_findings
  } >> "$ORCH_TTY_OUT"
}

# plan_answer: sets PLAN_ANSWER to a line typed in the terminal, or to approve, reject or feedback
# from the issue. The issue is read again every ORCH_POLL_SECONDS while the terminal is quiet. The
# run pauses when nobody can answer: no terminal and no answer in the issue yet, or the terminal
# input ended.
plan_answer() {
  local prompt status line started
  prompt="Approve the $(plan_label)? [y]es / [n]o / [e]dit with feedback:"
  if [ -n "${ISSUE:-}" ]; then prompt="Approve the $(plan_label)? [y]es / [n]o / [e]dit, here or in issue #$ISSUE:"; fi
  if has_tty; then printf '%s ' "$prompt" >> "$ORCH_TTY_OUT"; fi
  while :; do
    if issue_answer; then
      PLAN_ANSWER=$ISSUE_REPLY
      if has_tty; then printf '(answered in issue #%s: %s)\n' "$ISSUE" "$ISSUE_REPLY" >> "$ORCH_TTY_OUT"; fi
      return
    fi
    has_tty || pause "waiting for $(plan_label) approval: ${ISSUE_URL:-$RUN_DIR/plan.md}"
    if [ -z "${ISSUE:-}" ]; then
      { read -r line <&3; } 2>/dev/null || pause "no answer to the $(plan_label) approval: $RUN_DIR/plan.md"
      PLAN_ANSWER=$line; return
    fi
    status=0; started=$SECONDS
    { read -r -t "$ORCH_POLL_SECONDS" line <&3; } 2>/dev/null || status=$?
    if [ $status = 0 ]; then PLAN_ANSWER=$line; return; fi
    # A timeout reads the issue again; the end of the input means nobody is at the terminal. Bash
    # 3.2 returns 1 for both, so a read that failed before the timeout ran out is the end.
    [ $status -gt 128 ] || [ $((SECONDS - started)) -ge "$ORCH_POLL_SECONDS" ] \
      || pause "no answer to the $(plan_label) approval: $ISSUE_URL"
  done
}

step_implement_plan() {
  local out="$RUN_DIR/implement-plan.prompt.md"
  prompt_file implement-plan "$ORCH_DIR/prompts/$(scenario_prompt implement).md" task
  plan_and_design "$out"
  claude_run implement-plan "$out"
}
