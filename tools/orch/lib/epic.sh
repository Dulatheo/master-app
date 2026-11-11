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
    + (if (.scope | type) != "array" or (.scope | length) == 0 or (.scope | any(blank or test("[*?]"))) then ["\($n): scope must list the paths or folders it may change, without wildcards"] else [] end)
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
  epic_join_done "$2"
  epic_list_errors "$2"
}

# epic_join_done <candidate-json>: puts the saved done tasks in front of the candidate's list. A
# revision answers with only the tasks not done yet; a model that retypes the done tasks anyway has
# that copy dropped, whatever its text says, as long as it holds all their ids first and in order.
# Anything else in the list keeps its place, so a repeated id is reported and not silently lost.
epic_join_done() {
  [ -f "$(epic_tasks)" ] || return 0
  jq --slurpfile old "$(epic_tasks)" '
    [$old[0].tasks[] | select(.status == "done")] as $done
    | ($done | length) as $n
    | if (.tasks | type) != "array" then .
      elif ([.tasks[:$n][] | .id?]) == [$done[].id] then .tasks = $done + .tasks[$n:]
      else .tasks = $done + .tasks end' "$1" > "$1.new"
  mv "$1.new" "$1"
}

# The fields that define a task, without its progress.
EPIC_CORE='def core: {id, title, brief, scenario, scope, depends_on, done_when};'

# epic_list_errors <candidate-json>: the list's own problems. The done tasks at its head are the
# saved ones, put there by whoever built the candidate, so they cannot have changed.
epic_list_errors() {
  local errors
  # A fix task the final check added does not count against the limit, now or in a later revision.
  errors=$(jq -r --argjson max "$((ORCH_EPIC_MAX_TASKS + ${EPIC_FIXES:-0}))" "$EPIC_CHECK" "$1")
  if [ -n "$errors" ]; then printf '%s\n' "$errors"; fi
}

# epic_install <candidate-json>: the candidate becomes the task list; done tasks keep their progress.
epic_install() {
  local tasks old
  tasks=$(epic_tasks)
  old="$RUN_DIR/epic/previous.json"
  if [ -f "$tasks" ]; then cp "$tasks" "$old"; else echo '{"tasks": []}' > "$old"; fi
  jq --slurpfile old "$old" "$EPIC_CORE"'
    [$old[0].tasks[] | select(.status == "done")] as $done
    | {tasks: ($done + [.tasks[($done | length):][] | core + {status: "pending"}])}' "$1" > "$tasks.new"
  mv "$tasks.new" "$tasks"
}

epic_done_count() {
  if [ -f "$(epic_tasks)" ]; then jq '[.tasks[] | select(.status == "done")] | length' "$(epic_tasks)"; else echo 0; fi
}

# epic_accept <answer-file>: checks the plan's task list, with one chance for Claude to repair it.
# A valid list becomes epic/tasks.json and a table in place of the JSON block. An invalid one
# changes nothing, so the last valid version stays the current one: it stops the run, or, when the
# caller set PLAN_MAY_REFUSE=1 (a human's feedback), it is left in PLAN_REFUSED for the caller.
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
    plan_language "$RUN_DIR/$step.prompt.md"
    claude_run "$step" "$RUN_DIR/$step.prompt.md" read
    cp "$RUN_DIR/$step.md" "$answer"
    errors=$(epic_errors "$answer" "$candidate")
    if [ -n "$errors" ] && [ "${PLAN_MAY_REFUSE:-0}" = 1 ]; then PLAN_REFUSED=$(printf '%s' "$errors" | tr '\n' ';'); return 0; fi
    [ -z "$errors" ] || stop "the task list is still invalid after a repair: $(printf '%s' "$errors" | tr '\n' ';'). See $answer"
  fi
  if [ "$(jq '.tasks | length' "$candidate")" = 1 ] && [ "$(epic_done_count)" = 0 ]; then
    issue_note "The work does not divide into several tasks, so it is not an epic. Run it as a single feature."
    stop "the work does not divide into several tasks; run it with: tools/orch/orch feature \"<task>\""
  fi
  epic_install "$candidate"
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

