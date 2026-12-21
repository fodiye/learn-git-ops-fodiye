# Create CLAUDE.md

## Asked
Analyze the repo and create a `CLAUDE.md` for future Claude Code sessions. Follow-ups: state that the repo is for learning GitOps, and require a note file for every finished task.

## Changed
- `CLAUDE.md` (new): repo purpose, task-notes rule, commands, architecture of steps 2–4, gotchas.
- `notes/2026-12-21-create-claude-md.md` (this file).

## GitOps concept
The repo is its own source of truth. Every Argo CD Application points at `main` here, so a change only reaches the cluster once pushed. `CLAUDE.md` records how the steps build on this:
- Step 3: App of Apps root plus an ApplicationSet (files generator).
- Step 4: CI bumps dev, Image Updater feeds staging, a PR promotes prod.

## Verification
Not run. Commands and architecture were taken from the scripts, workflows and READMEs. The single-test path `tests/test_app.py::<test_name>` should be checked against real test names. No Cursor, Copilot, Codex or Gemini configs exist.

## Follow-ups
- Confirm `notes/` location and filename convention.
- Check the hard-coded `repoURL` values still match the fork in use.
