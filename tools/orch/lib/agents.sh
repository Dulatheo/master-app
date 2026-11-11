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
# Claude may read and edit files and look at git state, but cannot run commands, commit or push.
# With "read" (opinions, design brief, plan) edits are denied too, and ORCH_PLAN_MODEL answers.
# The planning steps share one session, and so do the editing steps, so each step keeps the
# context of the earlier ones. The first editing step starts a new session with the approved plan
# in its prompt: resuming the planning session would switch models, which rewrites the whole prompt
# cache, and would carry every file the planner read through each turn of the implementation.
# The tool list stays the same within a session: changing it would miss the prompt cache.
claude_run() {
  local step=$1 prompt=$2 out="$RUN_DIR/$1.json" mode=acceptEdits model=$ORCH_CLAUDE_MODEL kind=edit
  if [ "${3:-}" = read ]; then mode=default; model=$ORCH_PLAN_MODEL; kind=read; fi
  local args=(-p --model "$model" --permission-mode "$mode"
    --allowedTools Read Glob Grep "Bash(git diff:*)" "Bash(git status:*)" "Bash(git log:*)")
  if [ "$mode" = acceptEdits ]; then args+=(Edit Write); fi
  # The stream shows each tool call in the log as it happens; its last line is the usual answer.
  args+=(--output-format stream-json --verbose)
  # claude-session-kind is missing in runs from before the split: they resume as they did.
  if [ -s "$RUN_DIR/claude-session" ] && [ "$(cat "$RUN_DIR/claude-session-kind" 2>/dev/null || echo "$kind")" = "$kind" ]; then
    args+=(--resume "$(cat "$RUN_DIR/claude-session")")
  fi
  log "claude: $step"
  with_own_node "$ORCH_CLAUDE" "${args[@]}" < "$prompt" 2> "$RUN_DIR/$step.err" \
    | tee "$RUN_DIR/$step.stream.jsonl" | agent_progress \
    || die "claude failed at $step (see $RUN_DIR/$step.err)"
  stream_result "$RUN_DIR/$step.stream.jsonl" > "$out"
  jq -e '.is_error == false' "$out" >/dev/null 2>&1 \
    || die "claude reported an error at $step: $(jq -r '.result // .subtype // "no output"' "$out" 2>/dev/null)"
  jq -r '.session_id' "$out" > "$RUN_DIR/claude-session"
  echo "$kind" > "$RUN_DIR/claude-session-kind"
  session_cost "$out"
  jq -r '.result // ""' "$out" > "$RUN_DIR/$step.md"
}

# stream_result <stream-file>: the last {"type": "result"} object of an agent's JSON event stream,
# on one line. It does not use `jq -R` with fromjson: jq reads raw input in 4 KB chunks and writes
# U+FFFD where a chunk ends inside a multi-byte character, so a long answer in Russian came back
# with damaged words. Lines that are not JSON are skipped. (agent_progress does use -R, but it
# only prints tool names and paths to the log, and needs the line-by-line stream.)
stream_result() {
  local line
  { grep -aE '"type"[[:space:]]*:[[:space:]]*"result"' "$1" || true; } | while IFS= read -r line; do
    printf '%s\n' "$line" | jq -c 'select(type == "object" and .type == "result")' 2>/dev/null || true
  done | tail -n 1
}

