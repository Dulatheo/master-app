# The epic's task list. The orchestrator (Claude on the plan model) answers with one JSON block in
# its plan; the script checks it, keeps it in epic/tasks.json and shows it as a table, so what a
# human approves is exactly what runs.

ORCH_EPIC_MAX_TASKS=${ORCH_EPIC_MAX_TASKS:-6}

epic_tasks() { echo "$RUN_DIR/epic/tasks.json"; }

# Problems with a task list, one per line; nothing when it is valid. A task may depend only on
# tasks before it, which rules out cycles and makes the list its own running order.
# shellcheck disable=SC2016
EPIC_CHECK='
def blank: type != "string" or (gsub("\\s"; "") == "");
def check($n; $before):
  if type != "object" then ["\($n): not an object"] else
    (if (.id | type) != "string" or (.id | test("^t[0-9]+$") | not) then ["\($n): id must look like t1"]
     elif ([.id] | inside($before)) then ["\($n): id \(.id) is used twice"] else [] end)
    + (if (.title | blank) then ["\($n): title is empty"] else [] end)
    + (if (.brief | blank) then ["\($n): brief is empty"] else [] end)
    + (if (.done_when | blank) then ["\($n): done_when is empty"] else [] end)
    + (if (.scenario | IN("quick", "refactor")) then [] else ["\($n): scenario must be quick or refactor"] end)
    + (if (.scope | type) != "array" or (.scope | length) == 0 or (.scope | any(blank)) then ["\($n): scope must list the paths it may change"] else [] end)
    + (if (.depends_on | type) != "array" then ["\($n): depends_on must be a list"]
       elif (.depends_on | all(. as $d | $before | index($d))) then []
       else ["\($n): depends_on may name only earlier tasks"] end)
  end;
(.tasks | if type != "array" then ["tasks must be a list"]
  elif length == 0 then ["the list has no tasks"]
  elif length > $max then ["the list has \(length) tasks, at most \($max) are allowed"]
  else . as $t | [range(0; length) as $i | $t[$i] | check("task \($i + 1)"; [$t[:$i][] | .id?])] | add // [] end)
| .[]'

# epic_errors <answer-file> <candidate-json>: cuts the JSON block out of the answer into the
# candidate file and prints what is wrong with it.
epic_errors() {
  local blocks
  blocks=$(grep -c '^```json[[:space:]]*$' "$1" || true)
  if [ "$blocks" != 1 ]; then echo "the plan must hold exactly one fenced json block, it holds $blocks"; return; fi
  awk '/^```json[[:space:]]*$/ { inside = 1; next } inside && /^```[[:space:]]*$/ { exit } inside { print }' "$1" > "$2"
  if ! jq -e 'type == "object"' "$2" >/dev/null 2>&1; then echo "the json block is not a valid JSON object"; return; fi
  jq -r --argjson max "$ORCH_EPIC_MAX_TASKS" "$EPIC_CHECK" "$2"
}

# epic_accept <answer-file>: checks the plan's task list, with one chance for Claude to repair it.
# A valid list becomes epic/tasks.json and a table in place of the JSON block. An invalid one stops
# the run before anything changes, so the last valid version stays the current one.
epic_accept() {
  local answer=$1 candidate="$RUN_DIR/epic/candidate.json" errors step
  mkdir -p "$RUN_DIR/epic"
  errors=$(epic_errors "$answer" "$candidate")
  if [ -n "$errors" ]; then
    step="$(basename "$answer" .md)-repair"
    log "the task list is invalid, Claude repairs it:"
    printf '%s\n' "$errors" | log_lines
    prompt_file "$step" "$ORCH_DIR/prompts/epic-plan-repair.md"
    printf '\n## Problems\n\n%s\n' "$errors" >> "$RUN_DIR/$step.prompt.md"
    claude_run "$step" "$RUN_DIR/$step.prompt.md" read
    cp "$RUN_DIR/$step.md" "$answer"
    errors=$(epic_errors "$answer" "$candidate")
    [ -z "$errors" ] || stop "the task list is still invalid after a repair: $(printf '%s' "$errors" | tr '\n' ';'). See $answer"
  fi
  if [ "$(jq '.tasks | length' "$candidate")" = 1 ]; then
    issue_note "The work does not divide into several tasks, so it is not an epic. Run it as a single feature."
    stop "the work does not divide into several tasks; run it with: tools/orch/orch feature \"<task>\""
  fi
  jq '{tasks: [.tasks[] | {id, title, brief, scenario, scope, depends_on, done_when, status: "pending"}]}' "$candidate" > "$(epic_tasks)"
  epic_plan_view > "$RUN_DIR/epic/view.md"
  awk -v view="$RUN_DIR/epic/view.md" '
    /^```json[[:space:]]*$/ {
      inside = 1
      print "<!-- epic-tasks -->"
      while ((getline line < view) > 0) print line
      close(view)
      print "<!-- /epic-tasks -->"
      next
    }
    inside { if (/^```[[:space:]]*$/) inside = 0; next }
    { print }' "$answer" > "$answer.view"
  mv "$answer.view" "$answer"
}

# The jq helper for a table cell: one line, with the pipes escaped.
EPIC_CELL='def cell: tostring | gsub("[\r\n]+"; " ") | gsub("\\|"; "\\|");'

# The task list as a human reads it: a table, then each task's brief.
epic_plan_view() {
  printf '| # | Task | Type | Touches | Depends on | Done when |\n|---|---|---|---|---|---|\n'
  jq -r "$EPIC_CELL"' .tasks[] | "| \(.id) | \(.title | cell) | \(.scenario) | \([.scope[] | cell | "`\(.)`"] | join(", ")) | \(if (.depends_on | length) == 0 then "—" else (.depends_on | join(", ")) end) | \(.done_when | cell) |"' "$(epic_tasks)"
  printf '\n<details><summary>What each task is told</summary>\n\n'
  jq -r '.tasks[] | "**\(.id).** \(.brief)\n"' "$(epic_tasks)"
  printf '</details>\n'
}
