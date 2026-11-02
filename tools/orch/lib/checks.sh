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
  local label=$1 started="$RUN_DIR/check-started"; shift
  log "check: $label"
  printf '\n=== %s\n' "$label" >> "$CHECK_LOG"
  : > "$started"
  if "$@" >> "$CHECK_LOG" 2>&1; then echo "PASS $label" >> "$CHECK_SUMMARY"
  else
    echo "FAIL $label" >> "$CHECK_SUMMARY"
    # Into the log too, where a bug run looks for its regression test's name.
    junit_failures "$started" > "$started.failures"
    if [ -s "$started.failures" ]; then
      printf '\n--- failed tests, from the JUnit reports\n' >> "$CHECK_LOG"
      tee -a "${CHECK_LOG%.log}.failures" < "$started.failures" >> "$CHECK_LOG"
    fi
  fi
}

# Folders whose JUnit XML reports (Gradle's build/test-results) name the failed tests.
ORCH_JUNIT_DIRS=${ORCH_JUNIT_DIRS:-android}

# junit_failures <since-file>: the tests that failed in the JUnit reports written after
# <since-file>: each test's name and the first lines of its failure. Gradle with -q prints only
# "4 failed" and a link to its HTML report, so without this the fix round guesses which tests
# broke and why.
junit_failures() {
  local dir reports=()
  command -v python3 >/dev/null 2>&1 || return 0
  for dir in $ORCH_JUNIT_DIRS; do
    [ -d "$dir" ] || continue
    while IFS= read -r file; do reports+=("$file"); done \
      < <(find "$dir" -path '*/test-results/*' -name 'TEST-*.xml' -newer "$1" 2>/dev/null)
  done
  [ ${#reports[@]} -gt 0 ] || return 0
  python3 -I - "${reports[@]}" <<'EOF' || true
import sys
import xml.etree.ElementTree as ET

failures = []
for path in sys.argv[1:]:
    try:
        root = ET.parse(path).getroot()
    except (ET.ParseError, OSError):
        continue
    for case in root.iter("testcase"):
        problem = case.find("failure")
        if problem is None:
            problem = case.find("error")
        if problem is None:
            continue
        text = (problem.text or problem.get("message") or "").strip()
        lines = [line.rstrip()[:300] for line in text.splitlines()[:8]]
        failures.append("- %s.%s\n%s" % (case.get("classname"), case.get("name"),
                                          "\n".join("    " + line for line in lines)))
for failure in failures[:20]:
    print(failure)
if len(failures) > 20:
    print("- ... and %d more" % (len(failures) - 20))
EOF
}

skip() { echo "SKIP $1" >> "$CHECK_SUMMARY"; }

# run_checks <round>: succeeds when no check failed.
run_checks() {
  CHECK_LOG="$RUN_DIR/checks-$1.log"; CHECK_SUMMARY="$RUN_DIR/checks-$1.txt"
  : > "$CHECK_LOG"; : > "$CHECK_SUMMARY"; : > "$RUN_DIR/checks-$1.failures"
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
