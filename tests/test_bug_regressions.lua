-- ============================================================
-- ReapOBS – Bug Regression Tests
-- Regression tests for GitHub issues #10 and #11, plus a
-- smoke test of the full start/stop/auto-import chain using
-- the mock REAPER API and stub binaries.
-- Run standalone: lua5.4 tests/test_bug_regressions.lua (or lua5.3)
-- License: GNU GPL v2.0
-- ============================================================

local tests_dir = debug.getinfo(1, "S").source:sub(2):match("(.*/)") or "./"
package.path = package.path .. ";" .. tests_dir .. "?.lua"

local MockReaper = require("mock_reaper")

local script_dir = tests_dir .. "../scripts/"
local repo_root = tests_dir .. ".."

-- ------------------------------------------------------------
-- Test harness
-- ------------------------------------------------------------
local passed, failed = 0, 0
local function run_test(name, fn)
  local ok, err = pcall(fn)
  if ok then
    passed = passed + 1
    print("  PASS: " .. name)
  else
    failed = failed + 1
    print("  FAIL: " .. name)
    print("    Error: " .. tostring(err))
  end
end

-- ------------------------------------------------------------
-- Helpers: set up sandboxed script environment
-- ------------------------------------------------------------
local function make_stub_bin(dir, name, script)
  os.execute("mkdir -p '" .. dir .. "'")
  local path = dir .. "/" .. name
  local f = assert(io.open(path, "w"))
  f:write(script)
  f:close()
  os.execute("chmod +x '" .. path .. "'")
  return path
end

local function make_sandbox()
  local base = "/tmp/reapobs-tests-" .. tostring(math.floor(os.clock() * 1000000))
  os.execute("mkdir -p '" .. base .. "/Scripts/ReapOBS'")
  os.execute("mkdir -p '" .. base .. "/VideoRecording'")
  os.execute("cp '" .. repo_root .. "/scripts/'*.lua '" .. base .. "/Scripts/ReapOBS/'")
  -- Patch config to point at the sandbox
  local cfg_path = base .. "/Scripts/ReapOBS/reapobs_config.lua"
  local f = assert(io.open(cfg_path, "r"))
  local cfg = f:read("*a")
  f:close()
  cfg = cfg:gsub('OBS_CMD_PATH = "[^"]*"', 'OBS_CMD_PATH = "' .. base .. '/bin/obs-cmd"')
  cfg = cfg:gsub('FFMPEG_PATH = "[^"]*"', 'FFMPEG_PATH = "' .. base .. '/bin/ffmpeg"')
  cfg = cfg:gsub('OBS_OUTPUT_DIR = "[^"]*"', 'OBS_OUTPUT_DIR = "' .. base .. '/VideoRecording"')
  cfg = cfg:gsub('DEBUG = false', 'DEBUG = true')
  -- Tests that assert immediate start run with the countdown disabled
  cfg = cfg:gsub('COUNTDOWN_SECONDS = 5', 'COUNTDOWN_SECONDS = 0')
  local f2 = assert(io.open(cfg_path, "w"))
  f2:write(cfg)
  f2:close()
  return base
end

local function load_script(base, mock, name)
  -- REAPER exposes the API as a real global; do the same for the mock
  reaper = mock:api()
  local chunk = assert(loadfile(base .. "/Scripts/ReapOBS/" .. name))
  chunk()
end

-- Mock with the ReaScript launch path enabled: actions launched via
-- Main_OnCommand (e.g. the countdown helper action) run synchronously,
-- like REAPER runs a script's main chunk.
local function make_mock(base)
  local mock = MockReaper.new{resource_path = base}
  mock.script_runner = function(path)
    load_script(base, mock, path:match("([^/]+)$"))
  end
  return mock
end

