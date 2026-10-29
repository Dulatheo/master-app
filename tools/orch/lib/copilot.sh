# The final pull request review by Copilot CLI. Copilot only reads; the script posts its
# findings as a PR review from your GitHub account. ORCH_COPILOT points at a stub in tests.

ORCH_COPILOT=${ORCH_COPILOT:-copilot}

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
  # Copilot has no schema option: take the JSON object between the first "{" and the last "}".
  awk '/\{/ && !s { s = 1 } s { print }' "$raw" | awk '{ a[NR] = $0 } /\}/ { e = NR } END { for (i = 1; i <= e; i++) print a[i] }' \
    | sed -e 's/^```json//' -e 's/^```//' > "$out"
  jq -e '(.verdict | IN("approve", "changes")) and (.findings | type == "array")' "$out" >/dev/null 2>&1 \
    || { log "copilot answered without the expected JSON (see $raw)"; return 1; }
}

# copilot_review_pr <number>: reviews the PR diff and posts the result as one PR review.
copilot_review_pr() {
  local pr=$1 prompt="$RUN_DIR/copilot-review.prompt.md" review="$RUN_DIR/copilot-review.json"
  cat "$ORCH_DIR/prompts/copilot-review.md" > "$prompt"
  printf '\n## Diff of pull request #%s\n\n```diff\n' "$pr" >> "$prompt"
  "$ORCH_GH" pr diff "$pr" >> "$prompt" || { log "could not read the diff of PR #$pr"; return 1; }
  printf '```\n' >> "$prompt"
  copilot_run copilot-review "$prompt" || return 1
  post_review "$pr" "$review"
}

# post_review <number> <review-json>: findings with a line become line comments; GitHub rejects
# comments on lines outside the diff, so on a rejection everything goes into the review body.
post_review() {
  local pr=$1 review=$2 payload="$RUN_DIR/copilot-review.payload.json"
  local header='**Copilot review** (via `tools/orch`): \(.verdict) — \(.summary)'
  jq "{event: \"COMMENT\",
       body: ([\"$header\"] + [.findings[] | select(.line == null) | \"- **[\(.severity)] \(.title)** (\(.file))\\n  \(.detail)\"] | join(\"\\n\\n\")),
       comments: [.findings[] | select(.line != null) | {path: .file, line, side: \"RIGHT\", body: \"**[\(.severity)] \(.title)**\\n\\n\(.detail)\"}]}" \
    "$review" > "$payload"
  if ! "$ORCH_GH" api "repos/{owner}/{repo}/pulls/$pr/reviews" -X POST --input "$payload" >/dev/null 2>"$RUN_DIR/copilot-post.err"; then
    jq "{event: \"COMMENT\",
         body: ([\"$header\"] + [.findings[] | \"- **[\(.severity)] \(.title)** (\(.file)\(if .line then \":\(.line)\" else \"\" end))\\n  \(.detail)\"] | join(\"\\n\\n\"))}" \
      "$review" > "$payload"
    "$ORCH_GH" api "repos/{owner}/{repo}/pulls/$pr/reviews" -X POST --input "$payload" >/dev/null 2>>"$RUN_DIR/copilot-post.err" \
      || { log "could not post the Copilot review (see $RUN_DIR/copilot-post.err)"; return 1; }
  fi
  log "posted the Copilot review on PR #$pr: $(jq -r '.verdict' "$review"), $(jq '.findings | length' "$review") finding(s)"
}
