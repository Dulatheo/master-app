# The run's GitHub issue: the task, and for feature, bug and refactor the plan to approve. Each
# plan version goes into the issue description with a comment that asks for an answer; the answer
# comes from the issue (or the terminal). The commit title starts with "#<issue>:" and the PR
# closes the issue. A new run opens one unless ORCH_ISSUE=0 or --no-issue.

ORCH_POLL_SECONDS=${ORCH_POLL_SECONDS:-20}

# orch posts with your account too, so its own comments carry this mark and are never answers.
ISSUE_MARK='<!-- orch -->'

# open_issue: creates the run's issue, unless issues are off or it already has one.
open_issue() {
  [ "${USE_ISSUE:-0}" = 1 ] && [ -z "${ISSUE:-}" ] || return 0
  local task title body="$RUN_DIR/issue-body.md"
  task=$(head -n 1 "$RUN_DIR/task.md")
  title=$(issue_title "$task")
  issue_body > "$body"
  ISSUE_URL=$("$ORCH_GH" issue create --title "$title" --body-file "$body" 2> "$RUN_DIR/issue.err") \
    || die "could not open the issue (see $RUN_DIR/issue.err); run with --no-issue to go without one"
  ISSUE=${ISSUE_URL##*/}
  save_state
  log "issue #$ISSUE: $ISSUE_URL"
}

# issue_title <task>: the issue's title is in English. A task with any other letters gets one from
# ORCH_FINISH_MODEL; if that fails, the task itself is the title.
issue_title() {
  local title
  if printf '%s' "$1" | LC_ALL=C grep -q '[^ -~]'; then
    printf '%s\n\n%s\n' "$(cat "$ORCH_DIR/prompts/issue-title.md")" "$1" > "$RUN_DIR/issue-title.prompt.md"
    if (claude_answer issue-title "$RUN_DIR/issue-title.prompt.md" "$ORCH_DIR/schemas/issue-title.json") 2>/dev/null; then
      title=$(jq -r '.title' "$RUN_DIR/issue-title.out.json")
    else
      log "warning: no English title for the issue (see $RUN_DIR/issue-title.err); it takes the task's words"
    fi
  fi
  title=${title:-$1}
  if [ ${#title} -gt 100 ]; then
    # Braces: bash 3.2 reads the bytes of "…" right after $title as part of the name.
    title="${title:0:100}…"
  fi
  printf '%s' "$title"
}

plan_title() { if [ "$SCENARIO" = bug ]; then echo Diagnosis; else echo Plan; fi; }

# The issue description: the task, then the current plan when there is one.
issue_body() {
  local plan
  printf '## Task\n\n'; cat "$RUN_DIR/task.md"
  if [ "$SCENARIO" = epic ] && [ -f "$(epic_tasks)" ]; then printf '\n## Progress\n\n'; epic_status_view; fi
  if [ "${PLAN_VERSION:-0}" -gt 0 ] && [ -f "$RUN_DIR/plan.md" ]; then
    # GitHub rejects a description over 65536 characters.
    plan=$(cat "$RUN_DIR/plan.md")
    if [ ${#plan} -gt 60000 ]; then plan="${plan:0:60000}"$'\n\n(cut at 60000 characters; the whole '"$(plan_label)"' is in .orch/runs/'"$RUN_ID"'/plan.md)'; fi
    printf '\n## %s v%s\n\n%s\n' "$(plan_title)" "$PLAN_VERSION" "$plan"
  fi
  printf '\n---\nRun `%s` (%s) by `tools/orch`.\n' "$RUN_ID" "$SCENARIO"
}

# issue_comment <text>: posts an orch comment and prints its id.
issue_comment() {
  printf '%s\n%s\n' "$ISSUE_MARK" "$1" > "$RUN_DIR/issue-comment.md"
  jq -n --rawfile body "$RUN_DIR/issue-comment.md" '{body: $body}' \
    | "$ORCH_GH" api "repos/{owner}/{repo}/issues/$ISSUE/comments" -X POST --input - --jq .id 2>> "$RUN_DIR/issue.err"
}

# issue_note <text>: a comment that needs no answer; a failure is only a warning.
issue_note() {
  [ -n "${ISSUE:-}" ] || return 0
  issue_comment "$1" >/dev/null || log "warning: could not comment on issue #$ISSUE (see $RUN_DIR/issue.err)"
}

# post_plan: puts the current plan version into the issue and asks for an answer, once per version.
# Only comments newer than that question count as answers.
post_plan() {
  [ -n "${ISSUE:-}" ] && [ "${ISSUE_PLAN:-0}" != "$PLAN_VERSION" ] || return 0
  local id findings
  issue_body > "$RUN_DIR/issue-body.md"
  "$ORCH_GH" issue edit "$ISSUE" --body-file "$RUN_DIR/issue-body.md" >/dev/null 2>> "$RUN_DIR/issue.err" \
    || die "could not put the $(plan_label) into issue #$ISSUE (see $RUN_DIR/issue.err)"
  findings=$(arch_findings)
  id=$(issue_comment "$(printf '**%s v%s** is in the description. %s review: %s.\n\n%s\n\nReply `/approve` to implement it, `/reject` to stop the run, or write what to change: Claude revises the %s and the reviewer checks it again.' \
    "$(plan_title)" "$PLAN_VERSION" "$(reviewed_by "$ARCH_REVIEW")" "$(jq -r '.verdict' "$ARCH_REVIEW")" "${findings:-No findings.}" "$(plan_label)")") \
    || die "could not ask for the $(plan_label) approval in issue #$ISSUE (see $RUN_DIR/issue.err)"
  ISSUE_PLAN=$PLAN_VERSION; ISSUE_SEEN=$id
  save_state
  log "$(plan_label) v$PLAN_VERSION is in issue #$ISSUE: $ISSUE_URL"
}

# issue_answer: looks for your first comment after the last one handled. Sets ISSUE_REPLY to
# approve, reject or feedback (the text in ISSUE_FEEDBACK) and ISSUE_REPLY_ID to its id; fails
# when there is none yet. Comments from other accounts never count. The comment is not marked
# handled here: issue_handled does that once the answer is applied, so a run that dies on the way
# reads it again on resume.
issue_answer() {
  local comments reply body word
  [ -n "${ISSUE:-}" ] || return 1
  if [ -z "${ISSUE_LOGIN:-}" ]; then
    ISSUE_LOGIN=$("$ORCH_GH" api user --jq .login 2>> "$RUN_DIR/issue.err") || { log "warning: could not read your GitHub login"; return 1; }
  fi
  comments=$("$ORCH_GH" api "repos/{owner}/{repo}/issues/$ISSUE/comments?per_page=100" --paginate 2>> "$RUN_DIR/issue.err") \
    || { log "warning: could not read the comments of issue #$ISSUE (see $RUN_DIR/issue.err)"; return 1; }
  reply=$(printf '%s' "$comments" | jq -s -c --argjson seen "${ISSUE_SEEN:-0}" --arg me "$ISSUE_LOGIN" --arg mark "$ISSUE_MARK" \
    '[add // [] | .[] | select(.id > $seen and .user.login == $me and (.body | contains($mark) | not))] | sort_by(.id) | first // empty')
  [ -n "$reply" ] || return 1
  ISSUE_REPLY_ID=$(printf '%s' "$reply" | jq -r '.id')
  body=$(printf '%s' "$reply" | jq -r '.body' | tr -d '\r')
  # The command is the first word outside quotes: GitHub's "Quote reply" puts the question first.
  word=$(printf '%s\n' "$body" | awk 'NF && $1 !~ /^>/ { print tolower($1); exit }')
  case "$word" in
    /approve) ISSUE_REPLY=approve ;;
    /reject) ISSUE_REPLY=reject ;;
    *) ISSUE_REPLY=feedback; ISSUE_FEEDBACK=$body ;;
  esac
}

# issue_handled: the last answer read is applied; later reads skip it.
issue_handled() {
  if [ -n "${ISSUE_REPLY_ID:-}" ]; then ISSUE_SEEN=$ISSUE_REPLY_ID; ISSUE_REPLY_ID=; save_state; fi
}

# issue_reject: closes the issue of a rejected plan as not planned.
issue_reject() {
  [ -n "${ISSUE:-}" ] || return 0
  "$ORCH_GH" issue close "$ISSUE" --reason "not planned" --comment "$ISSUE_MARK
The $(plan_label) was rejected; the run stopped." >/dev/null 2>> "$RUN_DIR/issue.err" \
    || log "warning: could not close issue #$ISSUE (see $RUN_DIR/issue.err)"
}
