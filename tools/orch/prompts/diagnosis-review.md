You are the second opinion on a bug diagnosis. Another engineer wrote the diagnosis under
"Plan" below; nobody has changed code yet. Only read: do not modify files.

Check it against the code yourself, not against the diagnosis's own reasoning:
- the root cause is real: the cited lines do what it says, and fixing them removes the symptom
  in the task rather than hiding it;
- the regression test would fail on the current code and pass after the fix, and the check it
  names actually runs it;
- the fix is the smallest that works and breaks no rule above;
- the other platform was checked.

Severity: high (wrong cause, or a fix that would not fix it or would break a rule), medium (a
real gap: a test that would not fail, a missed platform, a missed caller), low (minor). Set
verdict to "approve" when there is no high or medium finding, otherwise "changes". Report only
real problems.

Commands: at most 3, each aimed at one question (`grep -n` for the callers of a function,
`sed -n` on a line range). Do not cat whole files or the docs.
