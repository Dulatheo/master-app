# Runs the checks AGENTS.md lists for each changed area of the repository.
# Writes PASS/FAIL/SKIP lines to checks-<round>.txt and the full output to checks-<round>.log.
# ORCH_CHECKS_CMD replaces all of them with one command (used by tests).

# Files that differ from the base, committed or not, including new files.
# Markdown never needs a build, so a docs-only change runs no checks.
changed_files() {
  { git diff --name-only "$BASE"; git ls-files --others --exclude-standard; } | grep -v '\.md$' | sort -u || true
}

touches() { printf '%s\n' "$CHANGED" | grep -q "^$1"; }

check() { # <label> <command...>
  local label=$1; shift
  log "check: $label"
  printf '\n=== %s\n' "$label" >> "$CHECK_LOG"
  if "$@" >> "$CHECK_LOG" 2>&1; then echo "PASS $label" >> "$CHECK_SUMMARY"
  else echo "FAIL $label" >> "$CHECK_SUMMARY"; fi
}

skip() { echo "SKIP $1" >> "$CHECK_SUMMARY"; }

# run_checks <round>: succeeds when no check failed.
run_checks() {
  CHECK_LOG="$RUN_DIR/checks-$1.log"; CHECK_SUMMARY="$RUN_DIR/checks-$1.txt"
  : > "$CHECK_LOG"; : > "$CHECK_SUMMARY"
  if [ -n "${ORCH_CHECKS_CMD:-}" ]; then
    check "checks" bash -c "$ORCH_CHECKS_CMD"
  else
    CHANGED=$(changed_files)
    if touches localization/strings.json; then
      check "localization generate" python3 tools/gen_localizable_xcstrings.py
      CHANGED=$(changed_files)
    fi
    if touches backend/; then
      check "backend build" bash -c 'cd backend && npm run build'
      if [ "${ORCH_BACKEND_TESTS:-0}" = 1 ]; then check "backend tests" bash -c 'cd backend && npm test'
      else skip "backend tests (set ORCH_BACKEND_TESTS=1 with the local DB and auth running)"; fi
    fi
    if touches ios/; then
      check "ios build" bash -c 'cd ios/MasterApp && xcodebuild -project MasterApp.xcodeproj -scheme MasterApp -destination "generic/platform=iOS Simulator" -quiet build'
      check "ios host tests" ios/MasterApp/Tests/run-host-tests.sh
    fi
    # Debug unit tests only: `test` also builds the release variant, which needs MASTERAPP_API_URL.
    if touches android/ || touches localization/; then
      check "android unit tests" bash -c 'cd android && ./gradlew -q :core:test :app:testDebugUnitTest'
    fi
    if touches web/; then skip "web (no automated checks)"; fi
    if touches tools/orch/; then check "orch smoke test" tools/orch/test/smoke.sh; fi
    if touches tools/orch/semgrep/; then check "orch semgrep rules" semgrep --test --metrics off tools/orch/semgrep; fi
    if [ ! -s "$CHECK_SUMMARY" ]; then skip "no checks cover the changed paths"; fi
  fi
  ! grep -q '^FAIL' "$CHECK_SUMMARY"
}
