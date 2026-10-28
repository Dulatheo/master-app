# Agent wrappers. Claude edits the working tree; Codex only reads and answers in JSON.
# ORCH_CLAUDE and ORCH_CODEX point at other executables in tests.

ORCH_CLAUDE=${ORCH_CLAUDE:-claude}
ORCH_CODEX=${ORCH_CODEX:-codex}

# claude_run <step> <prompt-file> [schema-file]
# Every call after the first resumes the run's session, so fixes keep the implementation context.
# Claude may read and edit files and look at git state, but cannot run commands, commit or push.
claude_run() {
  local step=$1 prompt=$2 schema=${3:-} out="$RUN_DIR/$1.json"
  local args=(-p --permission-mode acceptEdits
    --allowedTools Read Edit Write Glob Grep "Bash(git diff:*)" "Bash(git status:*)" "Bash(git log:*)"
    --output-format json)
  if [ -s "$RUN_DIR/claude-session" ]; then args+=(--resume "$(cat "$RUN_DIR/claude-session")"); fi
  if [ -n "$schema" ]; then args+=(--json-schema "$(cat "$schema")"); fi
  if [ -n "${ORCH_CLAUDE_MODEL:-}" ]; then args+=(--model "$ORCH_CLAUDE_MODEL"); fi
  log "claude: $step"
  "$ORCH_CLAUDE" "${args[@]}" < "$prompt" > "$out" 2> "$RUN_DIR/$step.err" \
    || die "claude failed at $step (see $RUN_DIR/$step.err)"
  jq -e '.is_error == false' "$out" >/dev/null 2>&1 \
    || die "claude reported an error at $step: $(jq -r '.result // .subtype // "no output"' "$out" 2>/dev/null)"
  jq -r '.session_id' "$out" > "$RUN_DIR/claude-session"
  jq -r '.total_cost_usd // 0' "$out" >> "$RUN_DIR/costs"
  jq -r '.result // ""' "$out" > "$RUN_DIR/$step.md"
}

# codex_run <step> <prompt-file> <schema-file>
# Read-only sandbox; the answer must match the schema and lands in <step>.json.
codex_run() {
  local step=$1 prompt=$2 schema=$3 out="$RUN_DIR/$1.json"
  local args=(exec -s read-only --ephemeral --output-schema "$schema" -o "$out")
  if [ -n "${ORCH_CODEX_MODEL:-}" ]; then args+=(-m "$ORCH_CODEX_MODEL"); fi
  log "codex: $step"
  "$ORCH_CODEX" "${args[@]}" - < "$prompt" > "$RUN_DIR/$step.log" 2>&1 \
    || die "codex failed at $step (see $RUN_DIR/$step.log)"
  jq -e . "$out" >/dev/null 2>&1 || die "codex returned no valid JSON at $step (see $RUN_DIR/$step.log)"
}
