---
name: execute
description: Execute the next unchecked phase in PLAN.md step by step, verify each check, update checkboxes, and stop for review.
---

# Execute `PLAN.md`

Execute the active phase in `PLAN.md` following `.clinerules/plan-executor.md`:

1. Read `PLAN.md` and find the **first phase** that still has unchecked `- [ ]` items.
2. Read every target file listed in that phase before editing anything.
3. Implement only the steps in that active phase (stay within scope).
4. Run every `- [ ] **Verify:**` command listed for that phase and confirm it passes.
5. Immediately update completed items from `- [ ]` to `- [x]` in `PLAN.md`.
6. If blocked after 2 attempts, revert broken partial edits, log the exact failing command and error under `## Blockers / Error Log` in `PLAN.md`, and stop.
7. When the phase is complete and verified, summarize what changed and stop so the user can review before running `/execute` again for the next phase.

