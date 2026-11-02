# bug: find the cause before fixing. Claude diagnoses (lib/plan.sh with the diagnose prompt),
# Codex checks the diagnosis, a human approves it; Claude writes the regression test alone and
# the checks must fail on it; then Claude fixes the bug and the shared steps follow.

scenario_bug() {
  run_steps plan arch_review approve_plan red_test implement_plan review security commit publish copilot
}

# The regression test has to fail before the fix, or it does not reproduce the bug. Only test
# checks count: a failing build means the test does not compile (or something else is broken),
# and a passing build says nothing about the test. When the test checks pass, or a build fails,
# Claude gets one more try; then the run stops. When no test check covers the change (backend
# tests without ORCH_BACKEND_TESTS=1, web/), the run goes on with the test recorded as not run.
# A resume after a stop (a human fixed the test by hand) only checks again.
step_red_test() {
  local out="$RUN_DIR/red-test.prompt.md"
  if [ ! -s "$RUN_DIR/red-test.md" ]; then
    prompt_file red-test "$ORCH_DIR/prompts/red-test.md" task
    plan_and_design "$out"
    claude_run red-test "$out"
  fi
  git add -A -N
  [ -n "$(git status --porcelain)" ] || stop "Claude wrote no regression test: $(tail -n 5 "$RUN_DIR/red-test.md")"
  if red_check 0; then return; fi
  if [ ! -s "$RUN_DIR/red-test-1.md" ]; then
    out="$RUN_DIR/red-test-1.prompt.md"
    prompt_file red-test-1 "$ORCH_DIR/prompts/red-test-again.md"
    printf '\n## Checks\n\n' >> "$out"; cat "$CHECK_SUMMARY" >> "$out"
    failed_tests_section "${CHECK_LOG%.log}.failures" >> "$out"
    if [ "$RED_TEST" = broken ]; then
      printf '\nLast lines of the check output:\n\n```\n' >> "$out"; tail -n 80 "$CHECK_LOG" >> "$out"; printf '```\n' >> "$out"
    fi
    claude_run red-test-1 "$out"
    git add -A -N
  fi
  if red_check 1; then return; fi
  if [ "$RED_TEST" = broken ]; then
    stop "a build fails with the regression test in place, so nobody saw the test itself fail; see $CHECK_SUMMARY.$(resume_hint)"
  fi
  stop "the regression test passes without a fix, so it does not reproduce the bug; see $RUN_DIR/red-test-1.md.$(resume_hint)"
}

# red_check <n>: runs the checks and records RED_TEST; succeeds when the test failed or no test
# check ran.
red_check() {
  run_checks "red-$1" || true
  RED_TEST=$(red_verdict "$CHECK_SUMMARY")
  case "$RED_TEST" in
    passed|broken) return 1 ;;
    not-run) log "warning: no test check covers the regression test, so nobody saw it fail; see $CHECK_SUMMARY" ;;
    failed)
      if ! red_output_names_test; then
        RED_TEST=unconfirmed
        log "warning: a test check fails, but its output does not name the new test file; check that it fails for the right reason"
      else
        log "the regression test fails before the fix, as it should"
      fi ;;
  esac
  save_state
}

# red_verdict <check-summary>: broken (a build or generator failed), passed (test checks ran and
# passed), failed (a test check failed), or not-run (no test check ran).
red_verdict() {
  local status label ran=0 failed=0
  while read -r status label; do
    case "$status" in PASS|FAIL) ;; *) continue ;; esac
    if is_test_check "$label"; then
      ran=1
      if [ "$status" = FAIL ]; then failed=1; fi
    elif [ "$status" = FAIL ]; then
      echo broken; return
    fi
  done < "$1"
  if [ $failed = 1 ]; then echo failed; elif [ $ran = 1 ]; then echo passed; else echo not-run; fi
}

# Check labels from lib/checks.sh that run tests; ORCH_CHECKS_CMD runs one check called "checks".
is_test_check() { case "$1" in *test|*tests|checks) return 0 ;; esac; return 1; }

# Whether the output of a failing test check names one of the test files the change touches,
# by file name without the extension. A heuristic: test runners print the failing file or class.
red_output_names_test() {
  local file stem
  while IFS= read -r file; do
    [ -n "$file" ] || continue
    stem=$(basename "$file"); stem=${stem%%.*}
    if grep -qF "$stem" "$CHECK_LOG"; then return 0; fi
  done < <(changed_tests)
  return 1
}