# agent_progress: one log line per tool call in an agent's JSON event stream on stdin, such as
# "  edit a/b.kt" or "  run git diff". It reads Claude's stream-json, Codex's --json and Cursor's
# stream-json; other lines are skipped. Paths are shown relative to the repository.
agent_progress() {
  jq --unbuffered -Rr --arg root "$PWD/" '
    def rel: (. // "") | ltrimstr($root);
    def oneline: (. // "") | gsub("\\s+"; " ");
    fromjson? | select(type == "object") |
    if .type == "assistant" then
      .message.content[]? | select(.type == "tool_use") | .input as $in
      | ($in.file_path // $in.path // $in.notebook_path | rel) as $file
      | if .name == "Edit" or .name == "MultiEdit" or .name == "Write" then "edit \($file)"
        elif .name == "Read" then "read \($file)"
        elif .name == "Grep" or .name == "Glob" then "search \($in.pattern // "")\(if $file == "" then "" else " in \($file)" end)"
        elif .name == "Bash" then "run \($in.command | oneline)"
        else .name end
    elif .type == "item.started" then
      .item | if .type == "command_execution" then "run \(.command | sub("^/bin/(ba|z)?sh -lc (?<q>[\u0027\"])(?<c>.*)\\k<q>$"; "\(.c)") | oneline)"
        elif .type == "web_search" then "search the web: \(.query | oneline)"
        elif .type == "mcp_tool_call" then "\(.server).\(.tool)"
        else empty end
    elif .type == "tool_call" and .subtype == "started" then
      .tool_call | to_entries[] | select(.key | endswith("ToolCall")) | .value.args as $a
      | (.key | rtrimstr("ToolCall")) as $name
      | if $name == "read" then "read \($a.path | rel)"
        elif $name == "ls" then "list \($a.path | rel)"
        elif $name == "grep" or $name == "glob" then "search \($a.pattern // $a.globPattern // "")\(if ($a.path // "") == "" then "" else " in \($a.path | rel)" end)"
        elif $name == "shell" then "run \($a.command | oneline)"
        else $name end
    else empty end' | log_lines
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

# The reviewer: Codex, and when it hits its usage limit the next one in ORCH_REVIEWERS, for the
# rest of the run (REVIEWER is saved with the run, so a resume keeps it). Any other failure stops.
# Gemini's CLI runs ORCH_GEMINI_MODEL, or the CLI's own default when it is empty. Cursor runs
# ORCH_CURSOR_MODEL, by default auto: Cursor picks the model, which any plan may use.
ORCH_REVIEWERS=${ORCH_REVIEWERS:-codex gemini cursor}
ORCH_CURSOR=${ORCH_CURSOR:-$(command -v agent 2>/dev/null || echo "$HOME/.local/bin/agent")}
ORCH_CURSOR_MODEL=${ORCH_CURSOR_MODEL:-auto}
ORCH_GEMINI=${ORCH_GEMINI:-gemini}
ORCH_GEMINI_MODEL=${ORCH_GEMINI_MODEL:-}

# A re-review (review-1 and later, after a fix round) only checks the fixes and the changes since
# the previous review, so Codex runs it with less reasoning: ORCH_REVIEW_ROUNDS_EFFORT (default
# low; empty keeps Codex's own setting) and, when set, ORCH_REVIEW_ROUNDS_MODEL in place of
# ORCH_CODEX_MODEL. The caller marks such a call with REVIEW_LIGHT=1. First reviews, plan reviews
# and security reviews keep the full setting.
ORCH_REVIEW_ROUNDS_EFFORT=${ORCH_REVIEW_ROUNDS_EFFORT-low}
ORCH_REVIEW_ROUNDS_MODEL=${ORCH_REVIEW_ROUNDS_MODEL:-}

# reviewer_prompt <step> <prompt-file>: the path of the prompt to give a reviewer. A reviewer's own
# local skills can take a prompt about a review and ask a human which kind to run, hence the
# preface. The rules digest follows it, so the prompt carries the rules and the reviewer has no
# reason to read the docs; the preface and the digest are the same in every call, which lets the
# provider's prompt cache hit across calls (it caches the longest stable prefix).
reviewer_prompt() {
  cat "$ORCH_DIR/prompts/reviewer-preface.md" "$ORCH_DIR/prompts/review-rules.md" > "$RUN_DIR/$1.reviewer-prompt.md"
  printf '\n---\n\n' >> "$RUN_DIR/$1.reviewer-prompt.md"
  cat "$2" >> "$RUN_DIR/$1.reviewer-prompt.md"
  echo "$RUN_DIR/$1.reviewer-prompt.md"
}

# empty_review <answer-json>: "changes" with nothing to change is not a review.
empty_review() { jq -e '.verdict == "changes" and (.findings | length) == 0' "$1" >/dev/null; }

refuse_empty_review() { # <reviewer> <step> <answer-json>
  if empty_review "$3"; then die "$1 asked for changes but listed none at $2: $(jq -r '.summary' "$3")"; fi
}

# codex_run <step> <prompt-file> <schema-file> [image...]: the review answer in <step>.json, and
# who gave it in <step>.reviewer. The name stays for the callers: Codex is the usual reviewer.
codex_run() {
  local step=$1 prompt schema=$3 reviewer status started=0
  prompt=$(reviewer_prompt "$step" "$2")
  shift 3
  for reviewer in $ORCH_REVIEWERS; do
    if [ $started = 0 ] && [ -n "${REVIEWER:-}" ] && [ "$reviewer" != "$REVIEWER" ]; then continue; fi
    started=1
    status=0
    case "$reviewer" in
      codex) codex_call "$step" "$prompt" "$schema" "$@" || status=$? ;;
      cursor) cursor_call "$step" "$prompt" "$schema" "$@" || status=$? ;;
      gemini) gemini_call "$step" "$prompt" "$schema" "$@" || status=$? ;;
      *) die "unknown reviewer in ORCH_REVIEWERS: $reviewer" ;;
    esac
    if [ $status = 0 ]; then
      refuse_empty_review "$reviewer" "$step" "$RUN_DIR/$step.json"
      reviewer_label "$reviewer" > "$RUN_DIR/$step.reviewer"
      return
    fi
    log "$reviewer hit its usage limit at $step; the next reviewer takes over for the rest of the run"
  done
  die "no reviewer left at $step: every one in ORCH_REVIEWERS ($ORCH_REVIEWERS) hit its limit"
}

