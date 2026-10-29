# refactor: change the structure, keep the behavior. Claude plans the moves (lib/plan.sh with the
# refactor prompts), Codex reviews the plan against docs/architecture.md, a human approves it,
# Claude implements it; the review treats any change in behavior as high, and a changed test
# file is called out in the PR.

scenario_refactor() {
  run_steps plan arch_review approve_plan implement_plan review security commit publish
}

# Test files the change touches: in a refactor the tests pin the behavior, so they should not
# need to change.
changed_tests() {
  { git diff --name-only "$BASE"; git ls-files --others --exclude-standard; } | sort -u \
    | grep -E '(^|/)(Tests?|tests?|__tests__)/|Tests?\.(swift|kt)$|\.(test|spec)\.[jt]s$' || true
}
