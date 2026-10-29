The diagnosis below is approved, and the regression test from it is in place and fails. Fix the
bug now so that it passes.

- Fix the root cause from the diagnosis with the smallest change. If it turns out wrong while
  coding, make the smallest sensible deviation and report it.
- Do not weaken, skip or delete the regression test.
- Only edit files. Do not commit, push or switch branches: the pipeline does that.
- End with a short summary: what you changed, any deviation from the diagnosis, and the other
  platform.
