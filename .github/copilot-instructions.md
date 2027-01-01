# Copilot instructions for ReapOBS

## Build, test, and lint commands

- Install scripts and icon into a local REAPER setup:
  - `chmod +x install.sh`
  - `./install.sh`
- There is no build step (plain Lua ReaScripts).
- There is no configured lint command in this repository (no luacheck/stylua config).
- There is no automated test suite in this repository, so a single-test command is not available.
- Closest manual runtime check from project docs:
  - `obs-cmd --websocket obsws://localhost:4455 recording start`

## High-level architecture

- ReapOBS is a Linux-only REAPER ReaScript integration that controls OBS via `obs-cmd` (obs-websocket v5).
- Core scripts in `scripts/`:
  - `reapobs_toggle_recording.lua`: main daily script; chooses start/stop path from REAPER record state.
  - `reapobs_start_recording.lua`: explicit start path.
  - `reapobs_stop_recording.lua`: explicit stop path.
- Start/stop ordering is intentional and must be preserved:
  - Start: OBS first, then REAPER (`Main_OnCommand(1013, 0)`).
  - Stop: REAPER first (`Main_OnCommand(1016, 0)`), then OBS.
- Auto-import flow (implemented in stop and toggle scripts):
  1. Find latest OBS video file in `OBS_OUTPUT_DIR` (recent-file window).
  2. Convert/remux with ffmpeg into REAPER project directory.
  3. Create/reuse a top-level `Videos` folder track and add a child track.
  4. Import the video at stored record-start position (`ExtState` fallback to latest `REC START` marker).
- `install.sh` is the deployment entrypoint: checks prerequisites, optionally installs `obs-cmd`, copies scripts to `~/.config/REAPER/Scripts/ReapOBS/`, and installs `icons/reapobs_toggle.png`.

## Key conventions

- Linux-only by design. Do not introduce Windows/macOS compatibility code, paths, or commands.
- REAPER Lua scripts do not share imports here; helper logic is intentionally duplicated across scripts. When changing shared behavior (`obs_cmd`, existence checks, marker handling, recording-state checks, auto-import helpers), apply equivalent changes to all relevant scripts.
- Keep the editable settings block at the top of each script between `USER CONFIGURATION` markers.
- Shell calls use `io.popen(...)` with `2>&1`, quoted paths, and exit handling via `file:close()` return tuple (`ok, "exit", exitcode` in Lua 5.3).
- Main execution must stay wrapped in `pcall(...)` so script errors never crash REAPER.
- Toggle script-specific convention: initialize action context early (`reaper.get_action_context()`) and keep toolbar state synced with `SetToggleCommandState`/`RefreshToolbar2`.
- Preserve existing Lua style: 2-space indentation and descriptive names.

## Pull requests — ALWAYS draft

- **Every PR is created as a draft** (`gh pr create --draft ...`). No exceptions.
- **Never mark a PR "Ready for review"** without the owner's explicit, per-PR
  approval. GitHub Copilot code review automatically reviews all non-draft PRs;
  the owner (Zesseth) gates that step personally. Draft PRs are not reviewed
  automatically.
- If asked to open a PR, always open it as draft and tell the owner it is
  waiting for their review. If asked to mark it ready, confirm first:
  "Marking this ready triggers automatic Copilot review — confirm?"
