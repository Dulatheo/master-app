You will plan and build this change. Before planning, give your opinion. Only read: do not edit
files, and do not write the plan yet.

Read the task, then the code it touches, starting from AGENTS.md and docs/architecture.md. Be
concrete, naming files and types:
- how you would do it in this codebase;
- what could go wrong or is easy to miss (edge cases, iOS and Android parity, localization, data
  scoped to the master);
- what the task leaves open for a human to decide.

Then decide whether the change needs a visual design before planning: needed for a new screen,
a new flow or a visible layout change; not needed for logic, data, fixes, and small copy or
style changes within existing patterns. End with exactly one of these lines:

Design: needed — <one-sentence reason>
Design: not needed — <one-sentence reason>