# The task list as a human reads it: a table, then each task's brief. It is part of the plan, so its
# headings are in Russian like the plan itself (prompts/plan-language.md).
epic_plan_view() {
  printf '| # | Задача | Тип | Файлы | Зависит от | Готово, когда |\n|---|---|---|---|---|---|\n'
  jq -r "$EPIC_CELL"' .tasks[] | "| \(.id) | \(.title | cell) | \(.scenario) | \([.scope[] | cell | "`\(.)`"] | join(", ")) | \(if (.depends_on | length) == 0 then "—" else (.depends_on | join(", ")) end) | \(.done_when | cell) |"' "$(epic_tasks)"
  printf '\n<details><summary>Что получает каждая задача</summary>\n\n'
  jq -r '.tasks[] | "**\(.id).** \(.brief)\n"' "$(epic_tasks)"
  printf '</details>\n'
}

# What a revision of the plan starts from: the tasks not done yet in full, and the done ones by
# name only. The done tasks are never retyped: the script joins the answer to the saved ones.
epic_revise_context() {
  [ -f "$(epic_tasks)" ] || return 0
  printf '\n## The task list as it stands\n\n'
  if [ "$(epic_done_count)" != 0 ]; then
    printf 'These tasks are done and the pipeline keeps them as they are. Leave them out of your JSON block. Later tasks may name them in depends_on. Their reports are in .orch/runs/%s/epic/<id>.report.md.\n\n' "$RUN_ID"
    jq -r '.tasks[] | select(.status == "done") | "- \(.id): \(.title)"' "$(epic_tasks)"
    printf '\nAnswer with only the tasks that are not done yet, in the same JSON shape, without status fields. A task you keep keeps its id; a new task takes the next free number.\n\n'
  else
    printf 'Answer with the whole list, in the same JSON shape, without status fields.\n\n'
  fi
  jq "$EPIC_CORE"' {tasks: [.tasks[] | select(.status != "done") | core]}' "$(epic_tasks)"
}

# ---- Workers ----
#
# Each task is an ordinary orch run started as a child process. It has its own folder and branch,
# no issue and no PR, and starts from the tip of the epic's branch; its exit code is the protocol
# (0 done, 1 error, 2 needs a human, 3 paused). A finished worker fast-forwards the epic's branch,
# so the epic has one commit per task. Exactly one worker runs at a time: writes stay single-threaded.

ORCH_EPIC_MAX_REPLANS=${ORCH_EPIC_MAX_REPLANS:-2}
# Claude at API prices, the epic and its workers together; checked before each worker.
ORCH_EPIC_MAX_COST=${ORCH_EPIC_MAX_COST:-30}
# 0 lets a worker's changes outside its approved scope into the epic.
ORCH_EPIC_SCOPE_CHECK=${ORCH_EPIC_SCOPE_CHECK:-1}

epic_field() { jq -r --arg id "$1" --arg f "$2" '.tasks[] | select(.id == $id) | .[$f] // empty' "$(epic_tasks)"; }

# epic_set <task> <jq-update> [value]: changes one task; the update reads the value as $v.
epic_set() {
  local tasks
  tasks=$(epic_tasks)
  jq --arg id "$1" --arg v "${3:-}" "(.tasks[] | select(.id == \$id)) |= ($2)" "$tasks" > "$tasks.new"
  mv "$tasks.new" "$tasks"
}

epic_worker_id() { printf '%s-%s' "$RUN_ID" "$1"; }
epic_worker_dir() { printf '%s/.orch/runs/%s' "$REPO_ROOT" "$(epic_worker_id "$1")"; }

# Whether a worker is unfinished: its branch may be checked out with its changes uncommitted.
epic_worker_active() {
  [ "${SCENARIO:-}" = epic ] && [ -f "$(epic_tasks)" ] \
    && jq -e 'any(.tasks[]; .status == "running" or .status == "stopped")' "$(epic_tasks)" >/dev/null
}

