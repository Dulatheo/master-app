# Shared helpers: logging, the run directory and confirmation gates. Bash 3.2 compatible.

REPO_ROOT=$(git rev-parse --show-toplevel 2>/dev/null) || { echo "orch: run it inside a git repository" >&2; exit 1; }
cd "$REPO_ROOT"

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

# Lowercase ASCII words joined by dashes; empty for a task with no Latin letters or digits.
slug() {
  printf '%s' "$1" | tr '[:upper:]' '[:lower:]' \
    | LC_ALL=C sed -e 's/[^a-z0-9]/-/g' -e 's/--*/-/g' -e 's/^-//' | cut -c1-30 | sed 's/-$//'
}

preflight() {
  need git; need jq; need "$ORCH_CLAUDE"; need "$ORCH_CODEX"
  if [ "$OPEN_PR" = 1 ]; then need gh; fi
  [ -z "$(git status --porcelain)" ] || die "the working tree has uncommitted changes; commit or stash them first"
  git rev-parse -q --verify "$BASE^{commit}" >/dev/null || die "base $BASE does not exist"
}

# Creates .orch/runs/<id>/ for this run's prompts, answers and logs, and names the branch.
start_run() { # <scenario> <task>
  local name exclude
  name=$(slug "$2")
  RUN_ID="$(date +%Y%m%d-%H%M%S)-$1${name:+-$name}"
  RUN_DIR="$REPO_ROOT/.orch/runs/$RUN_ID"
  BRANCH="orch/$RUN_ID"
  mkdir -p "$RUN_DIR"
  printf '%s\n' "$2" > "$RUN_DIR/task.md"
  # Run logs never reach a commit, whatever the repository's .gitignore says.
  exclude=$(git rev-parse --git-path info/exclude)
  mkdir -p "$(dirname "$exclude")"
  grep -qx '/.orch/' "$exclude" 2>/dev/null || echo '/.orch/' >> "$exclude"
}

confirm() { # <question>
  local answer
  if [ "$ORCH_YES" = 1 ]; then return 0; fi
  ( : < /dev/tty ) 2>/dev/null || stop "$1 There is no terminal to answer; re-run with --yes to approve."
  printf '%s [y/N] ' "$1" > /dev/tty
  read -r answer < /dev/tty || answer=
  case "$answer" in y|Y|yes) return 0 ;; *) return 1 ;; esac
}

total_cost() {
  if [ -s "$RUN_DIR/costs" ]; then awk '{ s += $1 } END { printf "%.2f", s }' "$RUN_DIR/costs"; else echo 0.00; fi
}
