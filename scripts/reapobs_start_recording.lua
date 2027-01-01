-- ============================================================
-- ReapOBS – Start Recording
-- Starts both REAPER and OBS Studio recording simultaneously
-- https://github.com/Zesseth/ReapOBS
-- License: GNU GPL v2.0
-- ============================================================

-- Load common functions and configuration
local common = dofile(reaper.GetResourcePath() .. "/Scripts/ReapOBS/reapobs_common.lua")

local log = common.log
local is_reaper_recording = common.is_reaper_recording

-- =================== USER CONFIGURATION ====================
-- Configuration is now centralized in reapobs_config.lua
-- You can override specific settings here if needed
-- =================== END CONFIGURATION =====================

-- ------------------------------------------------------------
-- Main: start synchronized recording
-- ------------------------------------------------------------
local function start_recording()
  log("ReapOBS: Starting synchronized recording...")

  -- Guard: don't start if already recording
  if is_reaper_recording() then
    log("WARNING: REAPER is already recording. Nothing to do.")
    return
  end

  -- Guard: don't stack a second countdown window
  if common.countdown_active() then
    log("ReapOBS: Countdown already running – ignoring start request.")
    return
  end

  -- The pre-checks, countdown window and the actual start live in
  -- a separate helper action so this entry action exits immediately
  -- and stays re-triggerable while the window is open (review, PR #13).
  local ok, err = common.launch_countdown_action()
  if not ok then
    reaper.ShowMessageBox(err, "ReapOBS: Countdown Error", 0)
  end
end

-- Run with pcall so an unexpected error never crashes REAPER
local ok, err = pcall(start_recording)
if not ok then
  reaper.ShowConsoleMsg("[ReapOBS] Unexpected error: " .. tostring(err) .. "\n")
end
