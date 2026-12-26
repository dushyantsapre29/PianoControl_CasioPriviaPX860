---
trigger: always_on
---

# Implementation Planning Protocol (`PLAN.md`)

When asked to plan a feature, refactor, or bug fix, **do not edit application source code directly**. Instead, create or update `PLAN.md` in the project root as an execution blueprint for a local coding agent.

## Rules for `PLAN.md`
1. **Prune Completed Unrelated Plans:** When starting a new, different plan, remove old already-implemented plans (`- [x]`) that are not relevant to the new plan so `PLAN.md` stays concise. Within the *same* in-progress plan, preserve its completed tasks (`- [x]`) and update only pending sections or append new phases.
2. **Self-Contained & Concise:** Keep explanations brief so a local model with a limited context window can read the file cleanly.
3. **Explicit File Paths & Verification:** Every task must specify the exact file path(s) to touch and a concrete verification step (e.g., a test command or build check).
4. **Phased Checklists:** Break work into small, sequential phases using standard Markdown checkboxes (`- [ ]`).

## Required Template
```markdown
# Implementation Plan

## Goal
<1–2 sentences describing the objective>

## Phase 1: <Phase Name>
- [ ] **Target:** `path/to/file.ext` — <Exact change to make>
- [ ] **Verify:** Run `<command>` and confirm `<expected outcome>`

## Phase 2: <Phase Name>
- [ ] **Target:** `path/to/another_file.ext` — <Exact change to make>
```
