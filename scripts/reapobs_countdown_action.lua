-- ============================================================
-- ReapOBS – Countdown Action (internal helper)
-- Owns the countdown window and the synchronized start so the
-- start/toggle entry actions can exit immediately and remain
-- re-triggerable while the window is open (review, PR #13).
-- Registered automatically on first use – do not assign a
-- keyboard shortcut to this action.
-- https://github.com/Zesseth/ReapOBS
-- License: GNU GPL v2.0
-- ============================================================

-- Load common functions and configuration
local common = dofile(reaper.GetResourcePath() .. "/Scripts/ReapOBS/reapobs_common.lua")
local Countdown = dofile(reaper.GetResourcePath() .. "/Scripts/ReapOBS/reapobs_countdown.lua")

local log = common.log
local config = common.config

-- ------------------------------------------------------------
-- Clear the coordination flags on every exit path
-- ------------------------------------------------------------
local function finish()
  common.clear_countdown_flags()
end

-- ------------------------------------------------------------
-- Main: pre-checks, then countdown (or immediate start)
-- ------------------------------------------------------------
local function run()
  -- Never stack countdown windows: if another helper instance is
  -- already running, exit immediately.
  if common.countdown_active() then
    log("ReapOBS: Countdown already active – helper instance exiting.")
    return
  end
  common.set_countdown_active(true)
  -- Clear the coordination flags even if REAPER terminates this instance
  -- through its running-script controls (review, PR #13). atexit also
  -- fires on normal exit; clearing the flags is idempotent.
  reaper.atexit(finish)

  -- Capture the initiating project: a project tab switch during the
  -- countdown must not redirect the recording to another project
  -- (review, PR #13). The main chunk runs synchronously, so this is
  -- the project that was active when the user pressed the shortcut.
  local init_project = reaper.EnumProjects(-1, 0)

  -- Guard: obs-cmd binary must exist and be executable
  local cmd_ok, cmd_err = common.check_obs_cmd_exists()
  if not cmd_ok then
    reaper.ShowMessageBox(cmd_err, "ReapOBS: obs-cmd Problem", 0)
    finish()
    return
  end

  if config.AUTO_IMPORT_VIDEO then
    local out_ok, out_err = common.check_obs_output_dir()
    if not out_ok then
      reaper.ShowMessageBox(
        "Auto-import is enabled, but OBS output directory is not accessible:\n\n" ..
        config.OBS_OUTPUT_DIR .. "\n\n" ..
        "Recording was not started. Fix OBS_OUTPUT_DIR or disable AUTO_IMPORT_VIDEO.\n\n" ..
        out_err,
        "ReapOBS: Auto-Import Error",
        0
      )
      finish()
      return
    end
  end

  -- Test OBS connection with 'info' command
  local conn_ok, conn_out = common.obs_cmd("info")
  if not conn_ok then
    if config.REQUIRE_OBS then
      reaper.ShowMessageBox(
        "Could not connect to OBS Studio.\n\n" ..
        "Make sure OBS is running and the WebSocket server is enabled:\n" ..
        "OBS → Tools → WebSocket Server Settings → Enable\n\n" ..
        "WebSocket URL: " .. config.OBS_WEBSOCKET_URL .. "\n\n" ..
        "obs-cmd output:\n" .. conn_out,
        "ReapOBS: OBS Connection Failed",
        0
      )
      finish()
      return
    else
      log("WARNING: OBS connection failed but REQUIRE_OBS is false – continuing anyway.")
    end
  end

  local function on_start()
    return common.start_synchronized_recording{
      sync_toolbar = common.sync_toggle_toolbar,
      project = init_project,
    }
  end

  -- No countdown configured: start immediately (no window, no defer)
  if not config.COUNTDOWN_SECONDS or config.COUNTDOWN_SECONDS <= 0 then
    on_start()
    finish()
    return
  end

  -- Countdown window; the coordination flags are cleared by
  -- on_exit on every close path (ESC, abort request, failed
  -- start, auto-close, loop error).
  Countdown.run{
    seconds = config.COUNTDOWN_SECONDS,
    font_size = config.COUNTDOWN_FONT_SIZE,
    auto_close = config.COUNTDOWN_AUTO_CLOSE,
    log = log,
    on_start = on_start,
    abort_check = common.countdown_abort_requested,
    on_exit = finish,
  }
end

-- Run with pcall so an unexpected error never crashes REAPER and
-- never leaves the coordination flags set
local ok, err = pcall(run)
if not ok then
  finish()
  reaper.ShowConsoleMsg("[ReapOBS] Unexpected error in countdown helper: " .. tostring(err) .. "\n")
end
