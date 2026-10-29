Write the plan for the refactoring described under "Task". The behavior must not change: the
same screens, requests, data and errors, for the user and for the backend. Do not edit files.

Follow docs/architecture.md: the target architecture and, for iOS modules, the migration plan
and the Clients module as the reference. Read the code that moves and every caller of it.

Answer with the plan only, in these sections:

## Approach
The shape of the change in a few sentences.

## Moves
What leaves where and lands where: types, methods, state; what callers change to.

## Steps
Ordered; each names the files to change, add, move or delete, including project.pbxproj and
ios/MasterApp/Tests/host-test-sources.txt for iOS files.

## Behavior that must not change
The observable behavior this code has now (loading, errors, stale responses, ordering, what
is sent to the backend), so the reviewer can check each item.

## Tests
The existing tests that pin this behavior, and new ones to add before or with the move. Existing
tests should not need to change; say why if one does.

## Risks and open questions
What the human should decide or watch.
