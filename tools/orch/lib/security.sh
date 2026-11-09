# The security step between the review and the commit (docs/security.md, "Automated checks").
# - gitleaks scans the added lines; a possible secret stops the run.
# - npm audit runs when backend/package*.json changed; a high or critical issue stops the run.
# - semgrep runs the project rules (tools/orch/semgrep) and the registry rulesets on the changed
#   files, reporting only findings the base did not have; ERROR findings are blockers.
# - Codex reviews the change for security when it touches a sensitive path from docs/security.md;
#   with --strict it always does, and a fresh Claude session reviews it too. High findings are
#   blockers; medium and low go into the PR.
# Claude gets one round to fix the blockers; if any remain, the run stops for a human.
# ORCH_GITLEAKS, ORCH_SEMGREP and ORCH_NPM point at other executables in tests.

ORCH_GITLEAKS=${ORCH_GITLEAKS:-gitleaks}
ORCH_SEMGREP=${ORCH_SEMGREP:-semgrep}
ORCH_NPM=${ORCH_NPM:-npm}
# Registry rulesets need the network; when they cannot be fetched only the project rules run.
ORCH_SEMGREP_REGISTRY=${ORCH_SEMGREP_REGISTRY-p/typescript p/nodejs}

step_security() {
  git add -A -N
  rm -f "$RUN_DIR/checks-security.txt"
  if security_scan 0; then return; fi
  security_fix_prompt 1
  claude_run security-fix-1 "$RUN_DIR/security-fix-1.prompt.md"
  git add -A -N
  run_checks security \
    || stop "checks fail after the security fix; see $CHECK_SUMMARY.$(resume_hint)"
  security_scan 1 \
    || stop "security findings are still open after the fix round; see $RUN_DIR/security-1.blockers.md.$(resume_hint)"
}

resume_hint() {
  # A Copilot fix resumes in every scenario: the resume checks and scans it again before the push.
  if [ "${COPILOT_FIXING:-0}" = 1 ]; then echo " Fix by hand, leave it uncommitted, and run: tools/orch/orch resume $RUN_ID"; return; fi
  case "$SCENARIO" in quick|feature) echo " Fix by hand and run: tools/orch/orch resume $RUN_ID" ;; esac
}

# security_scan <round>: writes security-<round>.md (copied to security.md for the PR) and
# security-<round>.blockers.md; succeeds when there are no blockers.
security_scan() {
  REPORT="$RUN_DIR/security-$1.md"; BLOCKERS="$RUN_DIR/security-$1.blockers.md"
  : > "$REPORT"; : > "$BLOCKERS"
  SECURITY_CHANGED=$({ git diff --name-only "$BASE"; git ls-files --others --exclude-standard; } | sort -u)
  scan_secrets "$1"
  scan_dependencies "$1"
  scan_semgrep "$1"
  security_review "$1"
  cp "$REPORT" "$RUN_DIR/security.md"
  [ ! -s "$BLOCKERS" ]
}

# Only the added lines are scanned, so removing a secret does not trip the scan. The "+++ b/"
# headers stay in the input to tell which file a finding is in; the report redacts the secret.
scan_secrets() {
  local input="$RUN_DIR/gitleaks-$1.input" out="$RUN_DIR/gitleaks-$1.json" config=() n rule file found
  need "$ORCH_GITLEAKS"
  log "security: gitleaks"
  git diff "$BASE" | awk '/^\+\+\+ b\// || (/^\+/ && !/^\+\+\+ /)' > "$input"
  if [ -f .gitleaks.toml ]; then config=(-c .gitleaks.toml); fi
  "$ORCH_GITLEAKS" stdin --no-banner --redact --exit-code 0 -l error ${config[@]+"${config[@]}"} \
    --report-format json --report-path "$out" < "$input" > "$RUN_DIR/gitleaks-$1.log" 2>&1 \
    || die "gitleaks failed (see $RUN_DIR/gitleaks-$1.log)"
  if jq -e 'length > 0' "$out" >/dev/null; then
    found=$(jq -r '.[] | "\(.StartLine) \(.RuleID)"' "$out" | while read -r n rule; do
      file=$(awk -v n="$n" '/^\+\+\+ b\// { f = substr($0, 7) } NR == n { print f; exit }' "$input")
      printf '%s in %s; ' "$rule" "$file"
    done)
    stop "gitleaks found possible secrets in the added lines: ${found%; }. Remove them (and rotate any real one); see $out.$(resume_hint)"
  fi
  echo "- gitleaks: no secrets in the added lines" >> "$REPORT"
}