-- ------------------------------------------------------------
-- Issue #10: REC STOP marker must land at the real stop position
-- ------------------------------------------------------------
local function test_stop_marker_position()
  local base = make_sandbox()
  make_stub_bin(base .. "/bin", "obs-cmd", "#!/bin/sh\nexit 0\n")
  make_stub_bin(base .. "/bin", "ffmpeg",
    "#!/bin/sh\nfor a in \"$@\"; do case \"$a\" in /tmp/*) echo stub > \"$a\";; esac; done\nexit 0\n")

  local mock = make_mock(base)
  -- Simulate: recording in progress, playhead at 42.0
  mock.playstate = 5
  mock.playpos = 42.0

  load_script(base, mock, "reapobs_stop_recording.lua")

  local stop_markers = {}
  for _, m in ipairs(mock.markers) do
    if m.name and m.name:sub(1, #"REC STOP") == "REC STOP" then
      stop_markers[#stop_markers + 1] = m
    end
  end
  assert(#stop_markers == 1, "expected exactly one REC STOP marker, got " .. #stop_markers)
  assert(stop_markers[1].pos == 42.0,
    "REC STOP marker should be at 42.0 (real stop position), got " .. tostring(stop_markers[1].pos))
end

-- ------------------------------------------------------------
-- Issue #11: no raw control characters in any text file
-- ------------------------------------------------------------
local function test_no_control_chars()
  local files = {
    "scripts/reapobs_common.lua",
    "scripts/reapobs_config.lua",
    "scripts/reapobs_start_recording.lua",
    "scripts/reapobs_stop_recording.lua",
    "scripts/reapobs_toggle_recording.lua",
    "scripts/reapobs_countdown.lua",
    "scripts/reapobs_countdown_action.lua",
    "install.sh",
    "README.md",
  }
  for _, rel in ipairs(files) do
    local path = repo_root .. "/" .. rel
    local f = io.open(path, "rb")
    assert(f, "missing file: " .. path)
    local data = f:read("*a")
    f:close()
    -- Allow tab, LF, CR; reject other C0 control characters
    local bad = {}
    for i = 1, #data do
      local b = data:byte(i)
      if b < 32 and b ~= 9 and b ~= 10 and b ~= 13 then
        bad[#bad + 1] = string.format("%s: byte 0x%02X", rel, b)
      end
    end
    assert(#bad == 0, "control characters remain in: " .. table.concat(bad, ", "))
  end
end

-- ------------------------------------------------------------
-- Smoke: full start → stop → auto-import chain with stubs
-- ------------------------------------------------------------
local function test_full_chain_smoke()
  local base = make_sandbox()
  make_stub_bin(base .. "/bin", "obs-cmd", "#!/bin/sh\nexit 0\n")
  make_stub_bin(base .. "/bin", "ffmpeg",
    "#!/bin/sh\nfor a in \"$@\"; do case \"$a\" in /tmp/*) echo stub > \"$a\";; esac; done\nexit 0\n")

  -- A "recent" recording file, modified 2 minutes ago
  local video = base .. "/VideoRecording/take-01.mp4"
  local f = assert(io.open(video, "w"))
  f:write("fake video data")
  f:close()
  os.execute("touch -d '2 minutes ago' '" .. video .. "'")

  -- START: not recording initially
  local mock = make_mock(base)
  mock.editcur = 30.0
  load_script(base, mock, "reapobs_toggle_recording.lua")
  assert(mock.playstate == 5, "REAPER should be recording after start")
  assert(#mock.commands > 0 and mock.commands[#mock.commands] == 1013,
    "record command 1013 should have been issued")

  -- Simulate some recording time passing
  mock.playpos = 72.0

  -- STOP
  load_script(base, mock, "reapobs_toggle_recording.lua")
  assert(mock.playstate == 1, "REAPER transport should be stopped after stop")

  -- Auto-import: "Videos" folder with a child track must exist and contain the item
  local videos_track_idx = nil
  for i, t in ipairs(mock.tracks) do
    if t.name == "Videos" then videos_track_idx = i end
  end
  assert(videos_track_idx, "Videos bus track should have been created")
  local child = mock.tracks[videos_track_idx + 1]
  assert(child, "a child track under Videos should exist")
  assert(#child.items == 1, "child track should contain the imported video item")
  assert(child.items[1].path == video,
    "imported item should be the latest video, got: " .. tostring(child.items[1].path))
end

-- ------------------------------------------------------------
-- Toggle state: toolbar toggle must follow the recording state
-- ------------------------------------------------------------
local function test_toggle_state_tracking()
  local base = make_sandbox()
  make_stub_bin(base .. "/bin", "obs-cmd", "#!/bin/sh\nexit 0\n")

  make_stub_bin(base .. "/bin", "ffmpeg", "#!/bin/sh\nexit 0\n")

  local mock = make_mock(base)
  load_script(base, mock, "reapobs_toggle_recording.lua")
  assert(mock.toggle_state == 1, "toggle state should be 1 while recording")

  mock.playpos = 10.0
  load_script(base, mock, "reapobs_toggle_recording.lua")
  assert(mock.toggle_state == 0, "toggle state should be 0 after stopping")
end

-- ------------------------------------------------------------
-- Start guard: if OBS connection fails and REQUIRE_OBS, no recording
-- ------------------------------------------------------------
local function test_start_guard_obs_required()
  local base = make_sandbox()
  -- obs-cmd stub that always fails (simulates OBS not running)
  make_stub_bin(base .. "/bin", "obs-cmd", "#!/bin/sh\necho 'WebSocket connection failed' >&2\nexit 1\n")
  make_stub_bin(base .. "/bin", "ffmpeg", "#!/bin/sh\nexit 0\n")

  local mock = make_mock(base)
  load_script(base, mock, "reapobs_toggle_recording.lua")
  assert(mock.playstate ~= 5, "recording must not start when OBS is required and unreachable")
  assert(#mock.msgbox_log > 0, "a dialog should inform the user about the failure")
end

-- ------------------------------------------------------------
-- Issue #3: configurable countdown before recording starts
-- ------------------------------------------------------------
local function make_countdown_sandbox()
  local base = make_sandbox()
  make_stub_bin(base .. "/bin", "obs-cmd", "#!/bin/sh\nexit 0\n")
  make_stub_bin(base .. "/bin", "ffmpeg", "#!/bin/sh\nexit 0\n")
  -- COUNTDOWN_SECONDS = 0: current behavior, start immediately
  local cfg_path = base .. "/Scripts/ReapOBS/reapobs_config.lua"
  local f = assert(io.open(cfg_path, "r"))
  local cfg = f:read("*a")
  f:close()
  cfg = cfg:gsub("COUNTDOWN_SECONDS = 5", "COUNTDOWN_SECONDS = 0")
  local f2 = assert(io.open(cfg_path, "w"))
  f2:write(cfg)
  f2:close()
  return base
end

local function test_countdown_zero_starts_immediately()
  local base = make_countdown_sandbox()
  local mock = make_mock(base)
  mock.gfx_keys = {}
  -- Replace global gfx with the mock so the countdown module uses it
  gfx = mock:gfx_api()
  load_script(base, mock, "reapobs_start_recording.lua")
  assert(mock.playstate == 5, "COUNTDOWN_SECONDS = 0 must start recording immediately")
  assert(#mock.defer_queue == 0, "no deferred loop should be queued")
end

local function make_countdown_sandbox_5()
  local base = make_countdown_sandbox()
  local cfg_path = base .. "/Scripts/ReapOBS/reapobs_config.lua"
  local f = assert(io.open(cfg_path, "r"))
  local cfg = f:read("*a")
  f:close()
  cfg = cfg:gsub("COUNTDOWN_SECONDS = 0", "COUNTDOWN_SECONDS = 5")
  local f2 = assert(io.open(cfg_path, "w"))
  f2:write(cfg)
  f2:close()
  return base
end

local function test_countdown_starts_after_delay()
  local base = make_countdown_sandbox_5()
  local mock = make_mock(base)
  gfx = mock:gfx_api()
  load_script(base, mock, "reapobs_start_recording.lua")
  assert(mock.playstate ~= 5, "recording must not start before the countdown finishes")
  assert(mock.gfx_state and mock.gfx_state.open == true, "countdown window should be open")
  -- Countdown not finished yet: numbers drawn, no recording
  mock:run_deferred(5)
  assert(mock.playstate ~= 5, "recording must not start mid-countdown")
  -- Countdown finished: recording starts and REC is shown
  mock:advance(6)
  mock:run_deferred(20)
  assert(mock.playstate == 5, "recording must start after the countdown finishes")
  local drew_rec = false
  for _, s in ipairs(mock.gfx_drawn) do
    if s:find("REC") then drew_rec = true end
  end
  assert(drew_rec, "REC indicator must be drawn when recording starts")
  -- Auto-close after COUNTDOWN_AUTO_CLOSE seconds
  mock:advance(3)
  mock:run_deferred(10)
  assert(mock.gfx_quit, "countdown window must auto-close after recording starts")
end

local function test_countdown_esc_aborts()
  local base = make_countdown_sandbox_5()
  local mock = make_mock(base)
  gfx = mock:gfx_api()
  load_script(base, mock, "reapobs_start_recording.lua")
  assert(mock.playstate ~= 5, "recording must not start before the countdown finishes")
  -- Press ESC during the countdown
  mock.gfx_keys = {27}
  mock:run_deferred(3)
  assert(mock.playstate ~= 5, "ESC must abort without starting recording")
  assert(mock.gfx_quit, "countdown window must close on ESC")
end

-- ------------------------------------------------------------
-- PR #13 review: gfx.setfont argument order (index, fontface, size)
-- ------------------------------------------------------------
local function test_countdown_setfont_signature()
  local base = make_countdown_sandbox_5()
  local mock = make_mock(base)
  gfx = mock:gfx_api()
  load_script(base, mock, "reapobs_start_recording.lua")
  assert(mock.gfx_state and mock.gfx_state.open, "countdown window should open")
  assert(mock.gfx_font_face == "Arial",
    "setfont must receive the font face as 2nd arg, got: " .. tostring(mock.gfx_font_face))
  assert(type(mock.gfx_font_size) == "number" and mock.gfx_font_size >= 8,
    "setfont must receive a numeric size as 3rd arg, got: " .. tostring(mock.gfx_font_size))
end

-- ------------------------------------------------------------
-- PR #13 review: gfx.update() must present each drawn frame
-- ------------------------------------------------------------
local function test_countdown_presents_frames()
  local base = make_countdown_sandbox_5()
  local mock = make_mock(base)
  gfx = mock:gfx_api()
  load_script(base, mock, "reapobs_start_recording.lua")
  mock:run_deferred(3)
  assert((mock.gfx_updates or 0) > 0, "gfx.update() must be called to present drawn frames")
end

-- ------------------------------------------------------------
-- PR #13 review: REC only when recording actually started
-- ------------------------------------------------------------
local function test_rec_only_on_success()
  local mock = MockReaper.new{}
  local Countdown = dofile(script_dir .. "reapobs_countdown.lua")
  Countdown.run{
    seconds = 1,
    auto_close = 2,
    reaper = mock:api(),
    gfx = mock:gfx_api(),
    on_start = function() return false end,  -- recording failed to start
  }
  mock:advance(2)
  mock:run_deferred(10)
  assert(mock.gfx_quit, "window must close when the start fails")
  for _, s in ipairs(mock.gfx_drawn) do
    assert(not s:find("REC"), "REC must not be drawn when recording did not start")
  end
end

-- ------------------------------------------------------------
-- PR #13 review: REC display duration starts after on_start returns
-- ------------------------------------------------------------
local function test_rec_timer_starts_after_callback()
  local mock = MockReaper.new{}
  local Countdown = dofile(script_dir .. "reapobs_countdown.lua")
  Countdown.run{
    seconds = 1,
    auto_close = 2,
    reaper = mock:api(),
    gfx = mock:gfx_api(),
    on_start = function()
      mock:advance(5)  -- simulate a slow obs-cmd start (5 s)
      return true
    end,
  }
  -- Countdown reaches zero on the next deferred iteration
  mock:advance(1)
  mock:run_deferred(1)
  -- The 5 s callback time must NOT count against the 2 s auto_close
  mock:advance(1)
  mock:run_deferred(3)
  assert(not mock.gfx_quit, "REC must still be visible 1 s after a slow start (auto_close=2)")
  mock:advance(2)
  mock:run_deferred(3)
  assert(mock.gfx_quit, "REC window must close auto_close seconds after the actual start")
end

-- ------------------------------------------------------------
-- PR #13 review: stale recording-state guard when the countdown ends
-- ------------------------------------------------------------
local function test_stale_state_recheck_on_countdown_end()
  local base = make_countdown_sandbox_5()
  local mock = make_mock(base)
  gfx = mock:gfx_api()
  load_script(base, mock, "reapobs_start_recording.lua")
  assert(mock.playstate ~= 5, "countdown pending, not recording yet")
  -- User starts recording via REAPER's own controls during the countdown
  mock.playstate = 5
  mock:advance(6)
  mock:run_deferred(20)
  local issued_record = false
  for _, cmd in ipairs(mock.commands) do
    if cmd == 1013 then issued_record = true end
  end
  assert(not issued_record,
    "record command must not be issued when REAPER is already recording (would toggle it OFF)")
  assert(mock.gfx_quit, "countdown window must close when the start is aborted")
end

-- ------------------------------------------------------------
-- PR #13 review: toggle recheck syncs the toolbar on abort
-- ------------------------------------------------------------
local function test_toggle_recheck_syncs_toolbar()
  local base = make_countdown_sandbox_5()
  local mock = make_mock(base)
  gfx = mock:gfx_api()
  load_script(base, mock, "reapobs_toggle_recording.lua")
  assert(mock.toggle_state == 0, "toggle starts inactive")
  -- Recording starts elsewhere while this toggle's countdown is pending
  mock.playstate = 5
  mock:advance(6)
  mock:run_deferred(20)
  local issued_record = false
  for _, cmd in ipairs(mock.commands) do
    if cmd == 1013 then issued_record = true end
  end
  assert(not issued_record, "toggle must not issue the record command when already recording")
  assert(mock.toggle_state == 1, "toolbar must sync to the actual recording state")
end

-- ------------------------------------------------------------
-- PR #13 review: entry actions launch the countdown helper action
-- ------------------------------------------------------------
local function test_entry_launches_helper_action()
  local base = make_countdown_sandbox_5()
  local mock = make_mock(base)
  gfx = mock:gfx_api()
  load_script(base, mock, "reapobs_start_recording.lua")
  local helper_path = nil
  for path, _ in pairs(mock.script_ids) do
    if path:match("reapobs_countdown_action%.lua$") then helper_path = path end
  end
  assert(helper_path, "entry script must register the countdown helper action")
  local launched = false
  for _, cmd in ipairs(mock.commands) do
    if mock.script_paths[cmd] == helper_path then launched = true end
  end
  assert(launched, "entry script must launch the helper via Main_OnCommand")
  assert(mock.gfx_state and mock.gfx_state.open, "helper must open the countdown window")
end

-- ------------------------------------------------------------
-- PR #13 review: helper never stacks a second countdown window
-- ------------------------------------------------------------
local function test_helper_double_launch_guard()
  local base = make_countdown_sandbox_5()
  local mock = make_mock(base)
  gfx = mock:gfx_api()
  load_script(base, mock, "reapobs_start_recording.lua")
  assert(mock.gfx_init_count == 1, "first launch opens exactly one window")
  -- Simulate a second helper instance while the first is still running
  load_script(base, mock, "reapobs_countdown_action.lua")
  assert(mock.gfx_init_count == 1, "second helper instance must exit without opening a window")
end

-- ------------------------------------------------------------
-- PR #13 review: toggle re-press during the REC display stops
-- recording (previously hit REAPER's already-running prompt)
-- ------------------------------------------------------------
local function test_toggle_repress_during_rec_display_stops()
  local base = make_countdown_sandbox_5()
  local mock = make_mock(base)
  gfx = mock:gfx_api()
  load_script(base, mock, "reapobs_toggle_recording.lua")
  assert(mock.gfx_state and mock.gfx_state.open, "countdown window should be open")
  assert(mock.playstate ~= 5, "not recording during the countdown")
  -- Countdown finishes: recording starts and the REC indicator shows
  mock:advance(6)
  mock:run_deferred(20)
  assert(mock.playstate == 5, "recording should have started")
  -- Re-press the toggle shortcut while the REC indicator is still open.
  -- This reaches the toggle logic only because the entry action exited
  -- right after launching the helper action.
  load_script(base, mock, "reapobs_toggle_recording.lua")
  assert(mock.playstate == 1, "re-press during REC display must stop recording")
  local issued_stop = false
  for _, cmd in ipairs(mock.commands) do
    if cmd == 1016 then issued_stop = true end
  end
  assert(issued_stop, "stop command 1016 must be issued")
  -- The abort request closes the REC window on the next frame
  mock:run_deferred(5)
  assert(mock.gfx_quit, "REC window must close after the stop")
  local flags = mock.ext_state["ReapOBS"] or {}
  assert(flags.countdown_active == "", "countdown_active flag must be cleared")
  assert(flags.countdown_abort == "", "countdown_abort flag must be cleared")
end

-- ------------------------------------------------------------
-- PR #13 review: toggle re-press during the countdown cancels
-- the pending start instead of stacking a second window
-- ------------------------------------------------------------
local function test_toggle_repress_during_countdown_cancels()
  local base = make_countdown_sandbox_5()
  local mock = make_mock(base)
  gfx = mock:gfx_api()
  load_script(base, mock, "reapobs_toggle_recording.lua")
  assert(mock.gfx_state and mock.gfx_state.open, "countdown window should be open")
  -- Re-press during the countdown: cancel, no second window
  load_script(base, mock, "reapobs_toggle_recording.lua")
  assert(mock.gfx_init_count == 1, "re-press must not open a second countdown window")
  mock:advance(6)
  mock:run_deferred(20)
  assert(mock.playstate ~= 5, "cancelled countdown must never start recording")
  local issued_record = false
  for _, cmd in ipairs(mock.commands) do
    if cmd == 1013 then issued_record = true end
  end
  assert(not issued_record, "record command must not be issued after a cancel")
  assert(mock.gfx_quit, "window must close after the cancel")
end

-- ------------------------------------------------------------
-- PR #13 review: a project tab switch during the countdown must
-- abort the start instead of recording the newly active project
-- ------------------------------------------------------------
local function test_project_switch_during_countdown_aborts()
  local base = make_countdown_sandbox_5()
  local mock = make_mock(base)
  gfx = mock:gfx_api()
  load_script(base, mock, "reapobs_toggle_recording.lua")
  assert(mock.gfx_state and mock.gfx_state.open, "countdown window should be open")
  -- User switches to another project tab during the countdown
  mock.current_project = "project-1"
  mock:advance(6)
  mock:run_deferred(20)
  assert(mock.playstate ~= 5, "recording must not start in the newly active project")
  local issued_record = false
  for _, cmd in ipairs(mock.commands) do
    if cmd == 1013 then issued_record = true end
  end
  assert(not issued_record, "record command must not be issued after a project switch")
  assert(mock.gfx_quit, "countdown window must close when the project changed")
  assert(mock.toggle_state == 0, "toolbar must sync to the current (non-recording) state")
  local flags = mock.ext_state["ReapOBS"] or {}
  assert(flags.countdown_active == "", "countdown_active flag must be cleared")
end

-- ------------------------------------------------------------
-- PR #13 review: if REAPER does not enter recording, the start
-- must fail (no marker, no REC, toolbar off) and OBS is rolled
-- back only when this attempt started it
-- ------------------------------------------------------------
local function test_record_declined_aborts_and_rolls_back_obs()
  local base = make_countdown_sandbox_5()
  -- obs-cmd stub that logs its arguments so the rollback can be asserted
  make_stub_bin(base .. "/bin", "obs-cmd",
    "#!/bin/sh\necho \"$@\" >> '" .. base .. "/obs-cmd.log'\nexit 0\n")
  local mock = make_mock(base)
  mock.decline_record = true  -- REAPER declines the record action
  gfx = mock:gfx_api()
  load_script(base, mock, "reapobs_toggle_recording.lua")
  mock:advance(6)
  mock:run_deferred(20)
  assert(mock.playstate ~= 5, "recording must not be reported as started")
  local issued_record = false
  for _, cmd in ipairs(mock.commands) do
    if cmd == 1013 then issued_record = true end
  end
  assert(issued_record, "the record command should have been attempted")
  for _, m in ipairs(mock.markers) do
    assert(not (m.name and m.name:sub(1, #"REC START") == "REC START"),
      "no REC START marker may be added when REAPER did not enter recording")
  end
  assert(mock.toggle_state == 0, "toolbar must not light up when recording did not start")
  assert(mock.gfx_quit, "countdown window must close when the start fails")
  local log_file = assert(io.open(base .. "/obs-cmd.log", "r"))
  local log_content = log_file:read("*a")
  log_file:close()
  assert(log_content:find("recording start", 1, true), "OBS start should have been attempted")
  assert(log_content:find("recording stop", 1, true),
    "OBS must be rolled back when this attempt started it")
end

-- ------------------------------------------------------------
-- PR #13 review: terminating the helper instance must clear the
-- coordination flags (reaper.atexit) so new starts keep working
-- ------------------------------------------------------------
local function test_helper_termination_clears_flags()
  local base = make_countdown_sandbox_5()
  local mock = make_mock(base)
  gfx = mock:gfx_api()
  load_script(base, mock, "reapobs_toggle_recording.lua")
  assert(mock.gfx_state and mock.gfx_state.open, "countdown window should be open")
  local flags = mock.ext_state["ReapOBS"] or {}
  assert(flags.countdown_active == "1", "countdown_active must be set while the window is open")
  -- Simulate REAPER terminating the helper via its running-script controls
  mock:run_atexit()
  flags = mock.ext_state["ReapOBS"] or {}
  assert(flags.countdown_active == "", "atexit must clear countdown_active on termination")
  assert(flags.countdown_abort == "", "atexit must clear countdown_abort on termination")
  -- A new countdown must be launchable afterwards
  load_script(base, mock, "reapobs_start_recording.lua")
  assert(mock.gfx_init_count == 2, "a new countdown must be launchable after termination")
end

print("============================================================")
print("ReapOBS bug regression tests")
print("============================================================")
run_test("Issue #10: REC STOP marker at real stop position", test_stop_marker_position)
run_test("Issue #11: no raw control characters in files", test_no_control_chars)
run_test("Full chain smoke: start → stop → auto-import", test_full_chain_smoke)
run_test("Toolbar toggle state follows recording state", test_toggle_state_tracking)
run_test("Start guard: OBS required, no recording on failure", test_start_guard_obs_required)
run_test("Issue #3: COUNTDOWN_SECONDS = 0 starts immediately", test_countdown_zero_starts_immediately)
run_test("Issue #3: countdown starts recording after delay, shows REC, auto-closes", test_countdown_starts_after_delay)
run_test("Issue #3: ESC aborts countdown without recording", test_countdown_esc_aborts)
run_test("PR #13: setfont argument order (index, fontface, size)", test_countdown_setfont_signature)
run_test("PR #13: gfx.update() presents each drawn frame", test_countdown_presents_frames)
run_test("PR #13: REC only when recording actually started", test_rec_only_on_success)
run_test("PR #13: REC timer starts after the start callback", test_rec_timer_starts_after_callback)
run_test("PR #13: stale recording-state recheck when countdown ends", test_stale_state_recheck_on_countdown_end)
run_test("PR #13: toggle recheck syncs toolbar on abort", test_toggle_recheck_syncs_toolbar)
run_test("PR #13: entry actions launch the countdown helper action", test_entry_launches_helper_action)
run_test("PR #13: helper never stacks a second countdown window", test_helper_double_launch_guard)
run_test("PR #13: toggle re-press during REC display stops recording", test_toggle_repress_during_rec_display_stops)
run_test("PR #13: toggle re-press during countdown cancels the start", test_toggle_repress_during_countdown_cancels)
run_test("PR #13: project switch during countdown aborts the start", test_project_switch_during_countdown_aborts)
run_test("PR #13: declined record aborts and rolls back OBS", test_record_declined_aborts_and_rolls_back_obs)
run_test("PR #13: helper termination clears coordination flags", test_helper_termination_clears_flags)

print("------------------------------------------------------------")
print(string.format("Total: %d  Passed: %d  Failed: %d", passed + failed, passed, failed))
print("------------------------------------------------------------")
if failed > 0 then os.exit(1) end