# Progress as a table, for the issue, the PR and `orch status`.
epic_status_view() {
  printf '| # | Task | Status | Branch | Open findings |\n|---|---|---|---|---|\n'
  jq -r "$EPIC_CELL"'
    def badge: {pending: "⏳ waiting", running: "🔄 in progress", stopped: "⛔ stopped", done: "✅ done"}[.];
    .tasks[] | "| \(.id) | \(.title | cell) | \(.status | badge) | \(if .run then "`orch/\(.run)`" else "—" end) | \(.open // "—") |"' "$(epic_tasks)"
}

epic_refresh_issue() {
  [ -n "${ISSUE:-}" ] || return 0
  issue_body > "$RUN_DIR/issue-body.md"
  "$ORCH_GH" issue edit "$ISSUE" --body-file "$RUN_DIR/issue-body.md" >/dev/null 2>> "$RUN_DIR/issue.err" \
    || log "warning: could not update the progress in issue #$ISSUE (see $RUN_DIR/issue.err)"
}

# The whole text a worker gets as its task. It also reaches the worker's reviewer, who so knows
# what "done" means. Each worker starts with a clean context, so everything it must not contradict
# is in here: the plan and the decisions of the tasks before it.
epic_worker_task() {
  local task=$1 plan
  plan=$(cat "$RUN_DIR/plan.md")
  if [ ${#plan} -gt 20000 ]; then plan="${plan:0:20000}"$'\n\n(cut at 20000 characters)'; fi
  printf '%s\n\n## Brief\n\n%s\n\n## Done when\n\n%s\n\n## Paths this task may change\n\n' \
    "$(epic_field "$task" title)" "$(epic_field "$task" brief)" "$(epic_field "$task" done_when)"
  jq -r --arg id "$task" '.tasks[] | select(.id == $id) | .scope[] | "- \(.)"' "$(epic_tasks)"
  printf '\n## This task is part of a larger epic\n\n'
  cat "$RUN_DIR/task.md"
  printf '\n## The approved plan of the epic\n\n%s\n\n## Decisions of the tasks before this one\n\n' "$plan"
  if [ -s "$RUN_DIR/epic/decisions.md" ]; then cat "$RUN_DIR/epic/decisions.md"; else echo "None yet."; fi
  printf '\n## How to work on it\n\nDo only this task: other tasks of the epic handle the rest. Follow the decisions above. If a decision is wrong or blocks you, change nothing and explain why. End your summary with what you settled that later tasks must follow.\n'
}

# epic/approved.json: the task list as the human first approved it, kept when the workers start.
epic_approved() { echo "$RUN_DIR/epic/approved.json"; }

epic_keep_approved() {
  if [ ! -f "$(epic_approved)" ]; then cp "$(epic_tasks)" "$(epic_approved)"; fi
}

# epic_task_approved <task>: the task is in the first approved list, unchanged. Runs from before
# the list was kept have none, and their tasks keep their own plan review.
epic_task_approved() {
  [ -f "$(epic_approved)" ] || return 1
  jq -e --arg id "$1" --slurpfile first "$(epic_approved)" "$EPIC_CORE"'
    [.tasks[] | select(.id == $id) | core] as $now
    | ($now | length) == 1 and ([$first[0].tasks[] | core] | index($now[0]) != null)' "$(epic_tasks)" >/dev/null
}

# epic_run_worker <task>: starts the task's worker, or continues it when it already has a run.
epic_run_worker() {
  local task=$1 id dir scenario started status=0 args=()
  id=$(epic_worker_id "$task"); dir=$(epic_worker_dir "$task"); scenario=$(epic_field "$task" scenario)
  started=$(epic_field "$task" run)
  # Only a run this epic started is its worker: another run may happen to have the same name, and
  # continuing it would bring its commits into the epic.
  if [ -e "$dir" ] && [ -z "$started" ]; then
    stop "a run named $id already exists and is not this epic's worker. Move $dir and its branch orch/$id away, then run: tools/orch/orch resume $RUN_ID"
  fi
  if [ -n "$started" ] && [ -f "$dir/state.env" ]; then
    log "epic: continuing worker $task"
    args=(resume "$id")
  else
    log "epic: starting worker $task: $(epic_field "$task" title)"
    epic_worker_task "$task" > "$RUN_DIR/epic/$task.task.md"
    args=("$scenario" "$(cat "$RUN_DIR/epic/$task.task.md")" --base "$BRANCH" --no-pr --no-issue --rounds "$MAX_ROUNDS")
    if [ "$SECURITY_STRICT" = 1 ]; then args+=(--strict); fi
  fi
  # A refactoring task the epic's first approved plan holds unchanged was reviewed and approved
  # there, so its worker skips its own plan review (--plan-approved, kept in the worker's state
  # for a resume). A task a replan or a fix brought in still gets one, approved without asking
  # unless it has a high finding.
  if [ "$scenario" = refactor ]; then
    if [ -z "$started" ] && epic_task_approved "$task"; then args+=(--plan-approved); else args+=(--approve-plan); fi
  fi
  epic_set "$task" '.status = "running" | .run = $v' "$id"
  epic_refresh_issue
  ORCH_RUN_ID=$id ORCH_NO_TTY=1 "$ORCH_DIR/orch" "${args[@]}" || status=$?
  case $status in
    0) ;;
    2) epic_set "$task" '.status = "stopped"'; epic_refresh_issue
       stop "worker $task needs a human; see $dir/orch.log. Fix it on orch/$id, leave it uncommitted, then run: tools/orch/orch resume $RUN_ID" ;;
    3) epic_set "$task" '.status = "stopped"'; epic_refresh_issue
       pause "worker $task paused; see $dir/orch.log" ;;
    *) epic_set "$task" '.status = "stopped"'; epic_refresh_issue
       die "worker $task failed (exit $status); see $dir/orch.log, then run: tools/orch/orch resume $RUN_ID" ;;
  esac
  if [ "$ORCH_EPIC_SCOPE_CHECK" != 0 ] && [ -n "$(epic_out_of_scope "$task")" ]; then
    log "worker $task changed paths outside its scope:"
    epic_out_of_scope "$task" | log_lines
    epic_set "$task" '.status = "stopped"'; epic_refresh_issue
    stop "worker $task changed paths outside the scope you approved; nothing reached the epic's branch. Undo them on orch/$id, or set ORCH_EPIC_SCOPE_CHECK=0 to accept them, then run: tools/orch/orch resume $RUN_ID"
  fi
  git switch -q "$BRANCH"
  git merge -q --ff-only "orch/$id" || stop "orch/$id does not fast-forward $BRANCH; the epic's branch changed while the worker ran. Rebase or fix it, then run: tools/orch/orch resume $RUN_ID"
  epic_report "$task"
  epic_set "$task" '.status = "done" | .open = ($v | tonumber)' "$(epic_worker_open "$task")"
  epic_refresh_issue
  log "epic: task $task is done"
}

