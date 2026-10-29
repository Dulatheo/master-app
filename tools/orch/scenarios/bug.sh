# bug: find the cause before fixing. Claude diagnoses (lib/plan.sh with the diagnose prompt),
# Codex checks the diagnosis, a human approves it; Claude writes the regression test alone and
# the checks must fail on it; then Claude fixes the bug and the shared steps follow.

scenario_bug() {
  run_steps plan arch_review approve_plan red_test implement_plan review security commit publish
}

# The regression test has to fail before the fix, or it does not reproduce the bug. When the
# checks pass, Claude gets one try to make the test reproduce it; when no check covers the
# changed paths (backend tests without ORCH_BACKEND_TESTS=1, web/), it is recorded as not run.
# A resume after a stop (a human fixed the test by hand) only checks again.
step_red_test() {
  local out="$RUN_DIR/red-test.prompt.md"
  if [ ! -s "$RUN_DIR/red-test.md" ]; then
    prompt_file red-test "$ORCH_DIR/prompts/red-test.md"
    plan_and_design "$out"
    claude_run red-test "$out"
  fi
  git add -A -N
  [ -n "$(git status --porcelain)" ] || stop "Claude wrote no regression test: $(tail -n 5 "$RUN_DIR/red-test.md")"
  if red_check 0; then return; fi
  if [ ! -s "$RUN_DIR/red-test-1.md" ]; then
    out="$RUN_DIR/red-test-1.prompt.md"
    prompt_file red-test-1 "$ORCH_DIR/prompts/red-test-again.md"
    printf '\n## Checks (all passed)\n\n' >> "$out"; cat "$CHECK_SUMMARY" >> "$out"
    claude_run red-test-1 "$out"
    git add -A -N
  fi
  red_check 1 || stop "the regression test passes without a fix, so it does not reproduce the bug; see $RUN_DIR/red-test-1.md.$(resume_hint)"
}

# red_check <n>: succeeds when a check failed (the test reproduces the bug) or when no check ran.
red_check() {
  if run_checks "red-$1"; then
    if grep -q '^PASS' "$CHECK_SUMMARY"; then RED_TEST=passed; return 1; fi
    RED_TEST=not-run
    log "warning: no check covers the regression test, so nobody saw it fail; see $CHECK_SUMMARY"
  else
    RED_TEST=failed
    log "the regression test fails before the fix, as it should"
  fi
  save_state
}
