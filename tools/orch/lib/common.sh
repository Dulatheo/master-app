# Shared helpers: logging, the run directory and confirmation gates. Bash 3.2 compatible.

REPO_ROOT=$(git rev-parse --show-toplevel 2>/dev/null) || { echo "orch: run it inside a git repository" >&2; exit 1; }
CALLER_DIR=$PWD
cd "$REPO_ROOT"

# An existing path given on the command line, made absolute against the caller's directory.
abs_path() {
  local path=$1
  case "$path" in /*) ;; *) path="$CALLER_DIR/$path" ;; esac
  [ -e "$path" ] || die "$1 does not exist"
  printf '%s/%s\n' "$(cd "$(dirname "$path")" && pwd)" "$(basename "$path")"
}

log() {
  local line
  line=$(printf '[orch %s] %s' "$(date +%H:%M:%S)" "$*")
  echo "$line" >&2
  if [ -n "${RUN_DIR:-}" ]; then echo "$line" >> "$RUN_DIR/orch.log"; fi
}

die() { log "error: $*"; exit 1; }

# Exit code 2 means the pipeline ran but a human has to decide what happens next.
stop() { log "stopped: $*"; exit 2; }

need() { command -v "$1" >/dev/null 2>&1 || die "$1 is not installed"; }

# keep_awake: keeps the Mac from idle sleep for as long as this orch process lives. A Mac that
# slept mid-run cut Claude's answers short and stretched a seven-minute step to over two hours.
# The display may still turn off, and closing the lid still sleeps. ORCH_CAFFEINATE="" turns it
# off; where the command is missing (not macOS) nothing happens.
ORCH_CAFFEINATE=${ORCH_CAFFEINATE-caffeinate}
keep_awake() {
  [ -n "$ORCH_CAFFEINATE" ] && command -v "$ORCH_CAFFEINATE" >/dev/null 2>&1 || return 0
  "$ORCH_CAFFEINATE" -i -w $$ </dev/null >/dev/null 2>&1 &
}

# log_lines [prefix]: each line of stdin as a log line, cut at 120 characters.
log_lines() {
  local line
  while IFS= read -r line; do log "${1:-  }${line:0:120}"; done
}

# log_findings <review-json>: one log line per finding of a review (Codex, Cursor or Copilot).
log_findings() {
  jq -r '.findings[]? | "[\(.severity)] \(.title)\(if .file then " (\(.file)\(if .line then ":\(.line)" else "" end))" else "" end)"' "$1" | log_lines
}

# log_diff_stat <tree-ish>: the files the working tree changed since <tree-ish>, as git diff --stat.
log_diff_stat() {
  local stat
  stat=$(git diff --stat=110 "$1")
  if [ -n "$stat" ]; then printf '%s\n' "$stat" | tail -n 16 | log_lines; else log "  no changes"; fi
}

# with_own_node <cli> <args...>: runs an npm-installed CLI with the Node it was installed under.
# The agent CLIs start with `#!/usr/bin/env node`; when another Node comes first in PATH (an nvm
# version picked by a project or shell), Copilot CLI fails with "no platform package found".
with_own_node() {
  local dir
  dir=$(dirname "$(command -v "$1")")
  if [ -x "$dir/node" ]; then PATH="$dir:$PATH" "$@"; else "$@"; fi
}

# json_object: prints the text from the first "{" to the last "}" of stdin, for agents with no
# schema option. It cuts by character, not by line: a model may glue a sentence to the JSON.
json_object() {
  LC_ALL=C awk 'BEGIN { RS = "\001" } {
    s = index($0, "{"); e = 0
    for (i = length($0); i > s; i--) if (substr($0, i, 1) == "}") { e = i; break }
    if (s && e) print substr($0, s, e - s + 1)
  }'
}

# Lowercase ASCII words joined by dashes; empty for a task with no Latin letters or digits.
slug() {
  printf '%s' "$1" | tr '[:upper:]' '[:lower:]' \
    | LC_ALL=C sed -e 's/[^a-z0-9]/-/g' -e 's/--*/-/g' -e 's/^-//' | cut -c1-30 | sed 's/-$//'
}