# epic_out_of_scope <task>: the paths the worker's branch changes outside the task's scope. A scope
# entry is a file, or a folder and everything in it; "." is the whole repository.
epic_out_of_scope() {
  git -c core.quotepath=off diff --name-only "$BRANCH" "orch/$(epic_worker_id "$1")" \
    | jq -Rr --slurpfile list "$(epic_tasks)" --arg id "$1" '
        . as $path
        | [$list[0].tasks[] | select(.id == $id) | .scope[] | ltrimstr("./") | rtrimstr("/")] as $scope
        | select($scope | any(. == "" or . == "." or . == $path or (. + "/") as $folder | $path | startswith($folder)) | not)'
}

# The worker's last round, from its saved state.
epic_worker_round() {
  local round
  round=$(sed -n 's/^LAST_ROUND=//p' "$(epic_worker_dir "$1")/state.env" | head -n 1)
  case "$round" in ''|*[!0-9]*) echo 0 ;; *) echo "$round" ;; esac
}

# How many findings the worker's last review left open.
epic_worker_open() {
  local review
  review="$(epic_worker_dir "$1")/review-$(epic_worker_round "$1").json"
  if [ -f "$review" ]; then jq '.findings | length' "$review"; else echo 0; fi
}

# epic_report <task>: what the orchestrator reads about a finished task. It is short and names the
# run folder and commit, so the orchestrator can read the full results instead of a retelling.
epic_report() {
  local task=$1 dir round summary review rel
  dir=$(epic_worker_dir "$task"); round=$(epic_worker_round "$task"); review="$dir/review-$round.json"
  rel=".orch/runs/$(epic_worker_id "$task")"
  {
    printf '# Task %s: %s\n\nCommit: %s\nRun folder: %s/ (prompts, answers, check logs and reviews of this task)\n' \
      "$task" "$(epic_field "$task" title)" "$(git log -1 --format='%h %s')" "$rel"
    printf '\n## Done when\n\n%s\n\n## Changed files\n\n```\n' "$(epic_field "$task" done_when)"
    git show --stat=150 --format= HEAD
    printf '```\n\n## The engineer'"'"'s summaries\n\n'
    for summary in "$dir/implement.md" "$dir/implement-plan.md" "$dir"/fix-*.md; do
      if [ -f "$summary" ]; then cat "$summary"; printf '\n'; fi
    done
    printf '\n## Checks\n\n'
    cat "$dir/checks-$round.txt" 2>/dev/null || echo "No record."
    printf '\n## Findings the review left open\n\n'
    if [ -f "$review" ]; then jq -r 'if (.findings | length) == 0 then "None." else .findings[] | "- [\(.severity)] \(.file):\(.line // "-") \(.title): \(.detail)" end' "$review"
    else echo "No record."; fi
  } > "$RUN_DIR/epic/$task.report.md"
}

