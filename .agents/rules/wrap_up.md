---
trigger: always_on
---

# End-of-Day Wrap-Up Protocol (`STATUS.md`)

When the user says **"wrap up"** (or asks to wrap up for the day / end the session), **do not edit application source code**. Instead, produce a clean snapshot in `STATUS.md` so the user can return weeks later and immediately know where development stands.

## Steps
1. **Gather live state:** Run `git status --short`, `git log -n 5 --oneline`, and `git tag --sort=-v:refname | head -n 5`, and read `PLAN.md` (and `ROADMAP.md` only if a milestone item finished).
2. **Overwrite `STATUS.md`** in the project root using the template below (keep it concise, ~15–25 lines, written in plain language for the user—not low-level agent notes).
   - Include a short rolling **Recent History** section (last 3–5 dated 1-line highlights) if helpful; drop older entries once covered in `ROADMAP.md` or git tags.
3. **Sync `ROADMAP.md` (only if needed):** Check off any newly completed/released features that are still unchecked. Do **not** modify `PLAN.md` unless asked.
4. **Reply briefly:** Give a 3-line summary of what changed in `STATUS.md`, flag any uncommitted or unpushed files, and ask if the user wants to commit & push to end with a clean working tree.

## `STATUS.md` Template
```markdown
# Project Status
_Last updated: YYYY-MM-DD · Latest release: vX.Y.Z · Branch: main_

## Where I Left Off
- **Done:** <1–2 bullets summarizing what was completed/shipped>
- **Pending / Untested:** <anything still needing manual testing or follow-up>
- **Uncommitted:** <clean, or list modified/untracked files>

## Next Time I Open This
1. <Most immediate next action>
2. <Second step, or next item from `ROADMAP.md`>

## Recent History
- **YYYY-MM-DD** — <1-line summary>
```