# The REVIEWER for the rest of the run is the one after the reviewer that failed.
next_reviewer() { # <reviewer>
  local reviewer found=0
  for reviewer in $ORCH_REVIEWERS; do
    if [ $found = 1 ]; then echo "$reviewer"; return; fi
    if [ "$reviewer" = "$1" ]; then found=1; fi
  done
}

reviewer_label() { # <reviewer>
  case "$1" in
    cursor) echo "Cursor ($ORCH_CURSOR_MODEL)" ;;
    gemini) echo "Gemini (${ORCH_GEMINI_MODEL:-default model})" ;;
    *) echo Codex ;;
  esac
}

# reviewed_by <answer-json>: who gave that review; runs before reviewers were recorded had Codex.
reviewed_by() { cat "${1%.json}.reviewer" 2>/dev/null || echo Codex; }

# hit_limit <log> <prompt>: the reviewer failed on a usage or rate limit, not on the task. Codex
# echoes the prompt into its log, and a prompt may well mention a rate limit or hold a 429 in its
# diff, so the lines of the prompt are left out of the search.
hit_limit() {
  grep -vxF -f "$2" "$1" | grep -qiE 'usage limit|rate limit|quota|too many requests|(^|[^0-9])429([^0-9]|$)'
}

# codex_call: read-only sandbox; the answer must match the schema. Exit 2: a usage limit.
codex_call() {
  local step=$1 prompt=$2 schema=$3 out="$RUN_DIR/$1.json" image
  shift 3
  local args=(exec)
  # -i takes several values; the options after it end the list before the "-" prompt argument.
  for image in "$@"; do args+=(-i "$image"); done
  # --json streams Codex's events (its commands) to stdout; the answer still goes to -o.
  args+=(-s read-only --ephemeral --json --output-schema "$schema" -o "$out")
  if [ "${REVIEW_LIGHT:-0}" = 1 ] && [ -n "$ORCH_REVIEW_ROUNDS_MODEL" ]; then args+=(-m "$ORCH_REVIEW_ROUNDS_MODEL")
  elif [ -n "${ORCH_CODEX_MODEL:-}" ]; then args+=(-m "$ORCH_CODEX_MODEL"); fi
  if [ "${REVIEW_LIGHT:-0}" = 1 ] && [ -n "$ORCH_REVIEW_ROUNDS_EFFORT" ]; then
    args+=(-c "model_reasoning_effort=$ORCH_REVIEW_ROUNDS_EFFORT")
  fi
  log "codex: $step"
  if ! with_own_node "$ORCH_CODEX" "${args[@]}" - < "$prompt" 2>&1 | tee "$RUN_DIR/$step.log" | agent_progress; then
    if hit_limit "$RUN_DIR/$step.log" "$prompt"; then REVIEWER=$(next_reviewer codex); save_state; return 2; fi
    die "codex failed at $step (see $RUN_DIR/$step.log)"
  fi
  jq -e . "$out" >/dev/null 2>&1 || die "codex returned no valid JSON at $step (see $RUN_DIR/$step.log)"
}