# ---- The orchestrator's decisions ----

epic_decide() {
  local task=$1 step="epic-decide-$1" answer action reason
  answer="$RUN_DIR/$step.out.json"
  prompt_file "$step" "$ORCH_DIR/prompts/epic-decide.md"
  {
    printf '\n## The epic\n\n'; cat "$RUN_DIR/task.md"
    printf '\n## The task list now\n\n```json\n'; cat "$(epic_tasks)"; printf '```\n'
    printf '\n## Decisions so far\n\n'
    if [ -s "$RUN_DIR/epic/decisions.md" ]; then cat "$RUN_DIR/epic/decisions.md"; else echo "None yet."; fi
    printf '\n'; cat "$RUN_DIR/epic/$task.report.md"
  } >> "$RUN_DIR/$step.prompt.md"
  claude_check "$step" "$RUN_DIR/$step.prompt.md" "$ORCH_DIR/schemas/epic-decision.json"
  action=$(jq -r '.action' "$answer"); reason=$(jq -r '.reason' "$answer")
  log "orchestrator after $task: $action: $reason"
  jq -r --arg task "$task" '.decisions[] | "- (\($task)) \(.)"' "$answer" >> "$RUN_DIR/epic/decisions.md"
  case "$action" in
    continue) epic_set "$task" '.decided = true' ;;
    stop)
      epic_set "$task" '.decided = true'
      issue_note "The orchestrator stopped the epic after $task: $reason"
      stop "the orchestrator stopped the epic after $task: $reason. Read the code; to carry on: tools/orch/orch resume $RUN_ID" ;;
    replan) epic_replan "$task" "$answer" "$reason" ;;
    *) die "unknown orchestrator action: $action" ;;
  esac
}

