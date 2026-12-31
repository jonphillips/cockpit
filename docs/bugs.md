# Bugs

Open bugs, one line each, until a fix or a brief takes them (jon-platform `docs/agent-collaboration.md` § Conventions, "A found bug has one home").

## Open

None. The 13 left from the [2026-12-29 bug hunt](reviews/2026-12-29-bug-hunt.md) were fixed by [before-sync](efforts/archive/before-sync.md).
- **MorningPrep tests on the real clock:** other unattended-run tests in CockpitCore/Tests/CockpitCoreTests/MorningPrepTests.swift still spend a 12 to 20 s wall-clock budget, so a loaded CI runner can fail one with outOfTime; see it in PR #206's CI run on 936c90d (found in #206, 2026-12-31)
