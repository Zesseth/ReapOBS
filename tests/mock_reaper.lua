-- ============================================================
-- ReapOBS – Mock REAPER API
-- Provides a minimal, self-contained REAPER API mock so the
-- ReapOBS scripts can be exercised with standalone Lua.
-- Tracks transport state, tracks, items and markers so tests
-- can assert on the resulting project state.
-- License: GNU GPL v2.0
-- ============================================================

local MockReaper = {}
MockReaper.__index = MockReaper

function MockReaper.new(opts)
  opts = opts or {}
  local self = setmetatable({}, MockReaper)
  self.tracks = {}       -- { {name=..., folderdepth=0, items={}} }
  self.markers = {}      -- { {pos=..., name=...} }
  self.msgbox_log = {}   -- { {title=..., msg=...} }
  self.console = {}      -- { "line", ... }
  self.commands = {}     -- { 1013, 1016, ... }
  self.playstate = opts.playstate or 0
  self.playpos = opts.playpos or 0.0
  self.editcur = opts.editcur or 0.0
  self.resource_path = opts.resource_path or "/tmp/reapobs-test"
  self.action_context = opts.action_context or {0, 0, 32060, 57000}
  self.fail_insert_media = opts.fail_insert_media or false
  self.defer_queue = {}
  self._now = 1000.0
  self.gfx_drawn = {}
  self.gfx_keys = {}
  self.gfx_quit = false
  self.ext_state = {}       -- { [section] = { [key] = value } }
  self.script_ids = {}      -- { [path] = cmd_id }
  self.script_paths = {}    -- { [cmd_id] = path }
  self._next_script_id = 40000
  self.script_runner = nil  -- optional fn(path): run a launched ReaScript
  self.current_project = opts.current_project or "project-0"
  self.decline_record = opts.decline_record or false  -- simulate REAPER declining action 1013
  self.atexit_fns = {}      -- registered via reaper.atexit
  return self
end