# epic_replan <task> <answer-json> <reason>: the remaining tasks become the orchestrator's list. A
# new or changed task waits for the reviewer and a human, as the first plan did; a list that only
# drops or reorders the remaining tasks applies at once. An invalid list stops the run, and a
# resume asks the orchestrator again.
epic_replan() {
  local task=$1 answer=$2 reason=$3 candidate="$RUN_DIR/epic/candidate.json" errors new
  [ "${EPIC_REPLANS:-0}" -lt "$ORCH_EPIC_MAX_REPLANS" ] \
    || stop "the orchestrator asked for another replan after $task, over the limit of $ORCH_EPIC_MAX_REPLANS: $reason. Raise ORCH_EPIC_MAX_REPLANS to allow it, then run: tools/orch/orch resume $RUN_ID"
  epic_set "$task" '.decided = true'
  jq -s '{tasks: ([.[0].tasks[] | select(.status == "done")] + .[1].tasks)}' "$(epic_tasks)" "$answer" > "$candidate"
  errors=$(epic_list_errors "$candidate")
  if [ -n "$errors" ]; then
    epic_set "$task" '.decided = false'
    stop "the orchestrator's new task list is invalid: $(printf '%s' "$errors" | tr '\n' ';'). See $answer"
  fi
  new=$(jq -r --slurpfile old "$(epic_tasks)" "$EPIC_CORE"'
    [$old[0].tasks[] | select(.status != "done") | core] as $pending
    | [.tasks[] | select(core | IN($pending[]) | not)] | length' "$answer")
  epic_install "$candidate"
  EPIC_REPLANS=$((${EPIC_REPLANS:-0} + 1))
  epic_rewrite_plan "$reason"
  if [ "$new" = 0 ]; then
    save_state
    issue_note "The orchestrator dropped or reordered the remaining tasks after $task: $reason"
    log "orchestrator: the remaining tasks only got fewer or moved; no new approval needed"
  else
    EPIC_APPROVING=1
    save_state
  fi
  epic_refresh_issue
}

# epic_rewrite_plan <reason>: the next plan version: the same text, the new table, and why it changed.
epic_rewrite_plan() {
  local version=$((PLAN_VERSION + 1)) out view="$RUN_DIR/epic/view.md"
  out="$RUN_DIR/plan-$version.md"
  epic_plan_view > "$view"
  awk -v view="$view" '
    /^<!-- epic-tasks -->$/ {
      inside = 1
      print
      while ((getline line < view) > 0) print line
      close(view)
      next
    }
    /^<!-- \/epic-tasks -->$/ { inside = 0 }
    !inside { print }' "$RUN_DIR/plan.md" > "$out"
  printf '\n## Что изменилось в плане v%s\n\n%s\n' "$version" "$1" >> "$out"
  cp "$out" "$RUN_DIR/plan.md"
  PLAN_VERSION=$version
}

# epic_finish_approval: when a replan brought new tasks, the reviewer and a human answer before any
# of them runs. It is saved, so a run that pauses here comes back here on resume.
epic_finish_approval() {
  [ "${EPIC_APPROVING:-0}" = 1 ] || return 0
  ARCH_REVIEW="$RUN_DIR/arch-review-$PLAN_VERSION.json"
  [ -f "$ARCH_REVIEW" ] || arch_check
  save_state
  step_approve_plan
  EPIC_APPROVING=0
  save_state
}

# Stops before the next worker once the epic has cost as much as it may.
epic_check_budget() {
  if awk -v spent="$(total_cost)" -v max="$ORCH_EPIC_MAX_COST" 'BEGIN { exit !(spent + 0 >= max + 0) }'; then
    stop "the epic has cost \$$(total_cost) at API prices, the limit is \$$ORCH_EPIC_MAX_COST. Raise ORCH_EPIC_MAX_COST to go on, then run: tools/orch/orch resume $RUN_ID"
  fi
}

# epic_run_queue: runs the tasks in order, asking the orchestrator after each one, until none is left.
epic_run_queue() {
  local task
  while :; do
    epic_finish_approval
    task=$(jq -r 'first(.tasks[] | select(.status != "done" or ((.decided // false) | not)) | .id) // empty' "$(epic_tasks)")
    [ -n "$task" ] || break
    if [ "$(epic_field "$task" status)" != done ]; then
      epic_check_budget
      epic_run_worker "$task"
    fi
    epic_decide "$task"
  done
  if [ "$(git branch --show-current)" != "$BRANCH" ]; then git switch -q "$BRANCH"; fi
}

# ---- The whole epic ----
#
# Each worker was checked on its own. Here the combined change gets the checks and a review with a
# clean context, and the orchestrator says whether the epic was delivered: the one place that
# looks at the pieces together.

ORCH_EPIC_MAX_FIXES=${ORCH_EPIC_MAX_FIXES:-1}

# The final review.
#
# Each task's change already had its own review, so the final one looks only at what those could
# not see (prompts/epic-review.md): it gets the list of changed files, which task changed which,
# the decisions, and the diff of the files more than one task changed. A combined diff of up to
# ORCH_EPIC_REVIEW_FULL_DIFF characters goes in whole: then the narrowing would save little.
ORCH_EPIC_REVIEW_FULL_DIFF=${ORCH_EPIC_REVIEW_FULL_DIFF:-40000}

# epic_shared_files: the files more than one commit since the base changed. Each task is one
# commit, and so is a fix a human committed on the epic's branch.
epic_shared_files() {
  git -c core.quotepath=off log --no-renames --format= --name-only "$BASE..HEAD" | sed '/^$/d' | sort | uniq -d
}

epic_review_prompt() { # <round>
  local out="$RUN_DIR/review-$1.prompt.md" previous=$(($1 - 1)) diff file shared=()
  prompt_file "review-$1" "$ORCH_DIR/prompts/epic-review.md" task
  diff=$(git diff "$BASE")
  {
    printf '\n## Tasks\n\n'
    jq -r '.tasks[] | "- \(.id) (\(.status)) \(.title): \(.brief | gsub("\\s+"; " "))"' "$(epic_tasks)"
    printf '\n## Decisions\n\n'
    if [ -s "$RUN_DIR/epic/decisions.md" ]; then cat "$RUN_DIR/epic/decisions.md"; else echo "None."; fi
    printf '\n## Base\n\n%s\n\n## Checks\n\n' "$BASE"
    cat "$CHECK_SUMMARY"
    if [ -f "$RUN_DIR/review-$previous.json" ]; then
      printf '\n## Previous findings\n\nA fix task ran for these; check each one and repeat it only if it is still open.\n\n'
      jq -r '.findings[] | "- \(.severity): \(.file):\(.line // "-") \(.title)"' "$RUN_DIR/review-$previous.json"
    fi
    printf '\n## Changed files against %s\n\n```\n' "$BASE"
    git diff --stat=150 "$BASE"
    printf '```\n\n## Commits, with the files each changed\n\n```\n'
    git -c core.quotepath=off log --reverse --no-renames --format='%h %s' --name-only "$BASE..HEAD"
    printf '```\n'
    if [ ${#diff} -le "$ORCH_EPIC_REVIEW_FULL_DIFF" ]; then
      printf '\n## The whole diff (it is small)\n\n```diff\n%s\n```\n' "$diff"
      return
    fi
    while IFS= read -r file; do shared+=("$file"); done < <(epic_shared_files)
    printf '\n## Diff of the files more than one task changed\n\n'
    if [ ${#shared[@]} = 0 ]; then echo "None: no file was changed by more than one task."; return; fi
    printf '```diff\n'
    cut_diff "$(git --literal-pathspecs diff "$BASE" -- "${shared[@]}")" "$BASE"
    printf '```\n'
  } >> "$out"
}

# epic_verify <round>: sets EPIC_NEEDS_FIX to 1 when the epic is not ready. It returns normally
# either way: called as a condition, it would run with `set -e` turned off.
epic_verify() {
  local round=$1 step="epic-verdict-$1" answer="$RUN_DIR/epic-verdict-$1.out.json" checks=pass high=0
  EPIC_NEEDS_FIX=0
  rm -f "$RUN_DIR/review-$round.json"
  if run_checks "$round"; then
    epic_review_prompt "$round"
    codex_run "review-$round" "$RUN_DIR/review-$round.prompt.md" "$ORCH_DIR/schemas/review.json"
    REVIEW="$RUN_DIR/review-$round.json"
    log "epic check $round: checks passed, review $(jq -r '.verdict' "$REVIEW")"
    log_findings "$REVIEW"
    high=$(jq '[.findings[] | select(.severity == "high")] | length' "$REVIEW")
  else
    checks=fail
    log "epic check $round: checks failed"
    log_failed_checks "$round"
  fi
  prompt_file "$step" "$ORCH_DIR/prompts/epic-verdict.md"
  {
    printf '\n## The epic\n\n'; cat "$RUN_DIR/task.md"
    printf '\n## Tasks\n\n'; epic_status_view
    printf '\n## Decisions\n\n'
    if [ -s "$RUN_DIR/epic/decisions.md" ]; then cat "$RUN_DIR/epic/decisions.md"; else echo "None."; fi
    printf '\n## Checks of the combined change\n\n'; cat "$CHECK_SUMMARY"
    printf '\n## Review of the combined change\n\n'
    if [ "$checks" = pass ]; then jq -r 'if (.findings | length) == 0 then "No findings." else .findings[] | "- [\(.severity)] \(.file):\(.line // "-") \(.title): \(.detail)" end' "$REVIEW"
    else echo "Not reviewed: the checks fail."; fi
    printf '\n## Changed files against %s\n\n```\n' "$BASE"
    git diff --stat=150 "$BASE"
    printf '```\n'
  } >> "$RUN_DIR/$step.prompt.md"
  claude_check "$step" "$RUN_DIR/$step.prompt.md" "$ORCH_DIR/schemas/epic-verdict.json"
  log "orchestrator on the epic: goal met: $(jq -r '.goal_met' "$answer"): $(jq -r '.summary' "$answer")"
  if [ "$checks" = fail ] || [ "$high" != 0 ] || ! jq -e '.goal_met' "$answer" >/dev/null; then EPIC_NEEDS_FIX=1; fi
}

# epic_add_fix <round>: one more task for what the check found, approved like any new task. With
# none left to give, a human takes over on the epic's branch and a resume checks it again.
epic_add_fix() {
  local round=$1 answer="$RUN_DIR/epic-verdict-$1.out.json" summary next errors candidate="$RUN_DIR/epic/candidate.json"
  summary=$(jq -r '.summary' "$answer")
  [ "${EPIC_FIXES:-0}" -lt "$ORCH_EPIC_MAX_FIXES" ] && jq -e '.fix != null' "$answer" >/dev/null \
    || stop "the epic is not ready and no fix task is left to try: $summary. See $answer and the checks in $RUN_DIR. Commit a fix on $BRANCH, then run: tools/orch/orch resume $RUN_ID"
  next=$(jq '[.tasks[].id | ltrimstr("t") | tonumber] | max + 1' "$(epic_tasks)")
  EPIC_FIXES=$((${EPIC_FIXES:-0} + 1))
  jq --arg id "t$next" --slurpfile v "$answer" '{tasks: (.tasks + [$v[0].fix + {id: $id, scenario: "quick", depends_on: []}])}' "$(epic_tasks)" > "$candidate"
  errors=$(epic_list_errors "$candidate")
  [ -z "$errors" ] || stop "the orchestrator's fix task is invalid: $(printf '%s' "$errors" | tr '\n' ';'). See $answer"
  epic_install "$candidate"
  epic_rewrite_plan "The final check of the epic found a problem: $summary"
  EPIC_APPROVING=1
  save_state
  epic_refresh_issue
}
