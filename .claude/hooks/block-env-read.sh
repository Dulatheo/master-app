#!/bin/sh
# PreToolUse hook: keeps AI agents away from env files, which hold secrets (AGENTS.md rule 4).
# Blocks file tools whose target is an env file and shell commands that name one.
# Templates (.env.example, .env.sample, .env.template) stay readable.
# Reads the tool call as JSON on stdin; exit 2 blocks the call and shows stderr to the agent.

input=$(cat)
tool=$(printf '%s' "$input" | jq -r '.tool_name // ""')

deny() {
  echo "Blocked: env files hold secrets and are not to be read or changed by an agent. Use backend/.env.example for the variable names, or ask the user." >&2
  exit 2
}

# True when the last path segment is `.env`, `.env.<name>` or `<name>.env`, and not a template.
is_env_path() {
  base=${1##*/}
  case "$base" in
    .env.example|.env.sample|.env.template) return 1 ;;
    .env|.env.*|*.env) return 0 ;;
  esac
  return 1
}

case "$tool" in
  Read|Edit|Write|NotebookEdit)
    path=$(printf '%s' "$input" | jq -r '.tool_input.file_path // .tool_input.notebook_path // ""')
    if is_env_path "$path"; then deny; fi
    ;;
  Grep|Glob)
    for value in $(printf '%s' "$input" | jq -r '[.tool_input.path, .tool_input.glob, .tool_input.pattern] | map(select(. != null)) | .[]' | tr ' ' '\n'); do
      [ "$tool" = Grep ] && [ "$value" = "$(printf '%s' "$input" | jq -r '.tool_input.pattern // ""')" ] && continue
      if is_env_path "$value"; then deny; fi
    done
    ;;
  Bash)
    command=$(printf '%s' "$input" | jq -r '.tool_input.command // ""')
    # Drop the template names, then look for an env file name as a word of its own.
    rest=$(printf '%s' "$command" | sed -E 's/\.env\.(example|sample|template)//g')
    if printf '%s' "$rest" | grep -Eq "(^|[[:space:]/'\"=<(])(\.env(\.[A-Za-z0-9_-]+)?|[A-Za-z0-9_-]+\.env)([[:space:]'\";|&)>]|\$)"; then deny; fi
    ;;
esac
exit 0