preflight() {
  need git; need jq; need "$ORCH_CLAUDE"; need "$ORCH_CODEX"
  if [ "$OPEN_PR" = 1 ] || [ "$USE_ISSUE" = 1 ]; then need "$ORCH_GH"; fi
  [ -z "$(git status --porcelain)" ] || die "the working tree has uncommitted changes; commit or stash them first"
  git rev-parse -q --verify "$BASE^{commit}" >/dev/null || die "base $BASE does not exist"
}

# Creates .orch/runs/<id>/ for this run's prompts, answers and logs, and names the branch.
# ORCH_RUN_ID gives the run a known id instead of a generated one, so a parent process can find
# the run's folder and branch. It also names a path and a branch, so it is checked, and an id
# already used is refused: a worker must never write over another run's state.
start_run() { # <scenario> <task>
  local name exclude
  name=$(slug "$2")
  if [ -n "${ORCH_RUN_ID:-}" ]; then
    case "$ORCH_RUN_ID" in
      .*|*[!A-Za-z0-9._-]*) die "ORCH_RUN_ID may hold only letters, digits, dots, dashes and underscores, and must not start with a dot" ;;
    esac
    git check-ref-format "refs/heads/orch/$ORCH_RUN_ID" || die "ORCH_RUN_ID $ORCH_RUN_ID cannot name a branch"
    [ ! -e "$REPO_ROOT/.orch/runs/$ORCH_RUN_ID" ] || die "run $ORCH_RUN_ID already exists"
    ! git rev-parse -q --verify "refs/heads/orch/$ORCH_RUN_ID" >/dev/null || die "branch orch/$ORCH_RUN_ID already exists"
    RUN_ID=$ORCH_RUN_ID
  else
    RUN_ID="$(date +%Y%m%d-%H%M%S)-$1${name:+-$name}"
  fi
  RUN_DIR="$REPO_ROOT/.orch/runs/$RUN_ID"
  BRANCH="orch/$RUN_ID"
  mkdir -p "$RUN_DIR"
  printf '%s\n' "$2" > "$RUN_DIR/task.md"
  # Run logs never reach a commit, whatever the repository's .gitignore says.
  exclude=$(git rev-parse --git-path info/exclude)
  mkdir -p "$(dirname "$exclude")"
  grep -qx '/.orch/' "$exclude" 2>/dev/null || echo '/.orch/' >> "$exclude"
}

# The human's terminal. ORCH_NO_TTY=1 behaves as if nobody can answer (tests run it from a real
# terminal too); tests also point ORCH_TTY at a file of answers and ORCH_TTY_OUT at a log.
ORCH_TTY=${ORCH_TTY:-/dev/tty}
ORCH_TTY_OUT=${ORCH_TTY_OUT:-/dev/tty}
has_tty() { [ "${ORCH_NO_TTY:-0}" != 1 ] && ( : < "$ORCH_TTY" ) 2>/dev/null; }

# Opens the terminal once as fd 3 for the whole run: every ask reads its own next line, even in
# the subshell of $(ask ...), because the subshells share the read position.
open_tty() { if has_tty; then exec 3< "$ORCH_TTY"; fi; }

# ask <prompt>: one line typed by the human; fails when there is nothing left to read.
ask() {
  local answer
  printf '%s ' "$1" >> "$ORCH_TTY_OUT"
  { read -r answer <&3; } 2>/dev/null || return 1
  printf '%s\n' "$answer"
}

# choose <question> <y|n>: the human's answer, or the default when nobody can answer.
choose() {
  local hint=[y/N] answer
  if [ "$2" = y ]; then hint=[Y/n]; fi
  if ! has_tty; then [ "$2" = y ]; return; fi
  answer=$(ask "$1 $hint") || answer=
  case "${answer:-$2}" in y|Y|yes) return 0 ;; *) return 1 ;; esac
}

# Claude's cost at API prices so far; an epic's includes its workers (folders named <id>-t<n>).
total_cost() {
  local workers=
  if [ "${SCENARIO:-}" = epic ]; then workers=$(cat "$RUN_DIR"-t*/costs 2>/dev/null || true); fi
  { cat "$RUN_DIR/costs" 2>/dev/null || true; printf '%s\n' "$workers"; } | awk '{ s += $1 } END { printf "%.2f", s }'
}
