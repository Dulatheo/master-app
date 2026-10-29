# Agent wrappers. Claude edits the working tree; Codex only reads and answers in JSON.
# ORCH_CLAUDE and ORCH_CODEX point at other executables in tests.

ORCH_CLAUDE=${ORCH_CLAUDE:-claude}
ORCH_CODEX=${ORCH_CODEX:-codex}

# Opinions, design brief and plan run on Opus: the plan is what a human approves and every later
# step builds on, and these steps only read. Implement and fix run on Sonnet; the commit and PR
# text needs no more than Haiku.
ORCH_PLAN_MODEL=${ORCH_PLAN_MODEL:-opus}
ORCH_CLAUDE_MODEL=${ORCH_CLAUDE_MODEL:-sonnet}
ORCH_FINISH_MODEL=${ORCH_FINISH_MODEL:-haiku}

# claude_run <step> <prompt-file> [read]
# Every call after the first resumes the run's session, so later steps keep the earlier context.
# Claude may read and edit files and look at git state, but cannot run commands, commit or push.
# With "read" (opinions, design brief, plan) edits are denied too, and ORCH_PLAN_MODEL answers.
# The tool list stays the same either way: changing it would miss the prompt cache of the resumed
# session. Switching from the plan model to the implementation model misses it once per run.
claude_run() {
  local step=$1 prompt=$2 out="$RUN_DIR/$1.json" mode=acceptEdits model=$ORCH_CLAUDE_MODEL
  if [ "${3:-}" = read ]; then mode=default; model=$ORCH_PLAN_MODEL; fi
  local args=(-p --model "$model" --permission-mode "$mode"
    --allowedTools Read Glob Grep "Bash(git diff:*)" "Bash(git status:*)" "Bash(git log:*)")
  if [ "$mode" = acceptEdits ]; then args+=(Edit Write); fi
  args+=(--output-format json)
  if [ -s "$RUN_DIR/claude-session" ]; then args+=(--resume "$(cat "$RUN_DIR/claude-session")"); fi
  log "claude: $step"
  with_own_node "$ORCH_CLAUDE" "${args[@]}" < "$prompt" > "$out" 2> "$RUN_DIR/$step.err" \
    || die "claude failed at $step (see $RUN_DIR/$step.err)"
  jq -e '.is_error == false' "$out" >/dev/null 2>&1 \
    || die "claude reported an error at $step: $(jq -r '.result // .subtype // "no output"' "$out" 2>/dev/null)"
  jq -r '.session_id' "$out" > "$RUN_DIR/claude-session"
  session_cost "$out"
  jq -r '.result // ""' "$out" > "$RUN_DIR/$step.md"
}

# session_cost <answer-json>: adds this step's cost to costs. A resumed session reports its total
# so far, not the step's own cost, so a step in the same session as the previous one costs the
# difference from that total. claude-session-cost holds "<session-id> <total>".
session_cost() {
  local session total previous_session= previous=0
  session=$(jq -r '.session_id // ""' "$1")
  total=$(jq -r '.total_cost_usd // 0' "$1")
  if [ -s "$RUN_DIR/claude-session-cost" ]; then read -r previous_session previous < "$RUN_DIR/claude-session-cost"; fi
  if [ "$session" != "$previous_session" ]; then previous=0; fi
  awk -v t="$total" -v p="${previous:-0}" 'BEGIN { d = t - p; if (d < 0) d = t; printf "%.6f\n", d }' >> "$RUN_DIR/costs"
  printf '%s %s\n' "$session" "$total" > "$RUN_DIR/claude-session-cost"
}

# claude_answer <step> <prompt-file> <schema-file>
# A fresh session with no tools and ORCH_FINISH_MODEL: everything it needs is in the prompt.
# Resuming the implementation session here cost more than the implementation itself, because a
# call with a schema missed the prompt cache and rewrote the whole conversation.
claude_answer() {
  local step=$1 prompt=$2 schema=$3 out="$RUN_DIR/$1.json"
  log "claude: $step"
  with_own_node "$ORCH_CLAUDE" -p --model "$ORCH_FINISH_MODEL" --tools "" --json-schema "$(cat "$schema")" \
    --output-format json < "$prompt" > "$out" 2> "$RUN_DIR/$step.err" \
    || die "claude failed at $step (see $RUN_DIR/$step.err)"
  jq -e '.is_error == false and .structured_output != null' "$out" >/dev/null 2>&1 \
    || die "claude gave no structured answer at $step: $(jq -r '.result // .subtype // "no output"' "$out" 2>/dev/null)"
  jq -r '.total_cost_usd // 0' "$out" >> "$RUN_DIR/costs"
  jq '.structured_output' "$out" > "$RUN_DIR/$step.out.json"
}

# claude_check <step> <prompt-file> <schema-file>
# A fresh read-only session on ORCH_PLAN_MODEL that reads the code and answers in JSON: a second
# reviewer that has not seen how the change was made.
claude_check() {
  local step=$1 prompt=$2 schema=$3 out="$RUN_DIR/$1.json"
  log "claude: $step"
  with_own_node "$ORCH_CLAUDE" -p --model "$ORCH_PLAN_MODEL" --permission-mode default \
    --allowedTools Read Glob Grep "Bash(git diff:*)" "Bash(git status:*)" "Bash(git log:*)" \
    --json-schema "$(cat "$schema")" --output-format json < "$prompt" > "$out" 2> "$RUN_DIR/$step.err" \
    || die "claude failed at $step (see $RUN_DIR/$step.err)"
  jq -e '.is_error == false and .structured_output != null' "$out" >/dev/null 2>&1 \
    || die "claude gave no structured answer at $step: $(jq -r '.result // .subtype // "no output"' "$out" 2>/dev/null)"
  jq -r '.total_cost_usd // 0' "$out" >> "$RUN_DIR/costs"
  jq '.structured_output' "$out" > "$RUN_DIR/$step.out.json"
}

# codex_run <step> <prompt-file> <schema-file> [image...]
# Read-only sandbox; the answer must match the schema and lands in <step>.json.
codex_run() {
  local step=$1 prompt=$2 schema=$3 out="$RUN_DIR/$1.json" image
  shift 3
  local args=(exec)
  # -i takes several values; the options after it end the list before the "-" prompt argument.
  for image in "$@"; do args+=(-i "$image"); done
  args+=(-s read-only --ephemeral --output-schema "$schema" -o "$out")
  if [ -n "${ORCH_CODEX_MODEL:-}" ]; then args+=(-m "$ORCH_CODEX_MODEL"); fi
  log "codex: $step"
  with_own_node "$ORCH_CODEX" "${args[@]}" - < "$prompt" > "$RUN_DIR/$step.log" 2>&1 \
    || die "codex failed at $step (see $RUN_DIR/$step.log)"
  jq -e . "$out" >/dev/null 2>&1 || die "codex returned no valid JSON at $step (see $RUN_DIR/$step.log)"
}
