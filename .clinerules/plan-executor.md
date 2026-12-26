# Local Execution Protocol (`PLAN.md`)

When executing tasks from `PLAN.md`:
1. **Read First:** Always inspect `PLAN.md` and the specific target files listed in the active phase before making edits.
2. **One Phase at a Time:** Execute only the requested phase (or the first phase containing unchecked `- [ ]` items). Do not jump ahead to subsequent phases.
3. **Track Progress:** Immediately update `- [ ]` to `- [x]` in `PLAN.md` as soon as each step is completed and verified.
4. **Stay Within Scope:** Only modify files explicitly mentioned in the active phase unless a direct import or type definition requires a minor update.
5. **Fail Fast & Log Blockers:** Do not loop more than 2 attempts on a failing command or edit. If stuck, revert any broken partial edits, record the exact error output, failing command, and file path under `## Blockers / Error Log` in `PLAN.md`, and stop immediately so the planner agent can revise the plan.
6. **Stop & Report:** Once all items in the current phase are checked off and verified, stop and summarize what changed so the user can review before starting the next phase.
