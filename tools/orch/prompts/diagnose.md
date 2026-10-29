Diagnose the bug described under "Task" before anyone fixes it. Do not edit files.

Read the code the bug goes through and find the root cause: the line that does the wrong thing
and why, not only where the symptom shows. When something is attached, read it first. Check
whether the other platform (iOS / Android, or the web page and the backend) has the same bug:
AGENTS.md requires both apps to behave the same.

Answer with the diagnosis only, in these sections:

## Reproduction
Steps, data and the expected versus actual result.

## Root cause
The cause, with file:line references and the code path that leads there. If you cannot find it,
say "Unknown", what you ruled out, and what a human should check.

## Regression test
The test to add first: the file (an existing test program where one fits), the case, and why
it fails on the current code. It must compile and fail on its assertion, not on a missing type.
Say which check from AGENTS.md runs it.

## Fix
The smallest change that removes the cause, file by file.

## Other platform
Same bug there or not, with references; what to change there, or a note for a follow-up.

## Risks and open questions
What the human should decide or watch.
