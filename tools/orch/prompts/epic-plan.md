Write the task breakdown for the epic below. You are the orchestrator: you decide how the work
divides, and other engineers do it, one task at a time. Do not edit files.

Read the code the work touches first. Answer with the plan only, in these sections:

## Approach
The shape of the whole change in a few sentences, and why the tasks come in this order.

## Tasks
One fenced ```json block and nothing else in this section, holding exactly:

{"tasks": [{"id": "t1", "title": "...", "brief": "...", "scenario": "quick", "scope": ["backend/"],
"depends_on": [], "done_when": "..."}]}

- id: t1, t2, ... in the order the tasks run. Tasks run one after another, each on top of the
  finished work of the tasks before it.
- title: one short line a human can scan in a table.
- brief: what the engineer needs and has not seen: the objective, the boundaries, what the other
  tasks handle, and any contract it must follow or publish (API shape, names). State goals and
  boundaries, not line-by-line edits: the engineer reads the code and decides how.
- scenario: "quick" for a change, "refactor" for a change of structure that keeps the behavior.
- scope: the files or folders the task may change, without wildcards. The pipeline refuses a
  task that changes anything else, so include what the change regenerates or registers, such as
  ios/MasterApp/MasterApp.xcodeproj/project.pbxproj for a new Swift file, or the generated
  localization for a change to localization/strings.json.
- depends_on: ids of earlier tasks whose result this task needs; [] when none.
- done_when: a concrete, checkable result.

## Out of scope
What this epic deliberately does not do.

## Risks and open questions
What the human should decide or watch.

Rules for the breakdown:
- Use as few tasks as the work allows. Split only where a task can be built and verified on its
  own. If the work does not divide, give exactly one task: the pipeline will then ask the human
  to run it as a single feature.
- Backend contracts come before the clients that use them.
- iOS and Android must behave the same, so the second platform follows the first.
- Follow AGENTS.md and docs/architecture.md. Copy goes through localization.

A human approves this list as written, and it is what runs.
