
## This is a refactoring

The behavior must not change. Any change in what the user sees, what is sent to the backend, or
how loading, errors and stale responses are handled is a high finding, even if it looks like an
improvement. So is a moved or new iOS file missing from project.pbxproj or host-test-sources.txt.
A changed existing test needs a reason; without one it is a medium finding.
