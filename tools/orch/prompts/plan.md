Write the implementation plan for the task, using both opinions above and settling where they
disagree. Do not edit files. Answer with the plan only, in these sections:

## Approach
The shape of the change in a few sentences.

## Steps
Ordered; each names the files to change or add.

## Tests
What proves it works: which test programs to extend and which cases to add.

## Design system gaps
Only when there is a design: elements with no matching component or token in DesignSystem, and
what you propose for each, or "None".

## Risks and open questions
What the human should decide or watch.

The human approves this plan and you then implement it, so be specific. Follow AGENTS.md and
docs/architecture.md: new logic goes into the feature's module, not AppState; iOS and Android
stay consistent; copy goes through localization.
