# AGENTS.md — ReapOBS

Guidance for AI agents (Mistral Vibe) working in this repository. Global
rules live in `~/.vibe/AGENTS.md`.

## Project purpose

REAPER and OBS Studio integration on Linux (PipeWire/JACK audio stack).
The host machine is a Fedora audio-production workstation; Debian/Ubuntu
remains supported. Audio determinism is the top priority. Run automated
tests on Fedora and Debian for platform-specific changes, and record the
distributions used for live testing in release notes.

## Central AI memory

All notes, documentation, learnings and logs for this project are stored in
the central memory repository:

```
/mnt/data/Repos/ai-memory/projects/ReapOBS/
```

At session start run `git -C /mnt/data/Repos/ai-memory pull --ff-only`.
After saving notes there, always commit and push ai-memory. Never store
API keys or other secrets in any repository.

## Pull requests — ALWAYS draft

- **Every PR is created as a draft** (`gh pr create --draft ...`). No exceptions.
- **Never mark a PR "Ready for review"** without the owner's explicit, per-PR
  approval. GitHub Copilot automatically reviews all non-draft PRs; the owner
  gates that step personally. Draft PRs are not touched by Copilot review.
- If asked to open a PR, always open it as draft and tell the owner it is
  waiting for their review. If asked to mark it ready, confirm first:
  "Marking this ready triggers automatic Copilot review — confirm?"

### Ready-PR push discipline (Review new pushes is enabled)

Every push to a **ready** PR triggers a NEW Copilot review and consumes AI
credits (repo rulesets have `review_on_push=true`). Follow this workflow:

1. **Feature branches and draft PRs:** push freely in small increments — no
   review is triggered (`review_draft_pull_requests=false`).
2. **Ready PRs (in review):** WAIT for the Copilot review to finish, collect
   ALL fixes, and push them as ONE combined batch. Never push fix-by-fix to
   a ready PR.
3. **If small incremental changes are unavoidable on a ready PR:** ask the
   owner to convert the PR back to draft for the work period — pushes in
   draft trigger no review. Note: the draft-to-ready transition itself
   triggers a new review, so the round-trip costs one review; use judiciously.
