# Run state, so a run can pause (waiting for a design or a plan approval) or stop on a problem
# and continue later with `orch resume <id>`. The state is KEY=value lines in state.env, written
# with printf %q and sourced back.

# --approve-plan is not saved: it approves for the invocation that passes it, so a resume after a
# stop asks again (or takes it again). --plan-approved is saved (PLAN_PREAPPROVED): the epic's
# approval it stands for holds for the whole worker run.
STATE_VARS="SCENARIO BASE BRANCH MAX_ROUNDS OPEN_PR SECURITY_STRICT DESIGN_MODE DESIGN_SRC PLAN_VERSION
  ARCH_REVIEW RED_TEST LAST_ROUND DONE_STEPS USE_ISSUE ISSUE ISSUE_URL ISSUE_PLAN ISSUE_SEEN REVIEWER
  PR COPILOT_ROUND EPIC_APPROVING EPIC_REPLANS EPIC_FIXES EPIC_ROUND PLAN_PREAPPROVED"

save_state() {
  local var
  : > "$RUN_DIR/state.env"
  for var in $STATE_VARS; do printf '%s=%q\n' "$var" "${!var:-}" >> "$RUN_DIR/state.env"; done
}

step_done() { case " $DONE_STEPS " in *" $1 "*) return 0 ;; esac; return 1; }

# run_steps <step...>: runs step_<name> for each step not done yet, saving the state after each.
run_steps() {
  local step
  for step in "$@"; do
    if step_done "$step"; then continue; fi
    "step_$step"
    DONE_STEPS="$DONE_STEPS $step"
    save_state
  done
}

# Exit code 3: the run is waiting for something from a human and continues with resume.
pause() { # <message> [extra resume arguments]
  save_state
  log "paused: $1"
  log "continue with: tools/orch/orch resume $RUN_ID${2:+ $2}"
  exit 3
}