function MockReaper:api()
  local mock = self
  return {
    GetResourcePath = function() return mock.resource_path end,
    ShowConsoleMsg = function(msg)
      mock.console[#mock.console + 1] = tostring(msg)
    end,
    ShowMessageBox = function(msg, title, type)
      mock.msgbox_log[#mock.msgbox_log + 1] = {title = title, msg = msg}
      return 0
    end,
    GetPlayState = function() return mock.playstate end,
    GetPlayPosition = function() return mock.playpos end,
    GetCursorPosition = function() return mock.editcur end,
    SetEditCurPos = function(pos, moveview, seekplay)
      mock.editcur = pos
    end,
    AddProjectMarker = function(proj, isrgn, pos, rgnend, name, wantidx)
      mock.markers[#mock.markers + 1] = {pos = pos, name = name, isrgn = isrgn}
      return #mock.markers - 1
    end,
    CountProjectMarkers = function(proj, num_markersOut, num_regionsOut)
      local markers, regions = 0, 0
      for _, m in ipairs(mock.markers) do
        if m.isrgn then regions = regions + 1 else markers = markers + 1 end
      end
      return markers + regions, markers, regions
    end,
    EnumProjectMarkers3 = function(proj, idx)
      local m = mock.markers[idx + 1]
      if not m then return 0, false, 0, 0, "" end
      return 1, m.isrgn or false, m.pos, 0, m.name or ""
    end,
    EnumProjectMarkers = function(idx)
      local m = mock.markers[idx + 1]
      if not m then return 0, false, 0, 0, "" end
      return 1, m.isrgn or false, m.pos, 0, m.name or ""
    end,
    APIExists = function(name) return true end,
    CountTracks = function(proj) return #mock.tracks end,
    GetTrack = function(proj, idx)
      return mock.tracks[idx + 1] and (idx + 1) or nil
    end,
    GetTrackName = function(tr)
      local t = mock.tracks[tr]
      if not t then return false, "" end
      return true, t.name
    end,
    InsertTrackAtIndex = function(idx, wantDefaults)
      table.insert(mock.tracks, idx + 1,
        {name = "Track " .. (#mock.tracks + 1), folderdepth = 0, items = {}})
    end,
    GetSetMediaTrackInfo_String = function(tr, parm, val, setval)
      local t = mock.tracks[tr]
      if not t then return false, "" end
      if setval and parm == "P_NAME" then t.name = val end
      return true, t.name
    end,
    SetMediaTrackInfo_Value = function(tr, parm, val)
      local t = mock.tracks[tr]
      if t then t[parm] = val end
      return true
    end,
    GetMediaTrackInfo_Value = function(tr, parm)
      local t = mock.tracks[tr]
      if not t then return 0 end
      if parm == "IP_TRACKNUMBER" then return tr end
      return t[parm] or 0
    end,
    CountTrackMediaItems = function(tr)
      local t = mock.tracks[tr]
      return t and #t.items or 0
    end,
    GetTrackMediaItem = function(tr, idx)
      local t = mock.tracks[tr]
      if not t then return nil end
      local it = t.items[idx + 1]
      if not it then return nil end
      it._track = tr
      it._index = idx
      return it
    end,
    InsertMedia = function(fn, mode)
      if mock.fail_insert_media then return 0 end
      if (mode & 3) == 0 and (mode & 512) ~= 0 then
        local target = (mode >> 16)
        local t = mock.tracks[target + 1]
        if not t then return 0 end
        t.items[#t.items + 1] = {
          path = fn, len = 42.5, position = mock.editcur,
          D_POSITION = mock.editcur, D_LENGTH = 42.5,
        }
        return 1
      end
      return 0
    end,
    SetMediaItemInfo_Value = function(item, parm, val)
      if item and type(item) == "table" then item[parm] = val end
      return true
    end,
    GetMediaItemInfo_Value = function(item, parm)
      if item and type(item) == "table" then return item[parm] or 0 end
      return 0
    end,
    DeleteTrackMediaItem = function(tr, item)
      local t = mock.tracks[tr]
      if t and item and item._index then table.remove(t.items, item._index + 1) end
      return true
    end,
    UpdateItemInProject = function() return true end,
    UpdateArrange = function() end,
    Main_OnCommand = function(cmd, val)
      mock.commands[#mock.commands + 1] = cmd
      if cmd == 1013 then
        if not mock.decline_record then
          mock.playstate = 5
          mock.playpos = mock.editcur
        end
      elseif cmd == 1016 then
        mock.playstate = 1
        mock.playpos = 0
      else
        -- ReaScript action launched by command ID (e.g. the countdown
        -- helper): run it through the test-registered runner, like
        -- REAPER runs the script's main chunk synchronously.
        local path = mock.script_paths[cmd]
        if path and mock.script_runner then
          mock.script_runner(path)
        end
      end
    end,
    AddRemoveReaScript = function(add, section, path, commit)
      -- Mirror REAPER: the command ID is derived from the script path,
      -- so re-adding the same path returns the same ID (no duplicates).
      if add then
        if not mock.script_ids[path] then
          mock._next_script_id = mock._next_script_id + 1
          mock.script_ids[path] = mock._next_script_id
          mock.script_paths[mock._next_script_id] = path
        end
        return mock.script_ids[path]
      end
      local id = mock.script_ids[path]
      if id then
        mock.script_ids[path] = nil
        mock.script_paths[id] = nil
        return 1
      end
      return 0
    end,
    SetExtState = function(section, key, value, persist)
      local s = mock.ext_state[section]
      if not s then
        s = {}
        mock.ext_state[section] = s
      end
      s[key] = value
      return true
    end,
    GetExtState = function(section, key)
      local s = mock.ext_state[section]
      return (s and s[key]) or ""
    end,
    EnumProjects = function(idx, bufSize)
      -- idx == -1: the current project (a ReaProject pointer in real
      -- REAPER; a token string here, compared with ~= / ==)
      if idx == -1 then return mock.current_project end
      return nil
    end,
    atexit = function(fn)
      mock.atexit_fns[#mock.atexit_fns + 1] = fn
      return true
    end,
    SetToggleCommandState = function(section, cmd, state)
      mock.toggle_state = state
    end,
    RefreshToolbar2 = function(section, cmd) end,
    get_action_context = function()
      local c = mock.action_context
      return c[1], c[2], c[3], c[4]
    end,
    time_precise = function() return mock:now() end,
    defer = function(fn) mock.defer_queue[#mock.defer_queue + 1] = fn end,
  }
end

-- --------------------------------------------------------------
-- Controllable clock for countdown tests
-- ------------------------------------------------------------
function MockReaper:now()
  return self._now or os.clock()
end

function MockReaper:advance(seconds)
  self._now = self:now() + seconds
end

-- Run queued defer callbacks (max_steps iterations)
function MockReaper:run_deferred(max_steps)
  local steps = max_steps or 1000
  while #self.defer_queue > 0 and steps > 0 do
    local fn = table.remove(self.defer_queue, 1)
    fn()
    steps = steps - 1
  end
end

-- Simulate REAPER terminating the script instance through its
-- running-script controls: the defer loop is killed and the
-- registered atexit callbacks run.
function MockReaper:run_atexit()
  self.defer_queue = {}
  local fns = self.atexit_fns
  self.atexit_fns = {}
  for _, fn in ipairs(fns) do
    fn()
  end
end

-- --------------------------------------------------------------
-- Mock gfx API: records drawn strings and window lifecycle
-- ------------------------------------------------------------
function MockReaper:gfx_api()
  local mock = self
  return {
    init = function(title, w, h, flags)
      mock.gfx_init_count = (mock.gfx_init_count or 0) + 1
      mock.gfx_state = {title = title, w = w, h = h, open = true, quit = false}
    end,
    setfont = function(idx, face, size)
      -- Mirror the real signature gfx.setfont(index, fontface, size, flags)
      -- and validate types so a reversed production call fails the tests.
      assert(type(idx) == "number", "gfx.setfont: index must be a number")
      assert(type(face) == "string", "gfx.setfont: fontface must be a string")
      assert(type(size) == "number", "gfx.setfont: size must be a number")
      mock.gfx_font_face = face
      mock.gfx_font_size = size
    end,
    update = function()
      mock.gfx_updates = (mock.gfx_updates or 0) + 1
    end,
    set = function(r, g, b) mock.gfx_color = {r, g, b} end,
    measurestr = function(text) return #tostring(text) * 10, 50 end,
    drawstr = function(text)
      mock.gfx_drawn[#mock.gfx_drawn + 1] = tostring(text)
    end,
    getchar = function()
      local k = mock.gfx_keys
      if k and #k > 0 then return table.remove(k, 1) end
      return 0
    end,
    quit = function()
      if mock.gfx_state then mock.gfx_state.open = false end
      mock.gfx_quit = true
    end,
    w = 400, h = 300, x = 0, y = 0,
  }
end

return MockReaper
