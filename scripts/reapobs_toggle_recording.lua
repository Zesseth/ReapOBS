-- ============================================================
-- ReapOBS – Toggle Recording
-- Toggles both REAPER and OBS Studio recording based on current state
-- https://github.com/Zesseth/ReapOBS
-- License: GNU GPL v2.0
-- ============================================================

-- Load common functions and configuration
local common = dofile(reaper.GetResourcePath() .. "/Scripts/ReapOBS/reapobs_common.lua")

-- Extract commonly used functions for cleaner code
local log = common.log
local obs_cmd = common.obs_cmd
local is_reaper_recording = common.is_reaper_recording
local check_obs_cmd_exists = common.check_obs_cmd_exists
local add_marker_at = common.add_marker_at
local config = common.config
local auto_import_latest_video = common.auto_import_latest_video

-- get_action_context() must be called before any other REAPER API calls
local _, _, SECTION_ID, CMD_ID = reaper.get_action_context()

-- Remember this action's context so the countdown helper action can
-- sync the toolbar toggle state when recording starts or aborts there
common.remember_toggle_action_context(SECTION_ID, CMD_ID)

-- =================== USER CONFIGURATION ====================
-- Configuration is now centralized in reapobs_config.lua
-- You can override specific settings here if needed
-- =================== END CONFIGURATION =====================

-- ------------------------------------------------------------
-- Helper: update toolbar toggle state
-- ------------------------------------------------------------
local function update_toggle_state(state)
  reaper.SetToggleCommandState(SECTION_ID, CMD_ID, state)
  reaper.RefreshToolbar2(SECTION_ID, CMD_ID)
end

-- ------------------------------------------------------------
-- Stop logic
-- ------------------------------------------------------------
local function stop_recording()
  if not is_reaper_recording() then
    log("Not currently recording, nothing to stop.")
    return
  end

  log("ReapOBS: Stopping synchronized recording...")

  -- Capture the stop position before stopping, because
  -- GetPlayPosition() returns 0 once the transport is no longer recording
  local stop_pos = reaper.GetPlayPosition()

  -- Stop REAPER recording first (use constant from config)
  reaper.Main_OnCommand(config.REAPER_ACTION_STOP, 0)

  if config.ADD_MARKER_ON_STOP then
    add_marker_at(config.STOP_MARKER_PREFIX, stop_pos)
  end

  -- Stop OBS recording – alert the user if this fails
  local cmd_ok, cmd_err = check_obs_cmd_exists()
  if not cmd_ok then
    log("WARNING: " .. (cmd_err or "obs-cmd not available"))
    reaper.ShowMessageBox(
      "REAPER recording was stopped, but obs-cmd is not available.\n" ..
      "OBS Studio may still be recording.\n\n" ..
      cmd_err .. "\n\nPlease check OBS Studio manually.",
      "ReapOBS: OBS Stop Warning",
      0
    )
  else
    local obs_ok, obs_out = obs_cmd("recording stop")
    if not obs_ok then
      log("WARNING: Failed to stop OBS recording. Output: " .. obs_out)
      reaper.ShowMessageBox(
        "REAPER recording was stopped, but OBS may still be recording.\n\n" ..
        "Please check OBS Studio manually.\n\n" ..
        "obs-cmd output:\n" .. obs_out,
        "ReapOBS: OBS Stop Warning",
        0
      )
    end
  end

  -- Auto-import the latest video if enabled
  if config.AUTO_IMPORT_VIDEO then
    local import_ok, import_err = auto_import_latest_video()
    if not import_ok then
      log("WARNING: Auto-import failed: " .. (import_err or "Unknown error"))
      reaper.ShowMessageBox(
        "Recording stopped successfully, but auto-import failed:\n\n" ..
        (import_err or "Unknown error"),
        "ReapOBS: Auto-Import Warning",
        0
      )
    end
  end

  update_toggle_state(0)
  log("ReapOBS: Recording stopped successfully.")
end

-- ------------------------------------------------------------
-- Main: toggle based on current recording state
-- ------------------------------------------------------------
local function toggle_recording()
  if is_reaper_recording() then
    -- Close the countdown/REC window first if it is still open
    common.request_countdown_abort()
    stop_recording()
  elseif common.countdown_active() then
    -- Re-press during the countdown cancels the pending start.
    -- This reaches the toggle logic because the entry action exited
    -- right after launching the helper action (review, PR #13).
    common.request_countdown_abort()
    log("ReapOBS: Countdown cancelled by user.")
    update_toggle_state(0)
  else
    log("ReapOBS: Starting synchronized recording...")

    -- The pre-checks, countdown window and the actual start live in
    -- a separate helper action so this entry action exits immediately
    -- and stays re-triggerable while the window is open (review, PR #13).
    local ok, err = common.launch_countdown_action()
    if not ok then
      reaper.ShowMessageBox(err, "ReapOBS: Countdown Error", 0)
    end
  end
end

-- Initialize toggle state to match current recording state
update_toggle_state(is_reaper_recording() and 1 or 0)

-- Run with pcall so an unexpected error never crashes REAPER
local ok, err = pcall(toggle_recording)
if not ok then
  reaper.ShowConsoleMsg("[ReapOBS] Unexpected error: " .. tostring(err) .. "\n")
end
