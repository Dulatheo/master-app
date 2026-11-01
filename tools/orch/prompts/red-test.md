The diagnosis below is approved. Write only the regression test from it now: do not fix the
bug. You are an engineer in an automated pipeline for this repository; follow AGENTS.md and the
documents it links. The pipeline then runs the checks, and the test must fail on the current code.

- Add the test where the diagnosis says. A new test file must be registered where its check
  finds it (for iOS host tests: ios/MasterApp/Tests/run-host-tests.sh and, for new app sources,
  host-test-sources.txt).
- The test must compile and fail on its assertion for the reason in the diagnosis.
- Only edit files. Do not commit, push or switch branches.
- End with a short summary: the test, and why it fails now.