# prompt_with_schema <prompt-file> <schema-file> [image...]: the prompt for a reviewer with no
# schema or image options, with the image paths and the schema written into it.
prompt_with_schema() {
  local prompt=$1 schema=$2 image
  shift 2
  cat "$prompt"
  if [ $# -gt 0 ]; then
    printf '\n## Images\n\nLook at these files:\n'
    for image in "$@"; do printf -- '- %s\n' "$image"; done
  fi
  printf '\n## Answer format\n\nAnswer with one JSON object and nothing else, matching this JSON schema:\n\n```json\n'
  cat "$schema"
  printf '\n```\n'
}

# has_schema_keys <answer-json> <schema-file>: the answer is an object with every required key.
has_schema_keys() {
  jq -e --slurpfile schema "$2" '. as $answer | type == "object" and ($schema[0].required // [] | all(. as $key | $answer | has($key)))' \
    "$1" >/dev/null 2>&1
}

# cursor_call: Cursor's CLI in ask mode, which does not edit. It has no schema or image options, so
# the schema and the image paths go into the prompt and the JSON is cut out of the answer. A
# working tree that changes during the call stops the run. Exit 2: a usage limit.
cursor_call() {
  local step=$1 prompt=$2 schema=$3 out="$RUN_DIR/$1.json" raw="$RUN_DIR/$1.cursor.jsonl"
  local full="$RUN_DIR/$1.cursor.prompt.md" before
  shift 3
  [ -x "$ORCH_CURSOR" ] || die "the Cursor CLI is not installed (ORCH_CURSOR=$ORCH_CURSOR); see tools/orch/README.md"
  prompt_with_schema "$prompt" "$schema" "$@" > "$full"
  before=$(tree_state)
  log "cursor ($ORCH_CURSOR_MODEL): $step"
  if ! "$ORCH_CURSOR" -p --mode ask --trust --output-format stream-json --model "$ORCH_CURSOR_MODEL" < "$full" 2> "$RUN_DIR/$step.cursor.log" \
      | tee "$raw" | agent_progress; then
    cat "$raw" >> "$RUN_DIR/$step.cursor.log" 2>/dev/null || true
    if hit_limit "$RUN_DIR/$step.cursor.log" "$full"; then REVIEWER=$(next_reviewer cursor); save_state; return 2; fi
    die "cursor failed at $step (see $RUN_DIR/$step.cursor.log)"
  fi
  [ "$(tree_state)" = "$before" ] || die "cursor changed the working tree at $step; check it with git status before resuming"
  stream_result "$raw" | jq -r '.result // ""' | json_object > "$out"
  has_schema_keys "$out" "$schema" || die "cursor answered without the expected JSON at $step (see $raw)"
}

# gemini_call: Gemini's CLI in headless mode with the default approval mode, where the tools that
# would need a confirmation (shell commands, edits) are not offered; it can still read and search
# files. Like Cursor it has no schema option, so the schema goes into the prompt (read from stdin)
# and the JSON is cut out of its answer (the "response" of --output-format json). A working tree
# that changes during the call stops the run. Exit 2: a usage limit.
gemini_call() {
  local step=$1 prompt=$2 schema=$3 out="$RUN_DIR/$1.json" raw="$RUN_DIR/$1.gemini.json"
  local full="$RUN_DIR/$1.gemini.prompt.md" before
  local args=(--output-format json --approval-mode default)
  shift 3
  command -v "$ORCH_GEMINI" >/dev/null 2>&1 || die "the Gemini CLI is not installed (ORCH_GEMINI=$ORCH_GEMINI); see tools/orch/README.md"
  prompt_with_schema "$prompt" "$schema" "$@" > "$full"
  if [ -n "$ORCH_GEMINI_MODEL" ]; then args+=(--model "$ORCH_GEMINI_MODEL"); fi
  before=$(tree_state)
  log "gemini (${ORCH_GEMINI_MODEL:-default model}): $step"
  if ! with_own_node "$ORCH_GEMINI" "${args[@]}" --prompt "Do the review described above and answer with the JSON object only." \
      < "$full" > "$raw" 2> "$RUN_DIR/$step.gemini.log"; then
    cat "$raw" >> "$RUN_DIR/$step.gemini.log" 2>/dev/null || true
    if hit_limit "$RUN_DIR/$step.gemini.log" "$full"; then REVIEWER=$(next_reviewer gemini); save_state; return 2; fi
    die "gemini failed at $step (see $RUN_DIR/$step.gemini.log)"
  fi
  [ "$(tree_state)" = "$before" ] || die "gemini changed the working tree at $step; check it with git status before resuming"
  jq -r '.response // ""' "$raw" 2>/dev/null | json_object > "$out"
  has_schema_keys "$out" "$schema" || die "gemini answered without the expected JSON at $step (see $raw)"
}

# The working tree's state: the status and the diff of tracked and intent-to-add files.
tree_state() { { git status --porcelain; git diff; } | git hash-object --stdin; }
