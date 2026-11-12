#!/usr/bin/env bash
# The checks GitHub Actions used to run, run on this Mac instead.
#
#   tools/check.sh                  checks the parts this branch changed against origin/main
#   tools/check.sh --all            backend, android and ios
#   tools/check.sh android ios      only these
#   tools/check.sh --base <ref>     compare with another ref
#
# backend: npm test (build + tests) against the local PostgreSQL; the tests start their own Supabase Auth.
# android: unit tests and a debug build. ios: the simulator build and the host tests.
# localization/ changes run android and ios. Exits non-zero when a check fails; logs stay in the
# folder printed at the end.
set -uo pipefail

root=$(git rev-parse --show-toplevel) || exit 2
cd "$root"
base=origin/main
parts=""

while [ $# -gt 0 ]; do
  case $1 in
    --all) parts="backend android ios" ;;
    --base) base=${2:?--base needs a ref}; shift ;;
    backend|android|ios) parts="$parts $1" ;;
    -h|--help) sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Unknown argument: $1 (see tools/check.sh --help)" >&2; exit 2 ;;
  esac
  shift
done

if [ -z "$parts" ]; then
  if [ "$base" = origin/main ]; then
    git fetch -q origin main 2>/dev/null || echo "Could not fetch origin/main; comparing with the local copy." >&2
  fi
  fork=$(git merge-base "$base" HEAD) || { echo "No common history with $base." >&2; exit 2; }
  # Committed on this branch, plus uncommitted and untracked files.
  changed=$( { git diff --name-only "$fork"; git ls-files --others --exclude-standard; } | sort -u)
  echo "$changed" | grep -q '^backend/' && parts="$parts backend"
  echo "$changed" | grep -qE '^(android|localization)/' && parts="$parts android"
  echo "$changed" | grep -qE '^(ios|localization)/' && parts="$parts ios"
  if [ -z "$parts" ]; then echo "Nothing to check: no changes in backend/, android/, ios/ or localization/ since $base."; exit 0; fi
fi

logs=$(mktemp -d "${TMPDIR:-/tmp}/masterapp-check.XXXXXX")
failed=""
summary=""

# A worktree has no backend/.env or local tools: use the main checkout's (both are git-ignored).
main_backend="$(cd "$(git rev-parse --git-common-dir)/.." && pwd)/backend"

check_backend() (
  cd backend || exit 1
  if [ ! -f .env ]; then
    [ -f "$main_backend/.env" ] || { echo "backend/.env is missing; copy .env.example and fill it in."; exit 1; }
    ln -s "$main_backend/.env" .env && echo "Linked backend/.env to $main_backend/.env"
  fi
  if [ ! -d .local ] && [ -x "$main_backend/.local/gotrue-bin/auth" ]; then
    export GOTRUE_BINARY="$main_backend/.local/gotrue-bin/auth"
  fi
  [ -d node_modules ] || npm ci || exit 1
  # The database is the main checkout's local PostgreSQL (started if it is not running).
  if [ -d .local ]; then npm run -s db:start; else (cd "$main_backend" && npm run -s db:start); fi || exit 1
  npm test
)

check_android() (
  cd android && ./gradlew :core:test :app:testDebugUnitTest assembleDebug
)

check_ios() (
  (cd ios/MasterApp && xcodebuild -project MasterApp.xcodeproj -scheme MasterApp \
    -destination 'generic/platform=iOS Simulator' build -quiet CODE_SIGNING_ALLOWED=NO) || exit 1
  zsh ios/MasterApp/Tests/run-host-tests.sh
)

for part in $parts; do
  echo "==> $part"
  started=$(date +%s)
  if "check_$part" > "$logs/$part.log" 2>&1; then
    result="PASS"
  else
    result="FAIL"
    failed="$failed $part"
    tail -n 40 "$logs/$part.log"
  fi
  line="$result $part ($(( $(date +%s) - started ))s)"
  echo "$line"
  summary="$summary$line"$'\n'
done

echo
printf '%s' "$summary"
echo "Logs: $logs"
[ -z "$failed" ]