scan_dependencies() {
  local out="$RUN_DIR/npm-audit-$1.json" count
  if ! printf '%s\n' "$SECURITY_CHANGED" | grep -qE '^backend/package(-lock)?\.json$'; then
    echo "- npm audit: skipped (backend dependencies unchanged)" >> "$REPORT"
    return
  fi
  log "security: npm audit"
  (cd backend && "$ORCH_NPM" audit --omit=dev --json) > "$out" 2> "$RUN_DIR/npm-audit-$1.err" || true
  count=$(jq -e '(.metadata.vulnerabilities.high // 0) + (.metadata.vulnerabilities.critical // 0)' "$out" 2>/dev/null) \
    || stop "npm audit did not run (offline?); see $RUN_DIR/npm-audit-$1.err.$(resume_hint)"
  [ "$count" = 0 ] \
    || stop "npm audit: $count high or critical vulnerabilities in backend production dependencies; see $out.$(resume_hint)"
  echo "- npm audit: no high or critical vulnerabilities" >> "$REPORT"
}

scan_semgrep() {
  local out="$RUN_DIR/semgrep-$1.json" err="$RUN_DIR/semgrep-$1.err" file targets=() configs=() cfg args
  # The rule fixtures in tools/orch/semgrep are meant to match.
  while IFS= read -r file; do
    if [ -f "$file" ]; then targets+=("$file"); fi
  done < <(printf '%s\n' "$SECURITY_CHANGED" | grep -v -e '\.md$' -e '^tools/orch/semgrep/' || true)
  if [ ${#targets[@]} = 0 ]; then echo "- semgrep: no files to scan" >> "$REPORT"; return; fi
  need "$ORCH_SEMGREP"
  log "security: semgrep on ${#targets[@]} file(s)"
  for cfg in $ORCH_SEMGREP_REGISTRY; do configs+=(--config "$cfg"); done
  args=(scan --metrics off --disable-version-check -q --json -o "$out"
    --baseline-commit "$(git merge-base "$BASE" HEAD)" --config "$ORCH_DIR/semgrep")
  if ! "$ORCH_SEMGREP" "${args[@]}" ${configs[@]+"${configs[@]}"} "${targets[@]}" > /dev/null 2> "$err"; then
    [ ${#configs[@]} -gt 0 ] || die "semgrep failed (see $err)"
    log "warning: semgrep with $ORCH_SEMGREP_REGISTRY failed (offline?); running the project rules only"
    echo "- semgrep: the registry rules did not run ($ORCH_SEMGREP_REGISTRY)" >> "$REPORT"
    "$ORCH_SEMGREP" "${args[@]}" "${targets[@]}" > /dev/null 2>> "$err" || die "semgrep failed (see $err)"
  fi
  echo "- semgrep: $(jq '.results | length' "$out") new finding(s) in ${#targets[@]} file(s)" >> "$REPORT"
  semgrep_findings "$out" other | sed 's/^/  /' >> "$REPORT"
  semgrep_findings "$out" ERROR >> "$BLOCKERS"
}

semgrep_findings() { # <semgrep-json> <ERROR|other>
  jq -r --arg want "$2" '.results[] | select((.extra.severity == "ERROR") == ($want == "ERROR"))
    | "- [semgrep \(.extra.severity)] \(.path):\(.start.line) \(.check_id | split(".") | last)\n  \(.extra.message | gsub("\\s+"; " "))"' "$1"
}

# The files the change touches that docs/security.md lists under "Sensitive paths". A listed
# directory ends with "/" and covers everything under it; "*" is a glob.
sensitive_changes() {
  local file pattern patterns
  [ -f docs/security.md ] || return 0
  patterns=$(awk '/^## Sensitive paths/ { s = 1; next } s && /^```/ { if (f) exit; f = 1; next } f' docs/security.md)
  printf '%s\n' "$SECURITY_CHANGED" | while IFS= read -r file; do
    [ -n "$file" ] || continue
    printf '%s\n' "$patterns" | while IFS= read -r pattern; do
      [ -n "$pattern" ] || continue
      case "$pattern" in */) pattern="$pattern*" ;; esac
      # shellcheck disable=SC2254 # the pattern is a glob on purpose
      case "$file" in $pattern) echo "$file"; break ;; esac
    done
  done
}

security_review() {
  local round=$1 sensitive
  sensitive=$(sensitive_changes)
  if [ -z "$sensitive" ] && [ "${SECURITY_STRICT:-0}" != 1 ]; then
    echo "- security review: skipped (no sensitive paths changed; --strict runs it anyway)" >> "$REPORT"
    return
  fi
  security_review_prompt "$round" "$sensitive"
  codex_run "security-review-$round" "$RUN_DIR/security-review-$round.prompt.md" "$ORCH_DIR/schemas/review.json"
  record_review "Codex security review" "$RUN_DIR/security-review-$round.json"
  if [ "${SECURITY_STRICT:-0}" = 1 ]; then
    claude_check "security-claude-$round" "$(reviewer_prompt "security-claude-$round" "$RUN_DIR/security-review-$round.prompt.md")" "$ORCH_DIR/schemas/review.json"
    refuse_empty_review claude "security-claude-$round" "$RUN_DIR/security-claude-$round.out.json"
    record_review "Claude security review" "$RUN_DIR/security-claude-$round.out.json"
  fi
}

record_review() { # <label> <review-json>
  echo "- $1: $(jq -r '.verdict' "$2")" >> "$REPORT"
  jq -r '.findings[] | select(.severity != "high") | "  - \(.severity): \(.file)\(if .line then ":\(.line)" else "" end) \(.title)"' "$2" >> "$REPORT"
  jq -r --arg who "$1" '.findings[] | select(.severity == "high") | "- [\($who), high] \(.file):\(.line // "-") \(.title)\n  \(.detail)"' "$2" >> "$BLOCKERS"
}

security_review_prompt() { # <round> <sensitive files>
  local out="$RUN_DIR/security-review-$1.prompt.md"
  prompt_file "security-review-$1" "$ORCH_DIR/prompts/security-review.md" task
  printf '\n## Base\n\n%s\n\n## Sensitive files changed\n\n%s\n' "$BASE" "${2:-none}" >> "$out"
  printf '\n## Automated scans\n\n' >> "$out"; cat "$REPORT" >> "$out"
  if [ "$1" -gt 0 ]; then
    printf '\n## Previous blockers\n\n' >> "$out"; cat "$RUN_DIR/security-$(($1 - 1)).blockers.md" >> "$out"
    printf '\n## Implementer notes\n\n' >> "$out"; cat "$RUN_DIR/security-fix-$1.md" >> "$out"
  fi
  printf '\n## Diff\n\n```diff\n' >> "$out"
  diff_excerpt >> "$out"
  printf '```\n' >> "$out"
}

security_fix_prompt() { # <round>
  local out="$RUN_DIR/security-fix-$1.prompt.md"
  prompt_file "security-fix-$1" "$ORCH_DIR/prompts/security-fix.md"
  printf '\n## Blockers\n\n' >> "$out"
  cat "$RUN_DIR/security-$(($1 - 1)).blockers.md" >> "$out"
}

# orch security [--base <ref>] [--strict]: the same scans on the current branch and working tree,
# without fixes. Exit code 2 when something blocks.
security_command() {
  BASE=main; SECURITY_STRICT=0; SCENARIO=security
  while [ $# -gt 0 ]; do
    case "$1" in
      --base) BASE=${2:?--base needs a value}; shift 2 ;;
      --strict) SECURITY_STRICT=1; shift ;;
      *) die "unknown option for security: $1" ;;
    esac
  done
  need git; need jq
  git rev-parse -q --verify "$BASE^{commit}" >/dev/null || die "base $BASE does not exist"
  start_run security "$(git branch --show-current)"
  # New files show in git diff only once git knows about them; this adds no content to the index.
  git add -A -N
  if security_scan 0; then
    cat "$REPORT" >&2
    log "no security blockers; report in $REPORT"
  else
    cat "$REPORT" "$BLOCKERS" >&2
    stop "security blockers; see $BLOCKERS"
  fi
}
