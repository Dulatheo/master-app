# The pull request review by Copilot CLI. Copilot only reads; the script posts its findings as a
# PR review from your GitHub account. After an orch PR, Claude works on the findings, replies to
# each one and pushes, and Copilot reviews again. ORCH_COPILOT points at a stub in tests.

ORCH_COPILOT=${ORCH_COPILOT:-copilot}
# Fix rounds after the first Copilot review of an orch PR.
ORCH_COPILOT_ROUNDS=${ORCH_COPILOT_ROUNDS:-2}

# copilot_run <step> <prompt-file>: read-only, no GitHub tools; the JSON answer lands in <step>.json.
# Returns non-zero instead of exiting, so callers decide whether a failure matters.
copilot_run() {
  local step=$1 prompt=$2 raw="$RUN_DIR/$1.txt" out="$RUN_DIR/$1.json"
  local args=(-p "$(cat "$prompt")" -s --disable-builtin-mcps --deny-tool write
    --allow-tool "shell(git diff:*)" "shell(git show:*)" "shell(git log:*)")
  if [ -n "${ORCH_COPILOT_MODEL:-}" ]; then args+=(--model "$ORCH_COPILOT_MODEL"); fi
  command -v "$ORCH_COPILOT" >/dev/null 2>&1 || { log "copilot is not installed"; return 1; }
  log "copilot: $step"
  with_own_node "$ORCH_COPILOT" "${args[@]}" > "$raw" 2> "$RUN_DIR/$step.err" \
    || { log "copilot failed (see $RUN_DIR/$step.err)"; return 1; }
  # Copilot has no schema option: the JSON object is cut out of the answer.
  json_object < "$raw" > "$out"
  jq -e '(.verdict | IN("approve", "changes")) and (.findings | type == "array")' "$out" >/dev/null 2>&1 \
    || { log "copilot answered without the expected JSON (see $raw)"; return 1; }
  if empty_review "$out"; then log "copilot asked for changes but listed none: $(jq -r '.summary' "$out")"; return 1; fi
}

# The prompt reaches Copilot as a command-line argument, and macOS refuses arguments over about
# 1 MB, so the PR diff in it is cut at this many bytes.
COPILOT_DIFF_LIMIT=200000

# copilot_review_pr <number> [step]: reviews the PR diff and posts the result as one PR review;
# the answer lands in <step>.json.
copilot_review_pr() {
  local pr=$1 step=${2:-copilot-review}
  local prompt="$RUN_DIR/$step.prompt.md" review="$RUN_DIR/$step.json" diff="$RUN_DIR/$step.diff"
  "$ORCH_GH" pr diff "$pr" > "$diff" || { log "could not read the diff of PR #$pr"; return 1; }
  cat "$ORCH_DIR/prompts/copilot-review.md" > "$prompt"
  printf '\n## Diff of pull request #%s\n\n```diff\n' "$pr" >> "$prompt"
  if [ "$(wc -c < "$diff")" -gt $COPILOT_DIFF_LIMIT ]; then
    head -c $COPILOT_DIFF_LIMIT "$diff" >> "$prompt"
    printf '\n[diff cut at %s bytes; run git diff on the files it lists for the rest]\n' $COPILOT_DIFF_LIMIT >> "$prompt"
  else
    cat "$diff" >> "$prompt"
  fi
  printf '```\n' >> "$prompt"
  copilot_run "$step" "$(reviewer_prompt "$step" "$prompt")" || return 1
  post_review "$pr" "$review"
}

