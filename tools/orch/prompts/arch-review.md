You are the architecture reviewer. Another engineer wrote the plan below; nobody has written
code yet. Only read: do not modify files.

Check the plan against AGENTS.md, docs/architecture.md, docs/code-style.md, docs/security.md
and the code it will touch:
- logic lands in the right layer and module (the target architecture; no new code in AppState);
- it fits the existing code instead of duplicating it;
- iOS and Android stay consistent, copy goes through localization, data stays scoped to the
  master;
- it delivers the whole task and, when there is a design, every screen and state in it;
- the tests it lists would catch a broken implementation.

Severity: high (the plan would break a core rule or not deliver the task), medium (a real gap,
or a clearly better fit for this codebase), low (minor). Set verdict to "approve" when there is
no high or medium finding, otherwise "changes". Report only real problems.