# post_review <number> <review-json>: findings with a line become line comments; GitHub rejects
# comments on lines outside the diff, so on a rejection everything goes into the review body.
# <review>.threads.json gets, per finding, the id of its line comment (null when in the body).
post_review() {
  local pr=$1 review=$2 payload="${2%.json}.payload.json" threads="${2%.json}.threads.json" id
  local header='**Copilot review** (via `tools/orch`): \(.verdict) — \(.summary)'
  jq "{event: \"COMMENT\",
       body: ([\"$header\"] + [.findings[] | select(.line == null) | \"- **[\(.severity)] \(.title)** (\(.file))\\n  \(.detail)\"] | join(\"\\n\\n\")),
       comments: [.findings[] | select(.line != null) | {path: .file, line, side: \"RIGHT\", body: \"**[\(.severity)] \(.title)**\\n\\n\(.detail)\"}]}" \
    "$review" > "$payload"
  jq '[.findings[] | {comment: null}]' "$review" > "$threads"
  if id=$("$ORCH_GH" api "repos/{owner}/{repo}/pulls/$pr/reviews" -X POST --input "$payload" --jq .id 2>"$RUN_DIR/copilot-post.err"); then
    review_threads "$pr" "$id" "$review" "$threads"
  else
    jq "{event: \"COMMENT\",
         body: ([\"$header\"] + [.findings[] | \"- **[\(.severity)] \(.title)** (\(.file)\(if .line then \":\(.line)\" else \"\" end))\\n  \(.detail)\"] | join(\"\\n\\n\"))}" \
      "$review" > "$payload"
    "$ORCH_GH" api "repos/{owner}/{repo}/pulls/$pr/reviews" -X POST --input "$payload" >/dev/null 2>>"$RUN_DIR/copilot-post.err" \
      || { log "could not post the Copilot review (see $RUN_DIR/copilot-post.err)"; return 1; }
  fi
  log "posted the Copilot review on PR #$pr: $(jq -r '.verdict' "$review"), $(jq '.findings | length' "$review") finding(s)"
  log_findings "$review"
}

# review_threads <number> <review-id> <review-json> <threads-json>: finds the line comment of each
# finding by its file, line and text; each comment goes to one finding, so two identical findings
# get one comment each. A finding whose comment is not found gets its reply in the PR conversation.
review_threads() {
  local comments="${3%.json}.comments.json"
  "$ORCH_GH" api "repos/{owner}/{repo}/pulls/$1/reviews/$2/comments" > "$comments" 2>>"$RUN_DIR/copilot-post.err" \
    || { log "warning: could not read the comments of the Copilot review; replies go into the PR conversation"; return 0; }
  jq --slurpfile posted "$comments" 'reduce .findings[] as $f ({used: [], threads: []};
      . as $acc
      | (if $f.line == null then null
         else ("**[\($f.severity)] \($f.title)**\n\n\($f.detail)") as $body
           | [$posted[0][] | select(.path == $f.file and .line == $f.line and .body == $body) | .id
              | select(. as $id | $acc.used | any(. == $id) | not)][0]
         end) as $id
      | .threads += [{comment: $id}]
      | if $id == null then . else .used += [$id] end)
    | .threads' "$3" > "$4"
}

# copilot_rounds: after an orch PR, Copilot reviews it; while it has findings, Claude works on them
# (copilot_fix) and Copilot reviews the pushed fix, up to ORCH_COPILOT_ROUNDS fix rounds. Findings
# left after that stay on the PR for a human: they never undo the finished run.
copilot_rounds() {
  [ -n "${PR:-}" ] || return 0
  local round=${COPILOT_ROUND:-0} review
  # A resume after a fix round stopped on its checks or scans: the fix waits uncommitted in the
  # working tree, perhaps changed by hand. It goes through the checks and scans again before the push.
  if [ -f "$RUN_DIR/copilot-fix-$((round + 1)).md" ] && [ -n "$(git status --porcelain)" ]; then
    log "resuming Copilot fix round $((round + 1)) with the changes in the working tree"
    copilot_fix $((round + 1)) "$RUN_DIR/copilot-review-$round.json" resume || return 0
    round=$((round + 1))
    COPILOT_ROUND=$round
    save_state
  fi
  while :; do
    review="$RUN_DIR/copilot-review-$round.json"
    copilot_review_pr "$PR" "copilot-review-$round" \
      || { log "warning: the Copilot review did not run; run tools/orch/orch review-pr $PR later"; return 0; }
    if [ "$(jq '.findings | length' "$review")" = 0 ]; then log "Copilot has no findings on PR #$PR"; return 0; fi
    if [ "$round" -ge "$ORCH_COPILOT_ROUNDS" ]; then
      log "Copilot findings are still open after $round fix round(s); they stay on PR #$PR for you"
      return 0
    fi
    round=$((round + 1))
    copilot_fix "$round" "$review" || return 0
    COPILOT_ROUND=$round
    save_state
  done
}

# copilot_fix <round> <review-json> [resume]: Claude works on the findings (with resume, the fix is
# already in the working tree); with a change, the checks and the security scans run and it is
# committed and pushed. Then each finding gets Claude's reply. Fails when nothing changed, as
# another review of the same code would only repeat itself. A failed check or a security blocker
# stops the run with the fix uncommitted, for a human to finish and resume.
copilot_fix() {
  local round=$1 review=$2 step="copilot-fix-$1" answer="$RUN_DIR/copilot-reply-$1.out.json" changed=0 sha=
  if [ "${3:-}" != resume ]; then
    prompt_file "$step" "$ORCH_DIR/prompts/copilot-fix.md"
    copilot_findings "$review" >> "$RUN_DIR/$step.prompt.md"
    claude_run "$step" "$RUN_DIR/$step.prompt.md"
  fi
  git add -A -N
  if [ -n "$(git status --porcelain)" ]; then changed=1; fi
  if [ $changed = 1 ]; then
    log "Copilot fix round $round changed:"
    log_diff_stat HEAD
    COPILOT_FIXING=1
    run_checks "copilot-$round" \
      || stop "checks fail after Copilot fix round $round; see $CHECK_SUMMARY.$(resume_hint)"
    # The same scans as before every commit (lib/security.sh); a blocker stops for a human.
    security_scan "copilot-$round" \
      || stop "security findings after Copilot fix round $round; see $BLOCKERS.$(resume_hint)"
    COPILOT_FIXING=0
  fi
  copilot_reply_prompt "$round" "$review"
  claude_answer "copilot-reply-$round" "$RUN_DIR/copilot-reply-$round.prompt.md" "$ORCH_DIR/schemas/copilot-reply.json"
  if [ $changed = 1 ]; then
    commit_change "$answer"
    git push -q
    sha=$(git rev-parse --short HEAD)
  else
    log "Claude changed nothing after the Copilot review; it only replies"
  fi
  post_replies "$review" "$answer" "$sha"
  [ $changed = 1 ]
}

# Numbered findings, as the fix and the reply prompts refer to them.
copilot_findings() { # <review-json>
  printf '\n## Copilot findings\n\n'
  jq -r '.findings | to_entries[] | "\(.key + 1). [\(.value.severity)] \(.value.file):\(.value.line // "-") \(.value.title)\n   \(.value.detail)"' "$1"
}

copilot_reply_prompt() { # <round> <review-json>
  local out="$RUN_DIR/copilot-reply-$1.prompt.md"
  prompt_file "copilot-reply-$1" "$ORCH_DIR/prompts/copilot-reply.md"
  copilot_findings "$2" >> "$out"
  printf '\n## Implementer summary\n\n' >> "$out"; cat "$RUN_DIR/copilot-fix-$1.md" >> "$out"
  printf '\n## Diff of the fix\n\n```diff\n' >> "$out"
  diff_excerpt HEAD >> "$out"
  printf '```\n' >> "$out"
}

# post_replies <review-json> <answer-json> <commit>: each reply goes under its finding's line
# comment; the replies to findings without one go into one PR conversation comment.
post_replies() {
  local review=$1 answer=$2 sha=$3 threads="${1%.json}.threads.json" count n body comment title general=
  count=$(jq '.findings | length' "$review")
  n=1
  while [ $n -le "$count" ]; do
    body=$(jq -r --argjson n $n --arg sha "$sha" '[.replies[] | select(.finding == $n)][0]
      | if . == null then "Claude gave no reply to this finding; it is left for a human."
        else .reply + (if .fixed and $sha != "" then "\n\nFixed in \($sha)." else "" end) end' "$answer")
    body="**Claude** (via \`tools/orch\`): $body"
    comment=$(jq -r --argjson i $((n - 1)) '.[$i].comment // empty' "$threads")
    if [ -n "$comment" ]; then
      jq -n --arg body "$body" '{body: $body}' \
        | "$ORCH_GH" api "repos/{owner}/{repo}/pulls/$PR/comments/$comment/replies" -X POST --input - >/dev/null 2>>"$RUN_DIR/copilot-post.err" \
        || log "warning: could not reply to Copilot's comment $comment (see $RUN_DIR/copilot-post.err)"
    else
      title=$(jq -r --argjson i $((n - 1)) '.findings[$i].title' "$review")
      general="${general}- **${title}**: ${body#*: }"$'\n'
    fi
    n=$((n + 1))
  done
  if [ -n "$general" ]; then
    jq -n --arg body "$(printf '**Claude** on the Copilot review (via `tools/orch`):\n\n%s' "$general")" '{body: $body}' \
      | "$ORCH_GH" api "repos/{owner}/{repo}/issues/$PR/comments" -X POST --input - >/dev/null 2>>"$RUN_DIR/copilot-post.err" \
      || log "warning: could not post the replies to Copilot on PR #$PR (see $RUN_DIR/copilot-post.err)"
  fi
  log "replied to $count Copilot finding(s) on PR #$PR"
}
