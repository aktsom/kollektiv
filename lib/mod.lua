-- kollektiv
-- split one monome 256 or 128 into separate grids.
--
-- the real grid is taken away from scripts and every part of it is added to
-- norns as a grid of its own (own name, size, keys, leds and rotation).
-- a part can also be set to map controls: its keys then change params of
-- the script, and kollektiv draws them.
-- settings: SYSTEM > MODS > KOLLEKTIV

local mod = require 'core/mods'
local tabutil = require 'tabutil'
local textentry = require 'textentry'

local VERSION = "0.8.7"
local NAME = mod.this_name or "kollektiv"
local PORTS = 4       -- norns has four grid ports
local FIRST_ID = 9000 -- device ids of the parts (real devices count from 1)

-- x, y: top left key on the 256. w, h: size before rotation.
-- rot: rotation a part starts with (0-3 = 0, 90, 180, 270)
local LAYOUTS = {
  { id = "2x128tb", name = "2x128 top/bottom",
    parts = { {x=1, y=1, w=16, h=8}, {x=1, y=9, w=16, h=8} } },
  { id = "2x128lr", name = "2x128 left/right",
    parts = { {x=1, y=1, w=8, h=16, rot=1}, {x=9, y=1, w=8, h=16, rot=1} } },
  { id = "128+2x64", name = "128 top + 2x64",
    parts = { {x=1, y=1, w=16, h=8}, {x=1, y=9, w=8, h=8}, {x=9, y=9, w=8, h=8} } },
  { id = "2x64+128", name = "128 bottom + 2x64",
    parts = { {x=1, y=9, w=16, h=8}, {x=1, y=1, w=8, h=8}, {x=9, y=1, w=8, h=8} } },
  -- the 128 stands up, as in 2x128 left/right
  { id = "128l+2x64", name = "128 left + 2x64",
    parts = { {x=1, y=1, w=8, h=16, rot=1}, {x=9, y=1, w=8, h=8}, {x=9, y=9, w=8, h=8} } },
  { id = "128r+2x64", name = "128 right + 2x64",
    parts = { {x=9, y=1, w=8, h=16, rot=1}, {x=1, y=1, w=8, h=8}, {x=1, y=9, w=8, h=8} } },
  { id = "4x64", name = "4x64",
    parts = { {x=1, y=1, w=8, h=8}, {x=9, y=1, w=8, h=8},
              {x=1, y=9, w=8, h=8}, {x=9, y=9, w=8, h=8} } },
  { id = "whole", name = "whole", parts = { {x=1, y=1, w=16, h=16} } },
  -- these are for a 128. all others are for a 256
  { id = "2x64", name = "2x64", size = 128,
    parts = { {x=1, y=1, w=8, h=8}, {x=9, y=1, w=8, h=8} } },
  { id = "whole128", name = "whole", size = 128, parts = { {x=1, y=1, w=16, h=8} } },
}

-- the layouts for a grid of this size, in the order of the menu
local function layouts_of(keys)
  local t = {}
  for i, l in ipairs(LAYOUTS) do if (l.size or 256) == keys then t[#t + 1] = i end end
  return t
end
local FIRST_128 = layouts_of(128)[1]

-- how the 16 levels of a script are shown on the grid.
-- 0 off: as they are. 1 4-step: three steps, each from a level of its own.
-- 2 mono: every led is on or off
local LED_MODES = { [0] = "off", "4-step", "mono" }
-- how much slower than the first speed step pairs pulse. 0: steady
local PULSES = { 1, 2, 3, 4, 6, 8, 0 }
local STEP_LEVELS = { low = 4, mid = 8, high = 15 } -- what is sent for a step
-- the led settings of grids that map controls, after the ones of the ports
local CTL_SLOT = PORTS + 2

local cfg            -- settings (see default_config)
local src            -- the grid that is split now: {id, serial, name, dev, size}
local parts = {}     -- the parts of it that norns sees now
local held = {}      -- keys that are down on the 256: [x + y*16] = {part, lx, ly}
local override = {}  -- grid ports changed by the split: [port] = {set, pre}
local presets = {}   -- list of {name, layout, parts, leds}
local pages = {}     -- the page that a script shows now: [port] = 1, 2 ..
local learn          -- the port whose page button is being learned
local resuming = false
local orig = {}      -- the norns functions that are wrapped
local menu = { pages = {}, shown = false }

-- a log of what happens to the grids, in data/kollektiv/log.txt. it keeps the
-- last 500 lines or so, to find out what a system does (the Verdandi plug-in
-- has no maiden)
local log_count = 0
local function klog(...)
  local ok, err = pcall(function(...)
    local dir = _path.data .. "kollektiv"
    local file = dir .. "/log.txt"
    if log_count == 0 then util.make_dir(dir) end
    local got, t = pcall(util.time)
    if not got then t = os.clock() end
    local words = {}
    for i = 1, select("#", ...) do words[#words + 1] = tostring((select(i, ...))) end
    local line = os.date("%H:%M:%S") .. string.format(".%02d", math.floor((t % 1) * 100)) .. "  " .. table.concat(words, " ")
    -- the oldest half goes when the file gets long
    if log_count >= 1000 then
      local keep = {}
      local f = io.open(file, "r")
      if f then
        for l in f:lines() do keep[#keep + 1] = l end
        f:close()
      end
      local f2 = io.open(file, "w")
      if f2 then
        for i = math.max(1, #keep - 499), #keep do f2:write(keep[i], "\n") end
        f2:close()
      end
      log_count = 500
    end
    local f = io.open(file, "a")
    if not f then return end
    f:write(line, "\n")
    f:close()
    log_count = log_count + 1
  end, ...)
  if not ok then print("kollektiv: log: " .. tostring(err)) end
end

local function ports_text()
  local t = {}
  for i = 1, 4 do
    local v = grid.vports[i]
    t[i] = i .. "=" .. tostring(v.name) .. (v.device and "" or "(-)")
  end
  return table.concat(t, " ")
end

---------------------------------------------------------------- settings

-- led and page settings belong to the grid port, not to the part: the script
-- on that port keeps them in every layout. index 1 is "none", 2 is port 1 ..
-- leds are kept for each real grid, because grids differ in what they can show

local function default_leds()
  local t = {}
  for i = 1, CTL_SLOT do t[i] = { mode = 0, low = 1, mid = 5, high = 12, on = 1, pulse = 3 } end
  return t
end

-- as: the size a script is told when its grid is smaller. 0 is the real size.
-- button: the midi control that shows the next page
local function default_views()
  local t = {}
  for i = 1, PORTS + 1 do t[i] = { as = 0 } end
  return t
end

local function default_config()
  local c = { split = true, uses = "auto", layout = 1, layout128 = FIRST_128, parts = {}, leds = {},
    views = default_views(), bright = {} }
  for _, l in ipairs(LAYOUTS) do
    c.parts[l.id] = {}
    for n, p in ipairs(l.parts) do
      c.parts[l.id][n] = { port = n, rot = p.rot or 0, controls = false }
    end
  end
  return c
end

local function data_path(file) return _path.data .. "kollektiv/" .. file end

local function whole(v, lo, hi)
  v = math.tointeger(tonumber(v))
  return v and v >= lo and v <= hi and v or nil
end

-- the read_ functions copy what is valid from a saved table and leave the
-- rest as it is: a damaged or older file never stops norns

local function read_led(led, s)
  if type(s) ~= "table" then return end
  led.mode = whole(s.mode, 0, 2) or led.mode
  led.on = whole(s.on, 1, 15) or led.on
  if tabutil.contains(PULSES, s.pulse) then led.pulse = s.pulse end
  local low, mid, high = whole(s.low, 1, 13), whole(s.mid, 2, 14), whole(s.high, 3, 15)
  if low and mid and high and low < mid and mid < high then
    led.low, led.mid, led.high = low, mid, high
  end
end

local function read_leds(leds, saved)
  if type(saved) ~= "table" then return end
  for i = 1, CTL_SLOT do read_led(leds[i], saved[i]) end
end

local function read_views(views, saved)
  if type(saved) ~= "table" then return end
  for i = 1, PORTS + 1 do
    local s = saved[i]
    if type(s) == "table" then
      if s.as == 0 or s.as == 128 or s.as == 256 then views[i].as = s.as end
      local b = s.button
      if type(b) == "table" and type(b.dev) == "string" and (b.kind == "cc" or b.kind == "note")
        and whole(b.ch, 1, 16) and whole(b.num, 0, 127) then
        views[i].button = { dev = b.dev, kind = b.kind, ch = b.ch, num = b.num }
      end
    end
  end
end

local function read_parts(ps, saved)
  if type(saved) ~= "table" then return end
  local used = {}
  for n, p in ipairs(ps) do
    local s = saved[n]
    if type(s) == "table" then
      p.port = whole(s.port, 0, PORTS) or p.port
      p.rot = whole(s.rot, 0, 3) or p.rot
      p.controls = s.controls == true
      if p.controls then p.port = 0 end
    end
    if used[p.port] then p.port = 0 end
    if p.port > 0 then used[p.port] = true end
  end
end

local function layout_index(id)
  for i, l in ipairs(LAYOUTS) do if l.id == id then return i end end
end

local function load_table(file)
  local ok, t = pcall(tabutil.load, data_path(file))
  return ok and type(t) == "table" and t or nil
end

-- written next to the old file first, so a power cut can't leave half a file
local function save_table(file, t)
  local ok, err = pcall(function()
    local to, new = data_path(file), data_path(file .. ".new")
    util.make_dir(to:match("^(.*)/"))
    local e = tabutil.save(t, new)
    if e then error(e, 0) end
    if not os.rename(new, to) then
      os.remove(to) -- windows does not replace a file
      assert(os.rename(new, to))
    end
  end)
  if not ok then print("kollektiv: " .. file .. " not saved: " .. tostring(err)) end
  return ok
end

local function load_config()
  local c = default_config()
  local t = load_table("settings.lua")
  if not t then return c end
  if type(t.split) == "boolean" then c.split = t.split end
  if type(t.uses) == "string" and t.uses ~= "" then c.uses = t.uses end
  if type(t.bright) == "table" then
    for name, b in pairs(t.bright) do
      local v = whole(b, 10, 100)
      if type(name) == "string" and v and v % 10 == 0 then c.bright[name] = v end
    end
  end
  local i = layout_index(t.layout)
  if i and not LAYOUTS[i].size then c.layout = i end
  i = layout_index(t.layout128)
  if i and LAYOUTS[i].size == 128 then c.layout128 = i end
  local all = type(t.parts) == "table" and t.parts or {}
  for _, l in ipairs(LAYOUTS) do read_parts(c.parts[l.id], all[l.id]) end
  read_views(c.views, t.views)
  if type(t.leds) == "table" and t.leds[1] == nil then
    for name, saved in pairs(t.leds) do
      if type(name) == "string" then
        c.leds[name] = default_leds()
        read_leds(c.leds[name], saved)
      end
    end
    if type(t.old_leds) == "table" then c.old_leds = default_leds() read_leds(c.old_leds, t.old_leds) end
  else
    -- until 0.4 there was one set for all grids. the first grid that is split
    -- gets it. until 0.2 it was saved with the parts, and 0.1 had only "lift"
    c.old_leds = default_leds()
    read_leds(c.old_leds, t.leds)
    local old = not t.leds and all[LAYOUTS[c.layout].id]
    for n, p in ipairs(c.parts[LAYOUTS[c.layout].id]) do
      local s = type(old) == "table" and old[n]
      if type(s) == "table" then
        read_led(c.old_leds[p.port + 1], { mode = s.leds or (s.lift == true and 1 or 0),
          low = s.low, mid = s.mid, high = s.high, on = s.on })
      end
    end
  end
  return c
end

local function save_config()
  save_table("settings.lua", { split = cfg.split, uses = cfg.uses, layout = LAYOUTS[cfg.layout].id,
    layout128 = LAYOUTS[cfg.layout128].id, parts = cfg.parts, leds = cfg.leds, old_leds = cfg.old_leds, views = cfg.views,
    bright = cfg.bright })
end

-- the grid on the screen in Verdandi (norns on a computer)
local function is_virtual(name) return name:find("^virtual grid") ~= nil end

-- 256 or 128 for a grid that can be split, nil for others. a script can have
-- turned it, so the shape doesn't count
local function split_size(name, dev)
  -- the grid that the combiner mod makes has no keys of its own
  if name:find("^virtual") and not is_virtual(name) then return nil end
  local keys = _norns.grid_cols(dev) * _norns.grid_rows(dev)
  return (keys == 256 or keys == 128) and keys or nil
end

-- the connected grids that can be split: 256 before 128, real ones before the
-- one on the screen, first connected first
local function split_choices()
  local t = {}
  if src and not src.gone then t[1] = { id = src.id, name = src.name, size = src.size } end
  for id, d in pairs(grid.devices) do
    local size = d.dev and split_size(d.name, d.dev)
    if size then t[#t + 1] = { id = id, name = d.name, size = size, device = d } end
  end
  table.sort(t, function(a, b)
    if a.size ~= b.size then return a.size > b.size end
    if is_virtual(a.name) ~= is_virtual(b.name) then return is_virtual(b.name) end
    return a.id < b.id
  end)
  return t
end

-- cfg.uses is the name of a grid or "auto", which is a 256: a 128
-- is what most scripts want whole, so it is only split when it is chosen
local function wanted(name, size)
  if cfg.uses == "auto" then return size == 256 end
  return cfg.uses == name
end

local function find_target()
  if src and not src.gone and wanted(src.name, src.size) then return src end
  for _, c in ipairs(split_choices()) do
    if wanted(c.name, c.size) then return c end
  end
end

local function size()
  local t = src or find_target()
  return t and t.size or cfg.uses:find("^monome 128") and 128 or 256
end

local function layout() return LAYOUTS[size() == 128 and cfg.layout128 or cfg.layout] end
local function part_cfg(n) return cfg.parts[layout().id][n] end

---------------------------------------------------------------- a part

local Part = {}
Part.__index = Part

local function part_name(n) return "kollektiv " .. n end
local function is_part_name(s) return type(s) == "string" and s:find("^kollektiv %d+$") ~= nil end

-- the port a part is on now. SYSTEM > DEVICES can have moved it
local function port_of(n)
  if not src then return part_cfg(n).port end
  for i = 1, PORTS do
    if grid.vports[i].name == part_name(n) then return i end
  end
  return 0
end

-- the led settings for the grid that is split, or will be. without a grid it
-- is a set that the first new grid gets
local function grid_leds()
  local t = src or find_target()
  if not t then
    if cfg.leds[cfg.uses] then return cfg.leds[cfg.uses] end
    cfg.old_leds = cfg.old_leds or default_leds()
    return cfg.old_leds
  end
  if not cfg.leds[t.name] then
    cfg.leds[t.name] = cfg.old_leds or default_leds()
    cfg.old_leds = nil
  end
  return cfg.leds[t.name]
end

local function led_cfg(n)
  if part_cfg(n).controls then return grid_leds()[CTL_SLOT] end
  return grid_leds()[port_of(n) + 1]
end

local function blank()
  local t = {}
  for i = 1, 256 do t[i] = 0 end
  return t
end

local function new_part(n, area)
  local p = setmetatable({}, Part)
  p.id = FIRST_ID + n
  p.n = n
  p.serial = src.serial .. "-" .. n
  p.name = part_name(n)
  p.dev = nil          -- there is no device of its own behind a part
  p.area = area
  p.controls = part_cfg(n).controls -- kollektiv reads its keys, no script
  p.script_rot = 0     -- rotation asked for by the script
  p.buf = blank()      -- what the script has drawn, [x + (y-1)*16]
  p.key, p.tilt, p.remove, p.port = nil, nil, nil, nil
  p:resize(part_cfg(n).port)
  return p
end

-- key on a turned grid -> key on the grid as it is, in the same directions as
-- norns does it. cols and rows: the size of the turned grid
local function turn(r, x, y, cols, rows)
  if r == 1 then return y, cols + 1 - x
  elseif r == 2 then return cols + 1 - x, rows + 1 - y
  elseif r == 3 then return rows + 1 - y, x end
  return x, y
end

local function turn_back(r, x, y, cols, rows)
  if r == 1 then return cols + 1 - y, x
  elseif r == 2 then return cols + 1 - x, rows + 1 - y
  elseif r == 3 then return y, rows + 1 - x end
  return x, y
end

-- a part shows a window (win_w x win_h) of the surface that its script draws
-- on (sur_w x sur_h). they are the same size unless the script is told that
-- the grid is bigger, and then every page is a window of its own.
-- port: the port the part is on, or gets
function Part:resize(port)
  self.view_port = port or self.view_port
  local a = self.area
  self.win_w, self.win_h = a.w, a.h
  if part_cfg(self.n).rot % 2 == 1 then self.win_w, self.win_h = a.h, a.w end
  self.sur_w, self.sur_h = self.win_w, self.win_h
  local as = self.controls and 0 or cfg.views[self.view_port + 1].as
  if as > a.w * a.h then self.sur_w, self.sur_h = 16, as // 16 end
  self.cols, self.rows = self.sur_w, self.sur_h
  if self.script_rot % 2 == 1 then self.cols, self.rows = self.sur_h, self.sur_w end
  self.pages = (self.sur_w // self.win_w) * (self.sur_h // self.win_h)
end

function Part:page() return util.clamp(pages[self.view_port] or 1, 1, self.pages) end

-- pages are counted from left to right, then down
function Part:window()
  local across = self.sur_w // self.win_w
  local i = self:page() - 1
  return i % across * self.win_w, i // across * self.win_h
end

-- key on the real grid -> script key
function Part:from_grid(gx, gy)
  local x, y = turn_back(part_cfg(self.n).rot, gx - self.area.x + 1, gy - self.area.y + 1,
    self.win_w, self.win_h)
  local ox, oy = self:window()
  return turn_back(self.script_rot, x + ox, y + oy, self.cols, self.rows)
end

function Part:contains(gx, gy)
  local a = self.area
  return gx >= a.x and gx < a.x + a.w and gy >= a.y and gy < a.y + a.h
end

local function level(v) return util.clamp(math.floor(tonumber(v) or 0), 0, 15) end

function Part:led(x, y, val, rel)
  x, y = math.floor(x), math.floor(y)
  if x < 1 or y < 1 or x > self.cols or y > self.rows then return end
  local i = x + (y - 1) * 16
  if rel then val = self.buf[i] + (tonumber(val) or 0) end
  self.buf[i] = level(val)
end

function Part:all(val, rel)
  for i = 1, 256 do
    self.buf[i] = level(rel and self.buf[i] + (tonumber(val) or 0) or val)
  end
end

local SAME = {}
for v = 0, 15 do SAME[v] = v end

-- script level -> level that is sent to the grid
local function led_map(c)
  local t = {}
  for v = 0, 15 do
    if c.mode == 1 then
      t[v] = v >= c.high and STEP_LEVELS.high or v >= c.mid and STEP_LEVELS.mid
        or v >= c.low and STEP_LEVELS.low or 0
    elseif c.mode == 2 then
      t[v] = v >= c.on and 15 or 0
    else
      t[v] = v
    end
  end
  return t
end

-- the drawing goes to the 256 here and not earlier, and only the leds that
-- changed: a part never shows a half finished picture of another part
function Part:refresh()
  if not src or src.gone or parts[self.n] ~= self then return end
  -- the levels for controls are made for the led mode already
  local map = self.controls and SAME or led_map(led_cfg(self.n))
  local changed = false
  local rot = part_cfg(self.n).rot
  local ox, oy = self:window()
  for wy = 1, self.win_h do
    for wx = 1, self.win_w do
      local x, y = turn_back(self.script_rot, wx + ox, wy + oy, self.cols, self.rows)
      local v = map[self.buf[x + (y - 1) * 16]]
      local gx, gy = turn(rot, wx, wy, self.win_w, self.win_h)
      gx, gy = self.area.x + gx - 1, self.area.y + gy - 1
      local k = gx + (gy - 1) * 16
      if src.shown[k] ~= v then
        src.shown[k] = v
        _norns.grid_set_led(src.dev, gx, gy, v, false)
        changed = true
      end
    end
  end
  if changed then _norns.monome_refresh(src.dev) end
end

-- the brightness of a grid can only be set for the whole 256, so a script
-- that owns one part does not get to change it
function Part:intensity(_) end

function Part:tilt_enable(id, val)
  if not src or src.gone then return end
  if val == 1 then _norns.grid_tilt_enable(src.dev, id)
  else _norns.grid_tilt_disable(src.dev, id) end
end

---------------------------------------------------------------- map controls

-- a part that maps controls is on no port. each key of it changes a param of
-- the script (or a row of keys is a fader), and kollektiv draws the keys.
-- the mappings are saved for each script, layout and part

local FNS = { "toggle", "hold", "trigger", "next", "set", "step", "fader" }
local FN_NAMES = { toggle = "toggle", hold = "momentary", trigger = "trigger", next = "next value",
  set = "set value", step = "step", fader = "fader" }
-- how a function is shown in map mode: level, blink
local MAP_LOOK = { toggle = { "high" }, hold = { "mid" }, trigger = { "high", "slow" },
  next = { "mid", "slow" }, set = { "low", "slow" }, step = { "mid", "fast" }, fader = { "high", "fast" } }
local T = { number = 1, option = 2, control = 3, taper = 5, trigger = 6, binary = 9 }

-- notes: a rectangle of keys that plays MIDI notes. x, y is its lower left
-- key, which is the root, and x2, y2 its top right key
local SCALES = { dorian = 4,
  { "chromatic", { 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11 } },
  { "major", { 0, 2, 4, 5, 7, 9, 11 } },
  { "minor", { 0, 2, 3, 5, 7, 8, 10 } },
  { "dorian", { 0, 2, 3, 5, 7, 9, 10 } },
  { "phrygian", { 0, 1, 3, 5, 7, 8, 10 } },
  { "lydian", { 0, 2, 4, 6, 7, 9, 11 } },
  { "mixolydian", { 0, 2, 4, 5, 7, 9, 10 } },
  { "locrian", { 0, 1, 3, 5, 6, 8, 10 } },
  { "harmonic minor", { 0, 2, 3, 5, 7, 8, 11 } },
  { "melodic minor", { 0, 2, 3, 5, 7, 9, 11 } },
  { "phrygian dominant", { 0, 1, 4, 5, 7, 8, 10 } },
  { "hungarian minor", { 0, 2, 3, 6, 7, 8, 11 } },
  { "major pentatonic", { 0, 2, 4, 7, 9 } },
  { "minor pentatonic", { 0, 3, 5, 7, 10 } },
  { "blues", { 0, 3, 5, 6, 7, 10 } },
  { "major blues", { 0, 2, 3, 4, 7, 9 } },
  { "whole tone", { 0, 2, 4, 6, 8, 10 } },
  { "diminished w-h", { 0, 2, 3, 5, 6, 8, 9, 11 } },
  { "diminished h-w", { 0, 1, 3, 4, 6, 7, 9, 10 } },
  { "hirajoshi", { 0, 2, 3, 7, 8 } },
}
local ROW_STEPS = { "continue", "3rd", "4th", "5th", "octave" }
-- the interval of a row step in semitones. a scale uses its step that is
-- closest, so a row a 4th up is 3 steps in dorian and 2 in a pentatonic
SCALES.row_semis = { 0, 3.5, 5, 7, 12 }
local NOTE_NAMES = { "C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B" }

-- maps[layout id][part] = list of {x, y, x2, y2, id, fn, value, lo, hi}. x2, y2
-- is the end key of a fader and lo, hi its range, or the up key of a step pair
-- (x, y is down), value the raw value (0-1) that "set value" sets.
-- waiting: the key that is mapped by the next param that is turned.
-- want_end: a fader that waits for its end key to be pressed
-- sounding[notes][key] = the MIDI note that key plays now, so it is ended
-- with the same note. want_notes: notes that wait for their top right key
local ctl = { maps = {}, mapping = {}, sel = {}, pressed = {}, prev = {}, held = {}, rep = {}, last = {},
  sounding = {}, move = {}, cyc = {} }
local now = function() local ok, t = pcall(util.time) return ok and t or os.clock() end

local function redraw_menu()
  if menu.shown and _menu.mode then mod.menu.redraw() end
end

-- the param of a control. two params of a script can have the same id (orgnwrms
-- has two "reset"), so the place in the list is saved too, and the id is only
-- used when the place has another param now
local function param_of(c)
  local ps = rawget(_G, "params")
  if not (ps and ps.params) then return nil end
  local at = c.index and ps.params[c.index]
  if at and at.id == c.id then return at end
  local i = ps.lookup and ps.lookup[c.id]
  return i and ps.params[i] or nil
end

-- where a param is in the list of the script, or nil
local function index_of(p)
  local ps = rawget(_G, "params")
  if not (ps and ps.params and p.id) then return nil end
  local i = ps.lookup and ps.lookup[p.id]
  if i and ps.params[i] == p then return i end
  for j, q in ipairs(ps.params) do
    if q == p then return j end
  end
end

-- every param that can be mapped as a value from 0 to 1
local function raw(p)
  if p.t == T.number then return p.max > p.min and (p.value - p.min) / (p.max - p.min) or 0
  elseif p.t == T.option then return p.count > 1 and (p.selected - 1) / (p.count - 1) or 0
  elseif p.t == T.binary then return p.value
  elseif p.t == T.control or p.t == T.taper then return p:get_raw() end
  return 0
end

local function set_raw(p, r)
  r = util.clamp(r, 0, 1)
  if p.t == T.number then p:set(util.round(p.min + r * (p.max - p.min)))
  elseif p.t == T.option then p:set(util.round(1 + r * (p.count - 1)))
  elseif p.t == T.binary then p:set(r >= 0.5 and 1 or 0)
  elseif p.t == T.control or p.t == T.taper then p:set_raw(r) end
end

-- the smallest change of the raw value. fine: K3 is held, as in the params
-- menu of norns, which also turns 20 times slower then
local function step(p, fine)
  if p.t == T.number and p.max > p.min then return 1 / (p.max - p.min) end
  if p.t == T.option and p.count > 1 then return 1 / (p.count - 1) end
  return fine and 0.0005 or 0.01
end

local function value_text(p, r)
  if p.t == T.number then return tostring(util.round(p.min + r * (p.max - p.min))) end
  if p.t == T.option then return tostring(p.options[util.round(1 + r * (p.count - 1))]) end
  local ok, v = pcall(function()
    if p.t == T.control then return p.controlspec:map(r) end
    return p:map_value(r)
  end)
  if not ok then return tostring(util.round(r, 0.01)) end
  local units = p.t == T.control and p.controlspec.units or p.units
  return util.round(v, 0.01) .. (units and units ~= "" and " " .. units or "")
end

-- the functions a param can have, in menu order
local function fns_for(p)
  local t = {}
  if not p then return t end
  local ok = {}
  if p.t == T.trigger or (p.t == T.binary and p.behavior == "trigger") then ok.trigger = true
  elseif p.t == T.binary then ok.toggle, ok.hold = true, true
  elseif p.t == T.option or p.t == T.number then
    ok.toggle, ok.hold, ok.next, ok.set, ok.step, ok.fader = true, true, true, true, true, true
  elseif p.t == T.control or p.t == T.taper then
    ok.toggle, ok.hold, ok.set, ok.step, ok.fader = true, true, true, true, true
  end
  for _, f in ipairs(FNS) do if ok[f] then t[#t + 1] = f end end
  return t
end

local function allowed(p, fn) return p and tabutil.contains(fns_for(p), fn) end

local function default_fn(p)
  if p.t == T.binary and p.behavior == "momentary" then return "hold" end
  if p.t == T.binary and p.behavior ~= "trigger" then return "toggle" end
  if p.t == T.option then return "next" end
  if p.t == T.number or p.t == T.control or p.t == T.taper then return "set" end
  return fns_for(p)[1]
end

local function list(n)
  local id = layout().id
  ctl.maps[id] = ctl.maps[id] or {}
  ctl.maps[id][n] = ctl.maps[id][n] or {}
  return ctl.maps[id][n]
end

-- the keys of a control, from the first key to the end key
local function cells(c)
  if c.fn == "notes" then
    -- row by row from the top, left to right
    local t = {}
    for y = c.y2, c.y do for x = c.x, c.x2 do t[#t + 1] = { x, y } end end
    return t
  end
  if not c.x2 then return { { c.x, c.y } } end
  local t = {}
  local dx = c.x2 > c.x and 1 or c.x2 < c.x and -1 or 0
  local dy = c.y2 > c.y and 1 or c.y2 < c.y and -1 or 0
  local x, y = c.x, c.y
  repeat
    t[#t + 1] = { x, y }
    local done = x == c.x2 and y == c.y2
    x, y = x + dx, y + dy
  until done
  return t
end

-- the control on a key, and where the key is on it (0 is the first key).
-- no_notes: a key of the notes counts as free
local function control_at(n, x, y, no_notes)
  for _, c in ipairs(list(n)) do
    if c.fn == "notes" then
      if not no_notes and x >= c.x and x <= c.x2 and y >= c.y2 and y <= c.y then
        return c, (y - c.y2) * (c.x2 - c.x + 1) + x - c.x
      end
    else
      for i, k in ipairs(cells(c)) do
        if k[1] == x and k[2] == y then return c, i - 1 end
      end
    end
  end
end

local function notes_of(n)
  for _, c in ipairs(list(n)) do if c.fn == "notes" then return c end end
end

---------------------------------------------------------------- notes

-- the notes and nb voices: in one table, as Lua allows 200 locals
local NB = {}

function NB.midi_port(c)
  local m = rawget(_G, "midi")
  return m and m.vports and (c.port or 0) > 0 and m.vports[c.port]
end

-- nb voices: nb mods put their players in the global note_players. kollektiv
-- plays them as nb does: a player that nobody uses yet is made active, and
-- the count of users is shared with nb (nb_player_refcounts)
NB.base = {}
NB.base.__index = NB.base
function NB.base:add_params() end
function NB.base:note_on() end
function NB.base:note_off() end
function NB.base:active()
  self.is_active = true
  if self.delayed_active and clock and clock.run then
    clock.run(function()
      clock.sleep(1)
      if self.is_active then self:delayed_active() end
    end)
  end
end
function NB.base:inactive() self.is_active = false end

-- the nb voices that are installed, by name. the MIDI players that the nb
-- library makes are left out: kollektiv sends MIDI itself
function NB.names()
  local t = {}
  local np = rawget(_G, "note_players")
  if type(np) ~= "table" then return t end
  for name in pairs(np) do
    if type(name) == "string" and not name:find("^midi: ") then t[#t + 1] = name end
  end
  table.sort(t)
  return t
end

function NB.player(name)
  local np = rawget(_G, "note_players")
  local pl = type(np) == "table" and np[name]
  if type(pl) ~= "table" then return nil end
  if getmetatable(pl) == nil then setmetatable(pl, NB.base) end
  pl.name = name
  return pl
end

function NB.call(pl, fn, ...)
  local f = pl and pl[fn]
  if type(f) ~= "function" then return end
  local ok, err = pcall(f, pl, ...)
  if not ok then print("kollektiv: nb " .. fn .. ": " .. tostring(err)) end
end

-- ctl.using[notes] = the name of the nb voice the notes use now
function NB.count(name, d)
  local rc = rawget(_G, "nb_player_refcounts")
  if type(rc) ~= "table" then
    rc = {}
    rawset(_G, "nb_player_refcounts", rc)
  end
  -- nb starts its count again when a script starts it: a count that is gone
  -- is not counted down, so a voice the script uses stays active
  if d < 0 and not rc[name] then return end
  local nb_player_refcounts = rc
  local n = (nb_player_refcounts[name] or 0) + d
  if d > 0 and n == 1 then NB.call(NB.player(name), "active") end
  if n <= 0 then
    nb_player_refcounts[name] = nil
    if d < 0 then NB.call(NB.player(name), "inactive") end
  else
    nb_player_refcounts[name] = n
  end
end

function NB.voice_name(c) return type(c.voice) == "string" and c.voice:match("^nb:(.+)$") end

-- v: what a key plays, {note, ch, port} or {note, nb}
-- v: what a key plays, {note, nb, port, ch}. the nb voice and the MIDI port
-- both play it, when both are on
function NB.send_note(v, on, vel)
  if v.nb then
    local pl = NB.player(v.nb)
    if on then NB.call(pl, "note_on", v.note, vel / 127) else NB.call(pl, "note_off", v.note) end
  end
  local vp = NB.midi_port(v)
  if not vp then return end
  local f = on and vp.note_on or vp.note_off
  if not f then return end
  local ok, err = pcall(f, vp, v.note, on and vel or 0, v.ch)
  if not ok then print("kollektiv: notes: " .. tostring(err)) end
end

-- every note the notes play now is ended
local function notes_off(c)
  local s = ctl.sounding[c]
  if not s then return end
  ctl.sounding[c] = nil
  for _, v in pairs(s) do NB.send_note(v, false) end
end

local function all_notes_off()
  for c in pairs(ctl.sounding) do notes_off(c) end
end

-- how many steps of the scale one row up is
function NB.row_degrees(c, len)
  local rs = c.rowstep
  if rs == 1 then return c.x2 - c.x + 1 end
  local sc = SCALES[c.scale][2]
  local best, bd = len, math.huge
  for d = 1, len do
    local semis = d < len and sc[d + 1] or 12
    local dist = math.abs(semis - SCALES.row_semis[rs])
    if dist <= bd then best, bd = d, dist end
    if semis > SCALES.row_semis[rs] then break end
  end
  return best
end

-- the note of a key, or nil when it is out of MIDI's range, and whether it
-- is a root
function NB.note_at(c, x, y)
  local sc = SCALES[c.scale][2]
  local len = #sc
  local d = (x - c.x) + (c.y - y) * NB.row_degrees(c, len)
  local note = 12 * (c.oct + 2) + c.root + 12 * (d // len) + sc[d % len + 1]
  if note < 0 or note > 127 then return nil, d % len == 0 end
  return note, d % len == 0
end


function NB.new_notes(x, y, x2, y2)
  return { fn = "notes", x = x, y = y, x2 = x2, y2 = y2, scale = SCALES.dorian, root = 0, oct = 3, rowstep = 3,
    high = 110, low = 60, spread = 0, port = 1, ch = 1 }
end

-- a key of the notes is pressed (z 1) or let go (z 0)
function NB.play_note(c, i, z)
  local k = cells(c)[i + 1]
  if not k then return end
  ctl.sounding[c] = ctl.sounding[c] or {}
  local s = ctl.sounding[c]
  if z == 1 then
    local note = NB.note_at(c, k[1], k[2])
    if not note or s[i] then return end
    local vel = util.round(c.high - math.random() * c.spread / 100 * (c.high - c.low))
    vel = util.clamp(vel, 1, 127)
    s[i] = { port = c.port, note = note, ch = c.ch, nb = NB.voice_name(c) }
    NB.send_note(s[i], true, vel)
  elseif s[i] then
    local v = s[i]
    s[i] = nil
    NB.send_note(v, false)
  end
end

function NB.notes_level(c, i, L, mapping)
  local k = cells(c)[i + 1]
  local note, root = NB.note_at(c, k[1], k[2])
  local s = not mapping and ctl.sounding[c]
  if s and s[i] then return L.high end
  if not note then return 0 end
  -- the note that plays lights up wherever else it is on the notes
  if s then
    for _, v in pairs(s) do if v.note == note then return L.same end end
  end
  local mono = L.idle == 0 and L.mid == 15
  if root then return mono and 15 or L.mid end
  return mono and 0 or L.low
end

-- the controls other than keep that have a key in ks, and how many there are
local function covered(n, ks, keep)
  local t, keys = {}, 0
  for _, c in ipairs(list(n)) do
    if c ~= keep then
      local hit = false
      for _, k in ipairs(cells(c)) do
        for _, m in ipairs(ks) do if k[1] == m[1] and k[2] == m[2] then hit = true end end
      end
      if hit then t[c], keys = true, keys + 1 end
    end
  end
  return t, keys
end

local function remove_controls(n, set)
  local l = list(n)
  for i = #l, 1, -1 do
    if set[l[i]] then
      notes_off(l[i])
      table.remove(l, i)
    end
  end
  for k, c in pairs(ctl.sel) do if set[c] then ctl.sel[k] = nil end end
  if ctl.waiting and set[ctl.waiting.c] then ctl.waiting.c = nil end
end

local function script_file()
  local name = norns and norns.state and norns.state.name or ""
  if name == "" or name == "none" then return nil end
  return "controls/" .. (name:gsub("[^%w_%-]", "_")) .. ".lua"
end

-- the notes in PARAMS, further down
local np = { on = false, voices = {}, added = {} }
local sync_notes, add_notes_params, save_voices
local function save_controls()
  np.dirty = nil
  local file = script_file()
  if not file then return end
  local t = {}
  for id, grids in pairs(ctl.maps) do
    t[id] = {}
    for n, l in pairs(grids) do
      t[id][n] = {}
      for _, c in ipairs(l) do
        table.insert(t[id][n], { x = c.x, y = c.y, x2 = c.x2, y2 = c.y2, id = c.id, index = c.index,
          fn = c.fn, value = c.value, lo = c.lo, hi = c.hi, size = c.size,
          slew = c.slew, sync = c.sync, cycle = c.cycle,
          scale = c.scale, root = c.root, oct = c.oct, rowstep = c.rowstep, high = c.high, low = c.low,
          spread = c.spread, port = c.port, ch = c.ch, voice = c.voice, out = c.fn == "notes" and 2 or nil })
      end
    end
  end
  save_table(file, t)
  if sync_notes then sync_notes() end
end

function NB.read_notes(s)
  local x, y, x2, y2 = whole(s.x, 1, 16), whole(s.y, 1, 16), whole(s.x2, 1, 16), whole(s.y2, 1, 16)
  if not (x and y and x2 and y2) or x2 < x or y2 > y then return end
  local c = NB.new_notes(x, y, x2, y2)
  c.scale = whole(s.scale, 1, #SCALES) or c.scale
  c.root = whole(s.root, 0, 11) or c.root
  c.oct = whole(s.oct, -2, 8) or c.oct
  c.rowstep = whole(s.rowstep, 1, #ROW_STEPS) or c.rowstep
  c.high = whole(s.high, 1, 127) or c.high
  c.low = whole(s.low, 1, c.high) or math.min(c.low, c.high)
  c.spread = whole(s.spread, 0, 100) or c.spread
  c.port = whole(s.port, 0, 16) or c.port
  c.ch = whole(s.ch, 1, 16) or c.ch
  if type(s.voice) == "string" and s.voice:find("^nb:.") then
    c.voice = s.voice
    -- before 0.8.1 a voice was played instead of the port
    if s.out ~= 2 then c.port = 0 end
  end
  return c
end

local function read_control(s)
  if type(s) == "table" and s.fn == "notes" then return NB.read_notes(s) end
  if type(s) ~= "table" or type(s.id) ~= "string" or not FN_NAMES[s.fn] then return end
  local x, y = whole(s.x, 1, 16), whole(s.y, 1, 16)
  if not (x and y) then return end
  local c = { x = x, y = y, id = s.id, index = whole(s.index, 1, 100000), fn = s.fn,
    value = util.clamp(tonumber(s.value) or 0, 0, 1) }
  if s.fn == "fader" or s.fn == "step" then
    local x2, y2 = whole(s.x2, 1, 16), whole(s.y2, 1, 16)
    if not (x2 and y2) or (x2 ~= x and y2 ~= y) or (x2 == x and y2 == y) then return end
    if s.fn == "step" and math.abs(x2 - x) + math.abs(y2 - y) ~= 1 then return end
    c.x2, c.y2 = x2, y2
    local lo, hi = tonumber(s.lo) or 0, tonumber(s.hi) or 1
    if lo >= 0 and hi <= 1 and lo < hi then c.lo, c.hi = lo, hi end
    if s.fn == "step" then c.size = whole(s.size, 1, 20) end
    if s.fn == "fader" then
      if s.sync == "beat" then c.sync = "beat" end
      local v = tonumber(s.slew)
      if v then
        if c.sync == "beat" then
          if tabutil.contains(NB.BEATS, v) then c.slew = v end
        elseif v >= NB.SECS[1] and v <= NB.SECS[#NB.SECS] then c.slew = v end
      end
      c.cycle = c.slew and s.cycle == true or nil
    end
  end
  return c
end

local function load_controls()
  all_notes_off()
  ctl.want_notes = nil
  ctl.maps, ctl.sel, ctl.sel_key, ctl.waiting, ctl.want_end = {}, {}, nil, nil, nil
  ctl.pressed, ctl.prev, ctl.held, ctl.rep, ctl.last = {}, {}, {}, {}, {}
  local file = script_file()
  local t = file and load_table(file)
  if not t then return end
  for id, grids in pairs(t) do
    if type(id) == "string" and type(grids) == "table" then
      ctl.maps[id] = {}
      for n, l in pairs(grids) do
        if whole(n, 1, PORTS) and type(l) == "table" then
          local out = {}
          for _, s in ipairs(l) do out[#out + 1] = read_control(s) end
          ctl.maps[id][n] = out
        end
      end
    end
  end
end

-- z: 1 pressed, 0 let go. i: the key on a fader
-- one click of E3 in PARAMS. a param that kollektiv changes is never mapped
local function nudge(p, d)
  ctl.playing = true
  local ok, err = pcall(p.delta, p, d)
  ctl.playing = nil
  if not ok then print("kollektiv: step: " .. tostring(err)) end
end

-- a held step key repeats faster the longer it is held: steps a second
local REPEAT_WAIT = 0.4
local function repeat_every(held)
  if held < 1.5 then return 1 / 12 end
  if held < 3 then return 1 / 25 end
  return 1 / 50
end

-- one press of a step key: size clicks, within low and high
local function step_once(c, p, d)
  local lo, hi = c.lo or 0, c.hi or 1
  for _ = 1, c.size or 1 do
    local r = raw(p)
    if (d > 0 and r >= hi - 0.0001) or (d < 0 and r <= lo + 0.0001) then return end
    nudge(p, d)
    local after = raw(p)
    if d > 0 and after > hi then return set_raw(p, hi) end
    if d < 0 and after < lo then return set_raw(p, lo) end
    -- a click that changes nothing is the end of the param
    if after == r then return end
  end
end

local function play(c, i, z)
  if c.fn == "notes" then return NB.play_note(c, i, z) end
  local p = param_of(c)
  if not allowed(p, c.fn) then return end
  -- which key of the control is down (1 is the first)
  ctl.pressed[c] = z == 1 and i + 1 or nil
  if c.fn == "step" then
    ctl.rep[c] = nil
    if z == 0 then return end
    local d = i == 0 and -1 or 1
    step_once(c, p, d)
    -- held: it keeps stepping, as a held arrow key does, and faster
    local token = {}
    ctl.rep[c] = token
    if clock and clock.run then
      pcall(clock.run, function()
        clock.sleep(REPEAT_WAIT)
        local held = REPEAT_WAIT
        while ctl.rep[c] == token do
          step_once(c, p, d)
          local wait = repeat_every(held)
          clock.sleep(wait)
          held = held + wait
        end
      end)
    end
    return
  end
  if c.fn == "hold" then
    if z == 1 then
      ctl.prev[c] = raw(p)
      set_raw(p, 1)
    elseif ctl.prev[c] then
      -- an on/off param is off again, others go back to where they were
      set_raw(p, p.t == T.binary and 0 or ctl.prev[c])
      ctl.prev[c] = nil
    end
    return
  end
  if z == 0 then return end
  if c.fn == "toggle" then set_raw(p, raw(p) >= 0.5 and 0 or 1)
  elseif c.fn == "trigger" then p:set(1)
  elseif c.fn == "next" then
    if p.t == T.option then p:set(p.selected % p.count + 1)
    else p:set(p.value >= p.max and p.min or p.value + 1) end
  elseif c.fn == "set" then set_raw(p, c.value)
  elseif c.fn == "fader" then
    local lo, hi = c.lo or 0, c.hi or 1
    local to = lo + (hi - lo) * i / (#cells(c) - 1)
    local t = NB.time(c)
    if c.slew and c.cycle then
      -- it jumps to the key and cycles on from there, going up
      set_raw(p, to)
      ctl.cyc[c] = t - (hi > lo and (to - lo) / (hi - lo) or 0) / 2 * c.slew
    elseif c.slew then
      local m = ctl.move[c]
      ctl.move[c] = { to = to, pos = m and m.pos or raw(p), t = t }
    else
      ctl.move[c] = nil
      set_raw(p, to)
    end
  end
end

-- slew and cycle: a fader moves on its own. the time of a fader is in
-- seconds, or in beats of the norns clock, so it follows the tempo
function NB.time(c)
  if c.sync == "beat" then
    local ok, b = pcall(clock.get_beats)
    if ok and type(b) == "number" then return b end
  end
  return now()
end

function NB.move_tick()
  for _, part in ipairs(parts) do
    if part.controls then
      for _, c in ipairs(list(part.n)) do
        if c.fn == "fader" and c.slew and (c.cycle or ctl.move[c]) then
          local p = param_of(c)
          if allowed(p, "fader") then
            local lo, hi, t = c.lo or 0, c.hi or 1, NB.time(c)
            if c.cycle then
              -- a triangle: up in the first half of the cycle, down in the second.
              -- in beats it starts on a bar line
              if not ctl.cyc[c] then ctl.cyc[c] = c.sync == "beat" and 0 or t end
              local ph = ((t - ctl.cyc[c]) % c.slew) / c.slew
              local x = ph < 0.5 and ph * 2 or 2 - ph * 2
              set_raw(p, lo + (hi - lo) * x)
            else
              -- the whole fader, low to high, takes the slew time
              local m = ctl.move[c]
              local dt = math.max(t - m.t, 0)
              m.t = t
              local d = math.abs(hi - lo) / c.slew * dt
              if m.pos < m.to then m.pos = math.min(m.pos + d, m.to) else m.pos = math.max(m.pos - d, m.to) end
              set_raw(p, m.pos)
              if m.pos == m.to then ctl.move[c] = nil end
            end
          end
        end
      end
    end
  end
end

-- the times slew can have: seconds, and beats (a bar is 4)
NB.SECS = {}
for i = 1, 10 do NB.SECS[#NB.SECS + 1] = i / 10 end
for i = 3, 20 do NB.SECS[#NB.SECS + 1] = i / 2 end
for i = 3, 12 do NB.SECS[#NB.SECS + 1] = i * 5 end
for i = 3, 10 do NB.SECS[#NB.SECS + 1] = i * 30 end
NB.BEATS = { 0.25, 0.5, 1, 2, 4, 8, 16, 32, 64, 128, 256 }

function NB.slew_text(c)
  local v = c.slew
  if not v then return "off" end
  if c.sync == "beat" then
    local notes = { [0.25] = "1/16", [0.5] = "1/8", [1] = "1/4", [2] = "1/2" }
    return notes[v] or (v / 4 == 1 and "1 bar" or string.format("%g", v / 4) .. " bars")
  end
  local t = v < 60 and (string.format("%g", util.round(v, 0.01)) .. " s")
    or (string.format("%g", util.round(v / 60, 0.01)) .. " min")
  if c.cycle then t = t .. "  " .. string.format("%.3g", 1 / v) .. " Hz" end
  return t
end

-- E3 on slew: the next time in the list. fine (K3 held): a tenth of a step
function NB.change_slew(c, d, fine)
  local l = c.sync == "beat" and NB.BEATS or NB.SECS
  local v = c.slew
  if fine and v and c.sync ~= "beat" then
    local i = 1
    while l[i + 1] and l[i + 1] <= v do i = i + 1 end
    local gap = (l[i + 1] or l[i]) - l[i]
    if gap == 0 then gap = l[i] - l[i - 1] end
    c.slew = util.clamp(util.round(v + d * gap / 10, 0.001), l[1], l[#l])
  else
    -- off is before the first time
    local i = 0
    if v then
      i = 1
      while l[i + 1] and l[i + 1] <= v + 0.0001 do i = i + 1 end
      if d < 0 and l[i] < v - 0.0001 then i = i + 1 end
    end
    i = util.clamp(i + d, 0, #l)
    c.slew = i > 0 and l[i] or nil
  end
  ctl.move[c], ctl.cyc[c] = nil, nil
end

-- the levels of a grid in its led mode. idle: a key that only does
-- something when it is pressed
-- rest and dark: a step key at rest and at its end. smooth: varibright, all
-- 16 levels can be used
local function levels(n)
  local mode = led_cfg(n).mode
  local L
  if mode == 2 then L = { low = 0, mid = 15, high = 15, idle = 0, rest = 15, dark = 0, same = 15 }
  elseif mode == 1 then
    L = { low = STEP_LEVELS.low, mid = STEP_LEVELS.mid, high = STEP_LEVELS.high, idle = STEP_LEVELS.mid,
      rest = STEP_LEVELS.mid, dark = STEP_LEVELS.low, same = STEP_LEVELS.high }
  else
    L = { low = 4, mid = 9, high = 15, idle = 9, rest = 8, dark = 2, same = 12, smooth = true }
  end
  -- how much slower step pairs pulse. 0: steady
  L.pulse = led_cfg(n).pulse or 3
  return L
end

local function play_level(c, i, L)
  if c.fn == "notes" then return NB.notes_level(c, i, L) end
  local p = param_of(c)
  if not allowed(p, c.fn) then return L.low end
  local fn = c.fn
  if fn == "toggle" then return raw(p) >= 0.5 and L.high or L.low end
  if fn == "hold" then return ctl.pressed[c] and L.high or L.low end
  if fn == "step" then
    if ctl.pressed[c] == i + 1 then return L.high end
    -- a key at its end is steady dark. the others pulse, faster the closer
    -- the param is to their end
    local lo, hi = c.lo or 0, c.hi or 1
    local at = raw(p)
    if (i == 0 and at <= lo + 0.0005) or (i == 1 and at >= hi - 0.0005) then return L.dark end
    local part = util.clamp((at - lo) / (hi - lo), 0, 1)
    local close = i == 1 and part or 1 - part
    -- in the middle both keys pulse at one speed, together. steady: brighter
    local middle = part >= 0.47 and part <= 0.53
    if middle then close = 0.5 end
    if L.pulse == 0 then
      if middle then return L.smooth and 11 or L.high end
      return L.rest
    end
    local period = (1.6 - 1.3 * close) * L.pulse
    local phase = (now() % period) / period
    if L.smooth then return util.round(L.rest - (L.rest - L.dark) * (0.5 - 0.5 * math.cos(phase * 2 * math.pi))) end
    return phase < 0.5 and L.rest or L.dark
  end
  if fn == "fader" then
    -- below the range only the first key is lit, above it all of them
    local lo, hi = c.lo or 0, c.hi or 1
    local at = util.clamp((raw(p) - lo) / (hi - lo), 0, 1)
    local pos = at * (#cells(c) - 1)
    if L.smooth then
      -- brighter along the fader, and the key after it shows the part between
      local full = math.floor(pos)
      if i <= full then return util.round(4 + 11 * (i + 1) / (full + 1)) end
      if i == full + 1 then return util.round(2 + (pos - full) * 10) end
      return 2
    end
    return i <= util.round(pos) and L.high or L.low
  end
  if fn == "set" and math.abs(raw(p) - c.value) < step(p) / 2 then return L.high end
  return ctl.pressed[c] and L.high or L.idle
end

local function blink(kind, t)
  if kind == "slow" then return t % 1.2 < 0.6 end
  if kind == "fast" then return t % 0.4 < 0.2 end
  return true
end

local function draw_controls(part)
  local n = part.n
  local L = levels(n)
  local mono = led_cfg(n).mode == 2
  local t = now()
  local buf, used = blank(), {}
  local function put(x, y, v)
    if x >= 1 and y >= 1 and x <= part.win_w and y <= part.win_h then buf[x + (y - 1) * 16] = v end
  end
  local mapping = ctl.mapping[n]
  local want = ctl.want_end and ctl.want_end.n == n and ctl.want_end
  if mapping or want then
    for x = 1, part.win_w do for y = 1, part.win_h do put(x, y, L.low) end end
  end
  for _, c in ipairs(list(n)) do
    for i, k in ipairs(cells(c)) do
      used[k[1] + (k[2] - 1) * 16] = true
      if c.fn == "notes" then
        put(k[1], k[2], NB.notes_level(c, i - 1, L, mapping))
      elseif mapping then
        local look = MAP_LOOK[c.fn]
        put(k[1], k[2], blink(look[2], t) and (mono and 15 or L[look[1]]) or 0)
      else
        put(k[1], k[2], play_level(c, i - 1, L))
      end
    end
  end
  local w = mapping and ctl.waiting and ctl.waiting.n == n and ctl.waiting
  if w then
    for _, k in ipairs(cells(w)) do put(k[1], k[2], blink("fast", t) and L.high or 0) end
  end
  local wn = mapping and ctl.want_notes and ctl.want_notes.n == n and ctl.want_notes
  if wn then
    -- the top right key can be any key above and to the right of the root
    for x = wn.x, part.win_w do
      for y = 1, wn.y do put(x, y, L.mid) end
    end
    put(wn.x, wn.y, blink("fast", t) and L.high or 0)
  end
  if want then
    -- the end key can be any free key in the row or the column of the first key
    -- the up key of a step pair is a free key next to it
    local c = want.c
    for x = 1, part.win_w do
      local d = math.abs(x - c.x)
      if not used[x + (c.y - 1) * 16] and ((want.kind == "step") == (d == 1)) then put(x, c.y, L.mid) end
    end
    for y = 1, part.win_h do
      local d = math.abs(y - c.y)
      if not used[c.x + (y - 1) * 16] and ((want.kind == "step") == (d == 1)) then put(c.x, y, L.mid) end
    end
    put(c.x, c.y, blink("fast", t) and L.high or 0)
  end
  part.buf = buf
  part:refresh()
end

local function draw_all()
  for _, p in ipairs(parts) do
    if p.controls then draw_controls(p) end
  end
end

local function draw_part(n)
  for _, p in ipairs(parts) do
    if p.n == n and p.controls then draw_controls(p) end
  end
end

-- x, y: a new first key
-- a fader, or a step pair (kind "step"), from the first key of c to x2, y2
local function make_fader(n, c, x2, y2, kind)
  kind = kind or "fader"
  if c.id and not allowed(param_of(c), kind) then return end
  if c.fn ~= kind then c.lo, c.hi, c.size, c.slew, c.sync, c.cycle = nil, nil, nil, nil, nil, nil end
  if ctl.prev[c] then play(c, 0, 0) end
  c.x2, c.y2, c.fn = x2, y2, kind
  remove_controls(n, (covered(n, cells(c), c)))
  ctl.want_end, ctl.sel[n] = nil, c
  save_controls()
end

-- the notes of a part are made, or moved with their settings. mappings under
-- them are replaced
local function make_notes(n, x, y, x2, y2)
  local c = notes_of(n)
  if c then
    notes_off(c)
    c.x, c.y, c.x2, c.y2 = x, y, x2, y2
  else
    c = NB.new_notes(x, y, x2, y2)
    local l = list(n)
    l[#l + 1] = c
  end
  remove_controls(n, (covered(n, cells(c), c)))
  ctl.want_notes, ctl.waiting, ctl.last[n] = nil, nil, c
  save_controls()
  draw_part(n)
  redraw_menu()
end

-- every mapping of a grid, for this script and layout
local function clear_all(n)
  local l = list(n)
  for i = #l, 1, -1 do
    local c = l[i]
    ctl.rep[c] = nil
    if ctl.prev[c] then play(c, 0, 0) end
  end
  remove_controls(n, (function() local t = {} for _, c in ipairs(l) do t[c] = true end return t end)())
  if ctl.want_end and ctl.want_end.n == n then ctl.want_end = nil end
  ctl.last[n] = nil
  save_controls()
  draw_part(n)
end

local function clear_control(n, c)
  ctl.rep[c] = nil
  remove_controls(n, { [c] = true })
  if ctl.want_end and ctl.want_end.c == c then ctl.want_end = nil end
  if ctl.prev[c] then play(c, 0, 0) end
  save_controls()
  draw_part(n)
end

---------------------------------------------------------------- notes in PARAMS

-- the settings of the notes of each part are params of the running script, in
-- the group "kollektiv notes". params can't be taken away, so the rows of a
-- part without notes are hidden. PSETs don't save them: kollektiv saves them
-- with the mappings. np.voices: what the voice param offers, np.added: the
-- params of nb voices that kollektiv added itself
do
local NOTES_ROWS = { "voice", "midi", "ch", "scale", "root", "oct", "rowstep", "high", "low", "spread" }

local function pid(n, name) return "kollektiv_p" .. n .. "_" .. name end

local function ps() return rawget(_G, "params") end

local function has_param(id)
  local p = ps()
  return p and p.lookup and p.lookup[id] ~= nil
end

-- the index in the voice list: MIDI ports first, then nb voices
local function voice_index(c)
  for i, x in ipairs(np.voices) do if x.key == c.voice then return i end end
  return 1
end

local function voices_file()
  local f = script_file()
  return f and f:gsub("%.lua$", ".voices.lua")
end

function save_voices()
  local f, p = voices_file(), ps()
  if not (f and p and next(np.added)) then return end
  local t = {}
  for id in pairs(np.added) do
    local q = p.lookup[id] and p:lookup_param(id)
    if q and q.t ~= 0 and q.t ~= 6 and q.t ~= 7 then
      local ok, v = pcall(q.get, q)
      if ok and (type(v) == "number" or type(v) == "string") then t[id] = v end
    end
  end
  save_table(f, t)
end

local function load_voices()
  local f, p = voices_file(), ps()
  local t = f and load_table(f)
  if type(t) ~= "table" or not p then return end
  for id, v in pairs(t) do
    if np.added[id] and p.lookup[id] then
      local ok, err = pcall(p.set, p, id, v)
      if not ok then print("kollektiv: voice setting " .. id .. ": " .. tostring(err)) end
    end
  end
end

local function rebuild_params_menu()
  if _menu and _menu.rebuild_params then pcall(_menu.rebuild_params) end
end

-- the nb voices the notes of this layout use are counted, and the rows of
-- PARAMS show the notes as they are
function sync_notes()
  local p = ps()
  -- which voice each notes uses now
  ctl.using = ctl.using or {}
  local want = {}
  for n = 1, PORTS do
    local pc = cfg and parts[n] and part_cfg(n)
    local c = pc and pc.controls and notes_of(n) or nil
    local name = c and NB.voice_name(c)
    if name then want[c] = name end
  end
  for c, name in pairs(ctl.using) do
    if want[c] ~= name then
      ctl.using[c] = nil
      NB.count(name, -1)
    end
  end
  for c, name in pairs(want) do
    if ctl.using[c] ~= name then
      ctl.using[c] = name
      NB.count(name, 1)
    end
  end
  if not (np.on and p and p.lookup) then return end
  ctl.syncing = true
  local any = false
  for n = 1, PORTS do
    local pc = parts[n] and part_cfg(n)
    local c = pc and pc.controls and notes_of(n) or nil
    any = any or c ~= nil
    local show = c ~= nil
    if has_param(pid(n, "sep")) then
      if show then p:show(pid(n, "sep")) else p:hide(pid(n, "sep")) end
      for _, r in ipairs(NOTES_ROWS) do
        local id = pid(n, r)
        local vis = show and not (r == "ch" and (c.port or 0) == 0)
        if vis then p:show(id) else p:hide(id) end
      end
      if c then
        local vals = { voice = voice_index(c), midi = (c.port or 0) + 1, ch = c.ch, scale = c.scale, root = c.root + 1, oct = c.oct,
          rowstep = c.rowstep, high = c.high, low = c.low, spread = c.spread }
        for _, r in ipairs(NOTES_ROWS) do
          local ok, err = pcall(p.set, p, pid(n, r), vals[r], true)
          if not ok then print("kollektiv: " .. r .. ": " .. tostring(err)) end
        end
      end
    end
  end
  if any then p:show("kollektiv_notes") else p:hide("kollektiv_notes") end
  ctl.syncing = nil
  -- the PARAMS menu is only rebuilt when rows are shown or hidden
  local shown = {}
  for n = 1, PORTS do
    shown[#shown + 1] = has_param(pid(n, "ch")) and tostring(p:visible(pid(n, "ch"))) .. tostring(p:visible(pid(n, "voice"))) or ""
  end
  shown = table.concat(shown, ",")
  if shown ~= np.shown then
    np.shown = shown
    rebuild_params_menu()
  end
end

-- a row of PARAMS is changed: by hand, by a mapping or by MIDI
local function notes_param(n, r, v)
  if ctl.syncing then return end
  local c = notes_of(n)
  if not c then return end
  notes_off(c)
  if r == "voice" then
    local x = np.voices[v]
    if not x then return end
    c.voice = x.key
  elseif r == "midi" then c.port = v - 1
  elseif r == "root" then c.root = v - 1
  else
    c[r] = v
    -- low is never above high
    if r == "high" and c.low > v then c.low = v end
    if r == "low" and c.high < v then c.high = v end
  end
  if r == "voice" or r == "midi" or r == "high" or r == "low" then sync_notes() end
  -- a step pair or MIDI can change a setting many times a second: it is
  -- saved once it has been still for a second
  np.dirty = (np.dirty or 0) + 1
  local mark = np.dirty
  if clock and clock.run and pcall(clock.run, function()
    clock.sleep(1)
    if np.dirty == mark then save_controls() end
  end) then
  else
    save_controls()
  end
  draw_part(n)
end

-- the params of nb voices that nobody has added yet. nb marks its params
-- with nb_sentinel_param, so they are only added once
local function add_voice_params()
  local p = ps()
  if has_param("nb_sentinel_param") then return end
  local names = NB.names()
  if #names == 0 then return end
  local before = #p.params
  for _, name in ipairs(names) do NB.call(NB.player(name), "add_params") end
  for i = before + 1, #p.params do
    local q = p.params[i]
    if q.id then
      np.added[q.id] = true
      p:set_save(i, false)
    end
  end
  p:add_binary("nb_sentinel_param", "nb_sentinel_param")
  p:hide("nb_sentinel_param")
  load_voices()
end

function add_notes_params()
  local p = ps()
  if not (p and p.add_group and p.lookup) then return end
  -- the same params again (a script that is started twice without clearing)
  if has_param("kollektiv_notes") then
    np.on = true
    sync_notes()
    return
  end
  np.on, np.added = false, {}
  -- a group of the script that was left open would take these in
  if (p.group or 0) > 0 then
    klog("a group of the script was left open:", p.group)
    p.group = 0
  end
  np.voices = { {} }
  local names, ports = { "off" }, { "off" }
  local m = rawget(_G, "midi")
  for i = 1, 16 do
    local nm = m and m.vports and m.vports[i] and m.vports[i].name or "none"
    ports[i + 1] = i .. ": " .. tostring(nm)
  end
  for _, name in ipairs(NB.names()) do
    np.voices[#np.voices + 1] = { key = "nb:" .. name }
    names[#names + 1] = name
  end
  -- a voice that is saved but not installed now is kept
  for n = 1, PORTS do
    for _, grids in pairs(ctl.maps) do
      for _, c in ipairs(grids[n] or {}) do
        local name = c.fn == "notes" and NB.voice_name(c)
        if name and not tabutil.contains(names, name) and not tabutil.contains(names, name .. " (missing)") then
          np.voices[#np.voices + 1] = { key = c.voice }
          names[#names + 1] = name .. " (missing)"
        end
      end
    end
  end
  local scales = {}
  for i, sc in ipairs(SCALES) do scales[i] = sc[1] end
  p:add_group("kollektiv_notes", "kollektiv notes", PORTS * (#NOTES_ROWS + 1))
  for n = 1, PORTS do
    p:add_separator(pid(n, "sep"), "grid " .. n .. " notes")
    p:add_option(pid(n, "voice"), "voice", names, 1)
    p:add_option(pid(n, "midi"), "midi out", ports, 2)
    p:add_number(pid(n, "ch"), "channel", 1, 16, 1)
    p:add_option(pid(n, "scale"), "scale", scales, SCALES.dorian)
    p:add_option(pid(n, "root"), "root", NOTE_NAMES, 1)
    p:add_number(pid(n, "oct"), "octave", -2, 8, 3)
    p:add_option(pid(n, "rowstep"), "row step", ROW_STEPS, 3)
    p:add_number(pid(n, "high"), "high", 1, 127, 110)
    p:add_number(pid(n, "low"), "low", 1, 127, 60)
    p:add_number(pid(n, "spread"), "spread", 0, 100, 0, function(q) return q:get() .. " %" end)
    p:set_save(pid(n, "sep"), false)
    for _, r in ipairs(NOTES_ROWS) do
      local id = pid(n, r)
      p:set_save(id, false)
      p:set_action(id, function(v) notes_param(n, r, v) end)
    end
  end
  p:set_save("kollektiv_notes", false)
  np.on = true
  add_voice_params()
  sync_notes()
end

end

-- the kind of control that waits: nil (one key), "step" or "fader"
local function waiting_kind(w)
  if w.c then return w.c.x2 and w.c.fn or nil end
  return w.kind
end

-- what is in the way of mapping p to what waits, or nil
local function misfit(w, p)
  if #fns_for(p) == 0 then return "can't map" end
  local kind = waiting_kind(w)
  if kind and not allowed(p, kind) then return "no " .. kind end
end

-- what waits gets the param p
local function map_waiting(p)
  local w = ctl.waiting
  if not (w and part_cfg(w.n) and part_cfg(w.n).controls) then return end
  local index = index_of(p)
  if not index or misfit(w, p) then return end
  local n, l = w.n, list(w.n)
  local c = w.c
  if not (c and tabutil.contains(l, c)) then
    c = { x = w.x, y = w.y, x2 = w.x2, y2 = w.y2, fn = w.kind }
    l[#l + 1] = c
  end
  local same = c.id == p.id and (c.index == nil or c.index == index)
  if not same then c.lo, c.hi = nil, nil end
  c.id, c.index, c.value = p.id, index, raw(p)
  if not c.x2 and (not same or not allowed(p, c.fn)) then c.fn = default_fn(p) end
  remove_controls(n, (covered(n, cells(c), c)))
  ctl.sel[n], ctl.sel_key, ctl.waiting, ctl.last[n] = c, nil, nil, c
  save_controls()
  draw_part(n)
  redraw_menu()
end

-- the params menu turned a param
local function learn_param(p)
  local w = ctl.waiting
  if ctl.playing or not (w and ctl.mapping[w.n]) then return end
  map_waiting(p)
end

-- what a turn by hand calls. params that a script changes don't count
local function wrap_params()
  for _, name in ipairs { "number", "option", "control", "taper", "binary" } do
    local ok, class = pcall(require, "core/params/" .. name)
    if ok and type(class) == "table" and class.delta then
      local delta = class.delta
      class.delta = function(self, ...)
        local r = table.pack(delta(self, ...))
        if ctl.waiting then
          local fine, err = pcall(learn_param, self)
          if not fine then print("kollektiv: map: " .. tostring(err)) end
        end
        return table.unpack(r, 1, r.n)
      end
    end
  end
  -- a trigger can't be turned: it is pressed in the params menu
  local ok, trig = pcall(require, "core/params/trigger")
  if ok and type(trig) == "table" and trig.set then
    local set = trig.set
    trig.set = function(self, ...)
      local r = table.pack(set(self, ...))
      if ctl.waiting and _menu and _menu.mode then pcall(learn_param, self) end
      return table.unpack(r, 1, r.n)
    end
  end
end

-- the controls page is open, and the norns menu is on the screen
local mapping_rows

local function editing(n)
  local page = menu.shown and _menu.mode ~= false and menu.pages[#menu.pages]
  return page and page.controls == n
end

-- same row or same column, but not the same key
local function in_line(ax, ay, bx, by) return (ax == bx) ~= (ay == by) end

local start_ticks
local function ctl_key(part, x, y, z)
  local n = part.n
  start_ticks()
  local k = n * 1000 + x + (y - 1) * 16
  if z == 0 then
    -- the release goes to the control the press went to
    local h = ctl.held[k]
    ctl.held[k] = nil
    if h then play(h[1], h[2], 0) end
    draw_controls(part)
    return
  end
  -- the page waits for the end key of a fader or the up key of a step pair
  local want = ctl.want_end
  if want and want.n == n then
    local c = want.c
    local d = math.abs(x - c.x) + math.abs(y - c.y)
    if in_line(x, y, c.x, c.y) and ((want.kind == "step") == (d == 1)) then
      local _, keys = covered(n, cells { x = c.x, y = c.y, x2 = x, y2 = y }, c)
      if keys > 0 then want.confirm = { x2 = x, y2 = y, keys = keys }
      else make_fader(n, c, x, y, want.kind) end
      redraw_menu()
    end
    draw_controls(part)
    return
  end
  if ctl.mapping[n] then
    -- the notes wait for their top right key: above and to the right of the root
    local wn = ctl.want_notes
    if wn and wn.n == n then
      if x >= wn.x and y <= wn.y then
        local _, keys = covered(n, cells(NB.new_notes(wn.x, wn.y, x, y)), notes_of(n))
        if keys > 0 then wn.confirm = { x2 = x, y2 = y, keys = keys }
        else make_notes(n, wn.x, wn.y, x, y) end
      end
      draw_controls(part)
      redraw_menu()
      return
    end
    local w = ctl.waiting
    w = w and w.n == n and w or nil
    if w and w.x == x and w.y == y then return end
    -- a second key for a new key that waits: next to it a step pair,
    -- further along its row or column a fader. a mapped key never changes
    -- by pressing others
    if w and not w.c and not w.x2 and in_line(x, y, w.x, w.y) then
      w.x2, w.y2 = x, y
      w.kind = math.abs(x - w.x) + math.abs(y - w.y) == 1 and "step" or "fader"
      draw_controls(part)
      redraw_menu()
      return
    end
    -- a key of the notes can be the root of new notes, or a key of its own
    local c = control_at(n, x, y, true)
    ctl.sel[n], ctl.sel_key = c, nil
    ctl.waiting = { n = n, c = c, x = c and c.x or x, y = c and c.y or y, x2 = c and c.x2, y2 = c and c.y2 }
    if editing(n) then
      local page = menu.pages[#menu.pages]
      page.group, page.pos = nil, 1
    end
    draw_controls(part)
    redraw_menu()
    return
  end
  if editing(n) then
    local c, i = control_at(n, x, y)
    -- the key that is edited plays, so a function can be tried on the page.
    -- playing never changes a mapping
    if c and c == ctl.sel[n] then
      ctl.held[k] = { c, i }
      play(c, i, 1)
      draw_controls(part)
      redraw_menu()
      return
    end
    -- a function that was picked for the key before is not given
    if c ~= ctl.sel[n] then menu.pages[#menu.pages].pick = nil end
    ctl.sel[n] = c
    ctl.sel_key = not c and { n = n, x = x, y = y } or nil
    draw_controls(part)
    redraw_menu()
    return
  end
  local c, i = control_at(n, x, y)
  if c then
    ctl.held[k] = { c, i }
    play(c, i, 1)
  end
  draw_controls(part)
end

local function set_mapping(n, on)
  ctl.mapping[n] = on or nil
  if ctl.waiting and ctl.waiting.n == n then ctl.waiting = nil end
  if ctl.want_end and ctl.want_end.n == n then ctl.want_end = nil end
  if ctl.want_notes and ctl.want_notes.n == n then ctl.want_notes = nil end
  if on then ctl.last[n] = nil end
  draw_part(n)
end

function start_ticks()
  -- a clock that was stopped without the cleanup hook (Verdandi's plugin
  -- clears the clocks at its start without it) is started again
  if ctl.ticker and type(clock) == "table" and type(clock.threads) == "table" and not clock.threads[ctl.ticker] then
    klog("the LED clock had stopped: started again")
    ctl.ticker = nil
  end
  if ctl.ticker or not (clock and clock.run) then return end
  local ok, id = pcall(clock.run, function()
    local draw = false
    while true do
      clock.sleep(1 / 30)
      local ok, err = pcall(NB.move_tick)
      if not ok then print("kollektiv: slew: " .. tostring(err)) end
      draw = not draw
      if draw then
        ok, err = pcall(draw_all)
        if not ok then print("kollektiv: controls: " .. tostring(err)) end
      end
    end
  end)
  if ok then ctl.ticker = id else print("kollektiv: no clock for controls: " .. tostring(id)) end
end

---------------------------------------------------------------- keys

local function send_key(p, x, y, s)
  if p.controls then return ctl_key(p, x, y, s) end
  return orig.key(p.id, x, y, s)
end

local function release_keys(part)
  for k, h in pairs(held) do
    if part == nil or h[1] == part then
      held[k] = nil
      local ok, err = pcall(send_key, h[1], h[2], h[3], 0)
      if not ok then print("kollektiv: key release: " .. tostring(err)) end
    end
  end
end

local function on_key(id, x, y, s)
  if not (src and id == src.id) then return orig.key(id, x, y, s) end
  local k = x + y * 16
  if s == 0 then
    -- a release always goes where the press went
    local h = held[k]
    held[k] = nil
    if h then send_key(h[1], h[2], h[3], 0) end
    return
  end
  for _, p in ipairs(parts) do
    if p:contains(x, y) then
      local lx, ly = p:from_grid(x, y)
      held[k] = { p, lx, ly }
      return send_key(p, lx, ly, s)
    end
  end
end

local function on_tilt(id, ...)
  if not (src and id == src.id) then return orig.tilt(id, ...) end
  for _, p in ipairs(parts) do
    if not p.controls then orig.tilt(p.id, ...) end
  end
end

Part.rotation = function(self, val)
  val = whole(val, 0, 3)
  if not val or val == self.script_rot then return end
  release_keys(self)
  self.script_rot = val
  self.buf = blank()
  self:resize()
  self:refresh()
  grid.update_devices()
end

---------------------------------------------------------------- ports

-- the port names as they are without the split. ports that were changed by
-- somebody else in the meantime are left alone
local function names_without_split()
  local t, seen = {}, {}
  for i = 1, PORTS do
    local nm = grid.vports[i].name
    if override[i] and override[i].set == nm then nm = override[i].pre end
    if is_part_name(nm) then nm = "none" end
    if nm ~= "none" and seen[nm] then nm = "none" end
    seen[nm] = true
    t[i] = nm
  end
  return t
end

local function release_ports()
  local t = names_without_split()
  for i = 1, PORTS do grid.vports[i].name = t[i] end
  override = {}
end

-- the virtual grid of Verdandi is closed: it must not keep a port
local function forget(name)
  klog("virtual grid closed", name)
  local found = false
  for i = 1, PORTS do
    if grid.vports[i].name == name then grid.vports[i].name, found = "none", true end
    local o = override[i]
    if o and o.pre == name then o.pre = "none" end
    if o and o.set == name then override[i] = nil end
  end
  if found then orig.update_devices() end
end

-- put the parts on their ports. another grid that was there moves to the
-- next free port, and gets its old port back when the split ends
local function claim_ports()
  release_ports()
  local pre, now, moved = {}, {}, {}
  for i = 1, PORTS do
    pre[i] = grid.vports[i].name
    now[i] = pre[i] == src.name and "none" or pre[i]
  end
  for n in ipairs(parts) do
    local port = part_cfg(n).port
    if port > 0 then
      if now[port] ~= "none" then moved[#moved + 1] = now[port] end
      now[port] = part_name(n)
    end
  end
  for _, nm in ipairs(moved) do
    for i = 1, PORTS do
      if now[i] == "none" then now[i] = nm break end
    end
  end
  for i = 1, PORTS do
    if now[i] ~= pre[i] then
      grid.vports[i].name = now[i]
      override[i] = { set = now[i], pre = pre[i] }
    end
  end
  orig.update_devices()
  klog("ports claimed:", ports_text())
  -- a grid that was moved to a port nobody uses would keep its old picture
  for _, d in pairs(grid.devices) do
    for _, nm in ipairs(moved) do
      if d.name == nm and not (d.port and grid.vports[d.port].key) then
        d:all(0)
        d:refresh()
      end
    end
  end
end

---------------------------------------------------------------- split on, off

local function announce(which, dev)
  if type(grid[which]) ~= "function" then return end
  local ok, err = pcall(grid[which], dev)
  if not ok then print("kollektiv: grid." .. which .. ": " .. tostring(err)) end
end

local function remove_device(id)
  local g = grid.devices[id]
  if not g then return end
  local vp = g.port and grid.vports[g.port]
  if vp and vp.remove then
    local ok, err = pcall(vp.remove)
    if not ok then print("kollektiv: remove: " .. tostring(err)) end
  end
  announce("remove", g)
  grid.devices[id] = nil
end

-- what is drawn on every port. it is handed to the part that gets the port,
-- so a script that only draws when something changes doesn't go dark
local function take_pictures()
  local t = {}
  for n, p in ipairs(parts) do
    local port = port_of(n)
    if port > 0 then
      t[port] = { buf = p.buf, cols = p.cols, rows = p.rows, script_rot = p.script_rot }
    end
  end
  return t
end

local function give_picture(p, pic, port)
  p.script_rot = pic and pic.script_rot or 0
  p:resize(port)
  local fits = pic and pic.cols == p.cols and pic.rows == p.rows
  p.buf = fits and pic.buf or blank()
end

local function make_parts(pictures)
  for n, area in ipairs(layout().parts) do
    parts[n] = new_part(n, area)
    if pictures then give_picture(parts[n], pictures[part_cfg(n).port], part_cfg(n).port) end
    -- scripts don't see a part that maps controls
    if not parts[n].controls then grid.devices[parts[n].id] = parts[n] end
  end
  claim_ports()
  for _, p in ipairs(parts) do
    if p.controls then draw_controls(p) else p:refresh() end
  end
  for _, p in ipairs(parts) do
    if not p.controls then announce("add", p) end
  end
  sync_notes()
end

local function drop_parts()
  release_keys()
  all_notes_off()
  local old = parts
  for _, p in ipairs(old) do remove_device(p.id) end
  parts = {}
  sync_notes()
end

local function dark()
  src.shown = blank()
  _norns.grid_all_led(src.dev, 0, false)
  _norns.monome_refresh(src.dev)
end

-- pictures: what the parts showed on the grid that was split before, if any
-- the brightness of the whole real grid, in %, from the grid's own setting
local function bright_key() return src and src.name or cfg.uses end
local function brightness() return cfg.bright[bright_key()] or 100 end

local function set_intensity(dev, pct)
  if not (dev and _norns.monome_intensity) then return end
  local ok, err = pcall(_norns.monome_intensity, dev, util.round(pct * 15 / 100))
  if not ok then print("kollektiv: brightness: " .. tostring(err)) end
end

local function start_split(id, serial, name, dev, pictures)
  local keys = split_size(name, dev)
  src = { id = id, serial = serial, name = name .. " " .. serial, plain_name = name,
    dev = dev, size = keys }
  _norns.grid_set_rotation(dev, 0)
  set_intensity(dev, brightness())
  dark()
  make_parts(pictures)
  print("kollektiv: " .. src.name .. " is split, " .. layout().name)
  klog("split", id, src.name, layout().id)
end

-- gone: the grid was unplugged, so nothing may be written to it
local function end_split(gone)
  if not src then return end
  klog("split ends", src.id, src.name, gone and "(unplugged)" or "")
  src.gone = gone
  drop_parts()
  if not gone then
    dark()
    -- the grid goes back to norns at full brightness
    set_intensity(src.dev, 100)
  end
  local s = src
  src = nil
  release_ports()
  orig.update_devices()
  return s
end

-- split the grid that the settings ask for, and only that one
local function update_split(pictures)
  local target = cfg.split and find_target() or nil
  klog("update: wanted", cfg.split and cfg.uses or "off", "target", target and (target.id .. " " .. tostring(target.name)) or "none",
    "split now", src and src.id or "none")
  if src and target ~= src then
    local s = end_split(false)
    klog("whole grid back to norns", s.id, s.name)
    orig.add(s.id, s.serial, s.plain_name, s.dev)
    -- scripts look at port 1: a whole grid must not end up behind an empty one
    if not target and grid.vports[1].name == "none" then
      for i = 2, PORTS do
        if grid.vports[i].name == s.name then grid.vports[i].name = "none" end
      end
      grid.vports[1].name = s.name
      orig.update_devices()
      announce("add", grid.devices[s.id])
    end
    klog("ports:", ports_text())
  end
  if target and not src then
    local d = grid.devices[target.id]
    -- Verdandi gives the ports back that its own grid has taken
    if is_virtual(d.name) then orig.remove(target.id) else remove_device(target.id) end
    -- the name of a device is "<name> <serial>"
    start_split(target.id, d.serial, d.name:sub(1, #d.name - #d.serial - 1), d.dev, pictures)
  end
end

-- uses: nil turns the split off
local function set_share(uses)
  if uses == (cfg.split and cfg.uses or nil) then return end
  klog("menu: kollektiv set to", uses or "off")
  cfg.split = uses ~= nil
  cfg.uses = uses or cfg.uses
  update_split()
end

-- a grid that was just added is split when it has stayed for a moment. the
-- Verdandi plug-in drops a grid that is written to right after it was added,
-- and finds it again half a second later, again and again (seen again with
-- 0.8.5, which split at once)
local SPLIT_WAIT = 0.5
local pending = nil

-- a script that looked for its grid before the split (ndls does it when its
-- file runs) is loaded again once, so it sees the parts. ctl.file_at: when
-- the file of the script ran (script_pre_init comes right after), ctl.loaded_at:
-- when it had started. a split while the script still loads waits for it to
-- be done. at most once in 10 s, so a grid that comes and goes can't load a
-- script again and again
function NB.do_reload()
  local st = norns.state and norns.state.script
  if type(st) ~= "string" or st == "" then return end
  local S = norns.script
  if not (S and S.load) then return end
  local t = now()
  if ctl.last_reload and t - ctl.last_reload < 10 then return end
  ctl.last_reload = t
  -- 2 s after the script started, when Verdandi loads no engine. a timer,
  -- as the menu does it: a load stops every clock, the one it runs in too
  local m = rawget(_G, "metro")
  local tm = m and m.init and m.init(function() end, 0.2, -1)
  if not tm then return end
  local began = now()
  tm.event = function()
    if norns.state.script ~= st then
      pcall(m.free, tm.id)
      return
    end
    if now() - began < 2 or (S.load_pending and now() - began < 10) then return end
    pcall(m.free, tm.id)
    klog("the script looked for its grid before the split: loaded again", st)
    print("kollektiv: " .. st .. " loaded again, so it sees the split grid")
    local ok, err = pcall(S.load, st)
    if not ok then print("kollektiv: " .. tostring(err)) end
  end
  tm:start()
end

function NB.reload_script()
  if not ctl.file_at then return end
  if not ctl.loaded_at or ctl.loaded_at < ctl.file_at then
    -- the script still loads: it is loaded again when it is done
    klog("split while the script loads: it will be loaded again")
    ctl.reload_wanted = true
  elseif now() - ctl.loaded_at <= 3 then
    NB.do_reload()
  end
end

local function split_pending()
  local p = pending
  pending = nil
  if not p then return end
  if cfg.split and not src and wanted(p.name .. " " .. p.serial, split_size(p.name, p.dev)) then
    klog("split now", p.id)
    start_split(p.id, p.serial, p.name, p.dev)
    NB.reload_script()
  else
    orig.add(p.id, p.serial, p.name, p.dev)
  end
  redraw_menu()
end

local function wait_for(p)
  pending = p
  local ok = clock and clock.run and pcall(clock.run, function()
    clock.sleep(SPLIT_WAIT)
    if pending == p then
      local fine, err = pcall(split_pending)
      if not fine then print("kollektiv: " .. tostring(err)) end
    end
  end)
  -- with no clock it can't wait
  if not ok then split_pending() end
end

---------------------------------------------------------------- changes in the menu

-- change: a function that changes cfg.layout or the ports and rotations of it
local function rebuild(change)
  if not src then return change() end
  local pictures = take_pictures()
  drop_parts()
  change()
  make_parts(pictures)
end

local function layout_now() return size() == 128 and cfg.layout128 or cfg.layout end

local function set_layout(i)
  if i == layout_now() then return end
  local small = size() == 128
  rebuild(function()
    if small then cfg.layout128 = i else cfg.layout = i end
  end)
end

local function ports_now()
  local t = {}
  for i in ipairs(layout().parts) do t[i] = port_of(i) end
  return t
end

-- start: the ports when the encoder began to turn. a port that is only
-- passed on the way to another one goes back to the part that had it
local function set_port(n, port, start)
  local before = ports_now()
  if port == before[n] then return end
  release_keys()
  local pictures = take_pictures()
  for i in ipairs(before) do part_cfg(i).port = start[i] end
  for i in ipairs(layout().parts) do
    if i ~= n and part_cfg(i).port == port and port > 0 then part_cfg(i).port = start[n] end
  end
  part_cfg(n).port = port
  if not src then return end
  for i, p in ipairs(parts) do give_picture(p, pictures[part_cfg(i).port], part_cfg(i).port) end
  claim_ports()
  for i, p in ipairs(parts) do
    if p.controls then draw_controls(p) else p:refresh() end
    if p.port and p.port ~= before[i] then announce("add", p) end
  end
end

-- v: a port, 0 for none or PORTS + 1 for map controls
local function set_target(n, v, start)
  local pc = part_cfg(n)
  if v == PORTS + 1 then
    if pc.controls then return end
    rebuild(function()
      for i in ipairs(start) do part_cfg(i).port = start[i] end
      pc.port, pc.controls = 0, true
    end)
  elseif pc.controls then
    if ctl.waiting and ctl.waiting.n == n then ctl.waiting = nil end
    ctl.mapping[n], ctl.want_end = nil, nil
    rebuild(function() pc.port, pc.controls = 0, false end)
    set_port(n, v, start)
  else
    set_port(n, v, start)
  end
end

-- the size of a part can have changed
local function refit(p)
  local cols, rows = p.cols, p.rows
  p:resize()
  local changed = p.cols ~= cols or p.rows ~= rows
  if p.controls then return draw_controls(p) end
  if changed then p.buf = blank() end
  p:refresh()
  if changed then
    orig.update_devices()
    announce("add", p)
  end
end

local function set_rotation(n, rot)
  if parts[n] then release_keys(parts[n]) end
  part_cfg(n).rot = rot
  if parts[n] then refit(parts[n]) end
end

local function set_as(n, as)
  local view = cfg.views[port_of(n) + 1]
  if view.as == as then return end
  if parts[n] then release_keys(parts[n]) end
  view.as = as
  if parts[n] then refit(parts[n]) end
end

-- keys that are held stay held for the script: one can be held on one page
-- while another one is pressed on the next
local function set_page(p, page)
  pages[p.view_port] = page
  p:refresh()
end

local function next_page(port)
  for _, p in ipairs(parts) do
    if p.view_port == port and p.pages > 1 then set_page(p, p:page() % p.pages + 1) end
  end
end

local function set_led(n, name, v)
  led_cfg(n)[name] = v
  if parts[n] and parts[n].controls then draw_controls(parts[n])
  elseif parts[n] then parts[n]:refresh() end
end

---------------------------------------------------------------- presets

-- a preset has the layout with its ports and rotations, all led settings and
-- the sizes scripts are told. the page buttons are the same in all of them

local function load_presets()
  local list = {}
  local t = load_table("presets.lua")
  if not t then
    -- keep a file that can't be read instead of writing over it
    if util.file_exists(data_path("presets.lua")) then
      os.remove(data_path("presets.damaged"))
      os.rename(data_path("presets.lua"), data_path("presets.damaged"))
      print("kollektiv: presets.lua can't be read, kept as presets.damaged")
    end
    return list
  end
  for _, s in ipairs(t) do
    if type(s) == "table" and layout_index(s.layout) then
      local d = default_config()
      read_parts(d.parts[s.layout], s.parts)
      local leds, as = default_leds(), {}
      read_leds(leds, s.leds)
      for i = 1, PORTS + 1 do
        local v = type(s.as) == "table" and s.as[i]
        as[i] = (v == 128 or v == 256) and v or 0
      end
      list[#list + 1] = { name = tostring(s.name or "preset"), layout = s.layout,
        parts = d.parts[s.layout], leds = leds, as = as }
    end
  end
  return list
end

local function free_name(name, but)
  name = name:gsub("^%s+", ""):gsub("%s+$", "")
  if name == "" then name = "preset" end
  local function taken(s)
    for i, p in ipairs(presets) do if i ~= but and p.name == s then return true end end
  end
  local try, n = name, 2
  while taken(try) do try, n = name .. " " .. n, n + 1 end
  return try
end

local function current_as_preset(name)
  local d = default_config()
  local id = layout().id
  for n, p in ipairs(d.parts[id]) do
    p.port, p.rot, p.controls = port_of(n), part_cfg(n).rot, part_cfg(n).controls
  end
  local leds, as = default_leds(), {}
  read_leds(leds, grid_leds())
  for i, v in ipairs(cfg.views) do as[i] = v.as end
  return { name = name, layout = id, parts = d.parts[id], leds = leds, as = as }
end

-- returns what the menu says about it
local function apply_preset(p)
  local i = layout_index(p.layout)
  local needs = LAYOUTS[i].size or 256
  if needs ~= size() then return "needs a " .. needs end
  rebuild(function()
    if needs == 256 then cfg.layout = i else cfg.layout128 = i end
    for n, c in ipairs(cfg.parts[p.layout]) do
      c.port, c.rot, c.controls = p.parts[n].port, p.parts[n].rot, p.parts[n].controls == true
    end
    read_leds(grid_leds(), p.leds)
    for i, v in ipairs(cfg.views) do v.as = p.as[i] end
  end)
  return "loaded"
end

---------------------------------------------------------------- page buttons

local function same_button(a, b)
  return a and a.dev == b.dev and a.kind == b.kind and a.ch == b.ch and a.num == b.num
end

local function page_button(id, data)
  local status = data[1] and data[1] & 0xf0
  local kind = status == 0xb0 and "cc" or status == 0x90 and "note"
  -- a press only: letting go is a note off, or a value of 0
  if not kind or (data[3] or 0) == 0 then return end
  local dev = midi.devices[id]
  local b = { dev = dev and dev.name or "", kind = kind, ch = (data[1] & 0x0f) + 1, num = data[2] }
  if learn then
    cfg.views[learn + 1].button = b
    learn = nil
    save_config()
    redraw_menu()
    return
  end
  local hit = false
  for port = 1, PORTS do
    if same_button(cfg.views[port + 1].button, b) then
      next_page(port)
      hit = true
    end
  end
  if hit then redraw_menu() end
end

-- scripts get everything too. the message that is learned is the only
-- one that is kept from them
local function on_midi(id, data)
  local learning = learn
  if not learning then orig.midi_event(id, data) end
  local ok, err = pcall(page_button, id, data)
  if not ok then print("kollektiv: midi: " .. tostring(err)) end
  if learning and learn then orig.midi_event(id, data) end
end

---------------------------------------------------------------- wrapped norns functions

local function install()
  orig.key, orig.tilt = _norns.grid.key, _norns.grid.tilt
  orig.add, orig.remove = _norns.grid.add, _norns.grid.remove
  orig.update_devices = grid.update_devices
  orig.save_state, orig.resume = norns.state.save_state, norns.state.resume

  orig.midi_event = _norns.midi.event
  _norns.midi.event = on_midi
  _norns.grid.key = on_key
  _norns.grid.tilt = on_tilt

  -- the open menu shows the change at once
  local function add(id, serial, name, dev)
    local keys = split_size(name, dev)
    if cfg.split and not src and keys and wanted(name .. " " .. serial, keys) and not pending then
      klog("waiting for the grid to stay", id)
      wait_for({ id = id, serial = serial, name = name, dev = dev })
    else
      orig.add(id, serial, name, dev)
    end
  end

  _norns.grid.add = function(id, serial, name, dev)
    klog("grid added", id, serial, name)
    add(id, serial, name, dev)
    redraw_menu()
  end

  local function remove(id)
    if pending and pending.id == id then
      -- it went before it was split: nothing was added, so nothing is removed
      klog("gone before it was split", id)
      pending = nil
      return
    end
    if src and id == src.id then
      -- another grid that fits the setting takes over at once, with the
      -- pictures of the scripts, so they don't have to be loaded again
      local pictures = take_pictures()
      end_split(true)
      update_split(pictures)
      return
    end
    local g = grid.devices[id]
    if g and not g.port then
      -- norns itself stops with an error for a grid that is on no port
      remove_device(id)
      grid.update_devices()
      return
    end
    orig.remove(id)
    if g and is_virtual(g.name) then forget(g.name) end
  end

  _norns.grid.remove = function(id)
    local g = grid.devices[id]
    klog("grid removed", id, g and g.name or (src and src.id == id and src.name) or "?")
    remove(id)
    redraw_menu()
  end

  -- norns reads the saved ports after the mods have started: the parts get
  -- their ports again then, before the last script is loaded
  grid.update_devices = function()
    if resuming then
      resuming = false
      override = {}
      klog("norns read its saved ports:", ports_text())
      if src then return claim_ports() end
    end
    return orig.update_devices()
  end

  norns.state.resume = function(...)
    resuming = true
    local r = table.pack(pcall(orig.resume, ...))
    resuming = false
    if not r[1] then error(r[2], 0) end
    return table.unpack(r, 2, r.n)
  end

  -- the names of the parts are never saved as norns settings, so nothing is
  -- left behind when the mod is turned off or removed
  norns.state.save_state = function(...)
    local now, plain = {}, names_without_split()
    for i = 1, PORTS do
      now[i] = grid.vports[i].name
      grid.vports[i].name = plain[i]
    end
    local r = table.pack(pcall(orig.save_state, ...))
    for i = 1, PORTS do grid.vports[i].name = now[i] end
    if not r[1] then error(r[2], 0) end
    return table.unpack(r, 2, r.n)
  end
end

mod.hook.register("system_post_startup", "kollektiv start", function()
  klog("---- kollektiv " .. VERSION .. " starts, platform " .. tostring(os.getenv("NORNS_PLATFORM") or "norns"))
  cfg = load_config()
  presets = load_presets()
  install()
  wrap_params()
  update_split()
  start_ticks()
end)

-- the mappings of the script that is loaded now
mod.hook.register("script_post_init", "kollektiv controls", function()
  if not cfg then return end
  -- norns stopped the clock of a grid that was waiting when the script changed
  if pending then wait_for(pending) end
  ctl.loaded_at = now()
  klog("script started", norns.state and norns.state.script or "")
  load_controls()
  start_ticks()
  draw_all()
end)

-- the file of a script has run: from here it may have looked for its grid
mod.hook.register("script_pre_init", "kollektiv", function()
  ctl.file_at, ctl.reload_wanted = now(), nil
  klog("script file loaded", norns.state and norns.state.script or "")
end)

-- the notes of the script in PARAMS. the name sorts last, so the script and
-- other mods (sidvagn) have added the params of nb voices by now
mod.hook.register("script_post_init", "~kollektiv notes", function()
  if not cfg then return end
  if ctl.reload_wanted then
    ctl.reload_wanted = nil
    NB.do_reload()
  end
  local ok, err = pcall(add_notes_params)
  if not ok then print("kollektiv: notes params: " .. tostring(err)) end
end)

-- norns stops every clock of the script that ends, this one too
mod.hook.register("script_post_cleanup", "kollektiv controls", function()
  pcall(save_voices)
  if np.dirty then pcall(save_controls) end
  pcall(all_notes_off)
  for c, name in pairs(ctl.using or {}) do pcall(NB.count, name, -1) end
  ctl.using, np.on, np.added = {}, false, {}
  ctl.ticker, ctl.waiting, ctl.want_end, ctl.want_notes, ctl.rep = nil, nil, nil, nil, {}
  for k, h in pairs(ctl.held) do
    ctl.held[k] = nil
    pcall(play, h[1], h[2], 0)
  end
  pcall(all_notes_off)
end)

---------------------------------------------------------------- menu

-- a page is {title, rows = function, pos}. the main list is page 1, pages that
-- are opened from it are put on top. a row can have value (text on the
-- right), change (E3) and press (K3)
local main

local function open(title, rows) learn = nil menu.pages[#menu.pages + 1] = { title = title, rows = rows, pos = 1 } end
local function top() return menu.pages[#menu.pages] end
local function range(from, to) return from == to and tostring(from) or from .. "-" .. to end

-- a step ends where the next one begins, so there is one number to set for
-- each: the first script level it shows
local function led_rows(n)
  local c = led_cfg(n)
  local rows = { { label = "mode", value = function() return LED_MODES[c.mode] end,
    change = function(d) set_led(n, "mode", util.clamp(c.mode + d, 0, 2)) end } }
  -- controls are drawn with the levels of the mode. step pairs pulse
  -- slower, or not at all
  if part_cfg(n).controls then
    rows[#rows + 1] = { label = "pulse",
      value = function()
        local v = c.pulse or 3
        return v == 0 and "steady" or v .. "x"
      end,
      change = function(d)
        local i = tabutil.key(PULSES, c.pulse or 3) or 3
        set_led(n, "pulse", PULSES[util.clamp(i + d, 1, #PULSES)])
      end }
    return rows
  end
  local function add(name, lo, hi, last)
    rows[#rows + 1] = { label = name,
      value = function() return range(c[name], last) end,
      change = function(d) set_led(n, name, util.clamp(c[name] + d, lo, hi)) end }
  end
  if c.mode == 1 then
    add("low", 1, c.mid - 1, c.mid - 1)
    add("mid", c.low + 1, c.high - 1, c.high - 1)
    add("high", c.mid + 1, 15, 15)
  elseif c.mode == 2 then
    add("on", 1, 15, 15)
  end
  return rows
end

-- page: a mapped button is only cleared by E3 and then K3, so that it can't
-- be lost by turning the wrong encoder
local function view_rows(n, page)
  local port = port_of(n)
  local view = cfg.views[port + 1]
  local p = parts[n]
  local sizes = { 0, 128, 256 }
  local rows = { { label = "acts as",
    value = function()
      if view.as == 0 then return "own size" end
      return view.as .. (p and p.pages == 1 and " (fits)" or "")
    end,
    change = function(d)
      set_as(n, sizes[util.clamp(tabutil.key(sizes, view.as) + d, 1, 3)])
    end } }
  if p and p.pages > 1 then
    rows[#rows + 1] = { label = "page",
      value = function() return p:page() .. "/" .. p.pages end,
      change = function(d) set_page(p, util.clamp(p:page() + d, 1, p.pages)) end }
  end
  if port > 0 then
    rows[#rows + 1] = { label = "page button",
      value = function()
        if page.clear then return "K3 to clear" end
        if learn == port then return "press it now" end
        local b = view.button
        return b and b.kind .. " " .. b.num .. " ch " .. b.ch or "K3 to learn"
      end,
      press = function()
        if page.clear then
          page.clear, view.button = nil, nil
        else
          learn = learn ~= port and port or nil
        end
      end,
      change = function() if view.button then page.clear, learn = true, nil end end }
  end
  return rows
end


-- E3 only picks a function: K3 gives it to the key
local function pick_fn(page, c, p, d)
  local fns = fns_for(p)
  if #fns == 0 then return end
  local cur = page.pick or (ctl.want_end and ctl.want_end.c == c and ctl.want_end.kind) or c.fn
  local new = fns[util.clamp((tabutil.key(fns, cur) or 1) + d, 1, #fns)]
  page.pick = new ~= c.fn and new or nil
end

local function change_fn(n, c, p, new)
  local cur = ctl.want_end and ctl.want_end.c == c and ctl.want_end.kind or c.fn
  if not new or new == cur then return end
  -- a fader is made when its end key is pressed, a step pair with its up key
  if new == "fader" or new == "step" then
    ctl.want_end = { n = n, c = c, kind = new }
  else
    ctl.want_end = nil
    if c.x2 then c.x2, c.y2, c.lo, c.hi, c.size = nil, nil, nil, nil, nil end
    if ctl.prev[c] then play(c, 0, 0) end
    c.fn = new
    if new == "set" then c.value = raw(p) end
    save_controls()
  end
  draw_part(n)
end

-- the length in keys. E3 to the right is longer, whichever way the fader goes
local function change_length(n, c, d)
  local part = parts[n]
  local w, h = part and part.win_w or 16, part and part.win_h or 16
  local len = #cells(c) + d
  if len < 2 then return end
  local dx = c.x2 > c.x and 1 or c.x2 < c.x and -1 or 0
  local dy = c.y2 > c.y and 1 or c.y2 < c.y and -1 or 0
  local x2, y2 = c.x + dx * (len - 1), c.y + dy * (len - 1)
  if x2 < 1 or y2 < 1 or x2 > w or y2 > h then return end
  local _, keys = covered(n, cells { x = c.x, y = c.y, x2 = x2, y2 = y2 }, c)
  if keys > 0 then
    ctl.want_end = { n = n, c = c, confirm = { x2 = x2, y2 = y2, keys = keys } }
  else
    c.x2, c.y2 = x2, y2
    save_controls()
  end
  draw_part(n)
end

-- the range of a fader: low is the first key, high the end key
local function change_range(c, p, which, d, fine)
  local lo, hi, s = c.lo or 0, c.hi or 1, step(p, fine)
  if which == "lo" then lo = util.clamp(lo + d * s, 0, hi - s)
  else hi = util.clamp(hi + d * s, lo + s, 1) end
  -- a step that is too small to see is no range
  if hi - lo < s / 2 then return end
  c.lo, c.hi = lo, hi
  save_controls()
end


-- the params of the script as PARAMS shows them: groups at the top, and the
-- params of a group inside it. group: the index of a group, or nil
local function param_entries(group)
  local ps = rawget(_G, "params")
  local t = {}
  if not (ps and ps.params) then return t end
  local function visible(i) return not (ps.hidden and ps.hidden[i]) end
  local first, last = 1, #ps.params
  if group then first, last = group + 1, group + (ps.params[group].n or 0) end
  local i = first
  while i <= last do
    local q = ps.params[i]
    if q and visible(i) then t[#t + 1] = { i = i, p = q } end
    -- a group's params are only shown inside it
    if q and q.t == 7 and not group then i = i + (q.n or 0) end
    i = i + 1
  end
  return t
end

local function key_text(x, y) return x .. "," .. y end

-- the params of the script as PARAMS shows them, to map what waits (w) to
-- one with K3. pick: what K3 does with the param
local function param_rows(page, w, rows, pick)
  local entries = param_entries(page.group)
  if #entries == 0 then rows[#rows + 1] = { label = "no params" } end
  for _, e in ipairs(entries) do
    local q = e.p
    if q.t == 7 then
      rows[#rows + 1] = { label = "> " .. tostring(q.name or q.id or "group"):sub(1, 20),
        press = function()
          page.back_to = page.pos
          page.group, page.pos = e.i, 1
        end }
    elseif q.t == 0 then
      rows[#rows + 1] = { label = tostring(q.name or ""):sub(1, 22) }
    else
      local bad = misfit(w, q)
      rows[#rows + 1] = { label = tostring(q.name or q.id or ""):sub(1, 14),
        value = function()
          if bad then return bad end
          local ok, v = pcall(q.string, q)
          return ok and tostring(v):sub(1, 10) or ""
        end,
        press = function()
          if not bad then pick(q) end
        end }
    end
  end
  return rows
end

-- guided mapping: each step says what to do next
function mapping_rows(n, page)
  page.mark = true
  local wn = ctl.want_notes
  if wn and wn.n == n then
    if page.view ~= "notes" then page.pos, page.view = 1, "notes" end
    page.title = "MAP notes " .. key_text(wn.x, wn.y)
    page.footer = "K2 back"
    if wn.confirm then
      local keys = wn.confirm.keys
      return { { label = "replaces " .. keys .. (keys == 1 and " mapping" or " mappings"),
        value = function() return "K3" end,
        press = function() make_notes(n, wn.x, wn.y, wn.confirm.x2, wn.confirm.y2) end } }
    end
    return { { label = "press top-right key" }, { label = "lower left is root" } }
  end
  local w = ctl.waiting
  w = w and w.n == n and w or nil
  if not w then
    page.title = "MAPPING GRID " .. n
    page.group = nil
    local rows = {}
    local last = ctl.last[n]
    if last and tabutil.contains(list(n), last) then
      if last.fn == "notes" then
        rows[#rows + 1] = { label = "mapped: notes", value = function() return #cells(last) .. " keys" end }
      else
        local p = param_of(last)
        rows[#rows + 1] = { label = "mapped: " .. (p and tostring(p.name or last.id) or last.id):sub(1, 12),
          value = function() return FN_NAMES[last.fn] end }
      end
    end
    rows[#rows + 1] = { label = "press a key" }
    rows[#rows + 1] = { label = "next to it: step pair" }
    rows[#rows + 1] = { label = "further on: fader" }
    -- nothing else is pressed here, so K3 stops on every row
    for _, r in ipairs(rows) do r.press = function() set_mapping(n, false) end end
    page.footer = "K3 stop mapping"
    if page.view ~= "idle" then page.pos, page.view = 1, "idle" end
    return rows
  end
  if page.view ~= "list" then page.pos, page.view = 1, "list" end
  page.footer = "K3 map   K2 back, K3 stop"
  local kind = waiting_kind(w)
  if w.c then
    page.title = "MAP again " .. key_text(w.x, w.y)
  elseif kind == "step" then
    page.title = "MAP step " .. key_text(w.x, w.y) .. " " .. key_text(w.x2, w.y2)
  elseif kind == "fader" then
    page.title = "MAP fader " .. #cells(w) .. " keys"
  else
    page.title = "MAP key " .. key_text(w.x, w.y)
  end
  local rows = {}
  if not w.c then
    local _, keys = covered(n, cells(w))
    if keys > 0 then rows[#rows + 1] = { label = "replaces " .. keys .. (keys == 1 and " mapping" or " mappings") } end
  end
  -- one key can be the root of the notes. there is one notes for each part
  if not kind and not page.group then
    rows[#rows + 1] = { label = "notes", value = function() return notes_of(n) and "move K3" or "K3" end,
      press = function()
        ctl.want_notes = { n = n, x = w.x, y = w.y }
        ctl.waiting = nil
        draw_part(n)
      end }
  end
  return param_rows(page, w, rows, map_waiting)
end

-- the settings of the notes are in PARAMS
local function notes_rows(n, c, page)
  page.title = "GRID " .. n .. "  notes " .. key_text(c.x, c.y) .. " " .. key_text(c.x2, c.y2)
  local rows = {
    { label = "settings", value = function() return np.on and "PARAMS" or "load a script" end },
    { label = "", value = function() return np.on and "> kollektiv notes" or "" end },
  }
  -- K3, then K3 again. E2 to another row stops it
  rows[#rows + 1] = { label = "clear", value = function() return page.clear and "K3 again to clear" or "K3" end,
    press = function()
      if not page.clear then
        page.clear = true
        return
      end
      page.clear = nil
      clear_control(n, c)
    end }
  return rows
end

-- three views: the start, mapping, and one key that was pressed on the grid
local function control_rows(n, page)
  page.footer = nil
  local c = ctl.sel[n]
  if c and not tabutil.contains(list(n), c) then c, ctl.sel[n] = nil, nil end
  page.mark = nil
  if ctl.mapping[n] then return mapping_rows(n, page) end
  -- out of mapping the page starts at the top again
  if page.view then page.pos, page.view = 1, nil end
  if not c then
    -- the script these mappings are saved for, and where
    local st = norns and norns.state or {}
    local name = st.shortname
    if not name or name == "" then name = st.name or "" end
    name = tostring(name):match("([^/]*)$")
    if #name > 9 then name = name:sub(1, 7) .. ".." end
    page.title = "GRID " .. n .. " CONTROLS  " .. name
    page.footer = "saved: data/kol../controls/"
    local rows = {
      { label = "start mapping", value = function() return "K3" end,
        press = function() set_mapping(n, true) end },
      { label = "edit a mapping", value = function() return "press it" end },
    }
    local k = ctl.sel_key
    if k and k.n == n then
      rows[#rows + 1] = { label = "key " .. k.x .. "," .. k.y, value = function() return "not mapped" end }
    end
    -- K3, then K3 again. E2 to another row stops it
    -- a fader or a step pair is one mapping
    local count = #list(n)
    local maps = count .. (count == 1 and " mapping" or " mappings")
    rows[#rows + 1] = { label = page.clear_all and "clear " .. maps .. "?" or "clear all",
      value = function()
        if count == 0 then return "none" end
        return page.clear_all and "K3 again" or maps .. "  K3"
      end,
      press = function()
        if count == 0 then return end
        if not page.clear_all then
          page.clear_all = true
          return
        end
        page.clear_all = nil
        clear_all(n)
      end }
    return rows
  end
  if c.fn == "notes" then return notes_rows(n, c, page) end
  -- K3 on param: the mapping gets another param from the list
  if page.remap ~= c then page.remap = nil end
  if page.remap then
    page.title = "MAP again " .. key_text(c.x, c.y)
    page.footer = "K3 map   K2 back"
    local w = { n = n, c = c, x = c.x, y = c.y, x2 = c.x2, y2 = c.y2 }
    return param_rows(page, w, {}, function(q)
      -- the function stays when the new param has it
      local fn = c.fn
      ctl.waiting = w
      map_waiting(q)
      ctl.waiting = nil
      if c.fn ~= fn and not c.x2 and allowed(q, fn) then
        c.fn = fn
        save_controls()
        draw_part(n)
      end
      page.remap, page.group, page.pos = nil, nil, 1
    end)
  end
  page.title = "GRID " .. n .. "  mapping " .. c.x .. "," .. c.y
  -- a function that was picked but not given goes with the key it was for
  if page.pick_for ~= c then page.pick, page.pick_for = nil, c end
  local p = param_of(c)
  local want = ctl.want_end and ctl.want_end.c == c and ctl.want_end
  -- param and function are always the first rows, clear the last: changing
  -- the function only changes the rows below it
  local rows = {
    { label = "param", value = function()
      return p and tostring(p.name or c.id):sub(1, 16) or c.id:sub(1, 8) .. " (missing)"
    end,
      press = function()
        page.remap, page.group, page.pos = c, nil, 1
        ctl.want_end = nil
      end },
    { label = "function", value = function()
        if page.pick then return FN_NAMES[page.pick] .. " *" end
        return FN_NAMES[want and want.kind or c.fn]
      end,
      change = function(d) pick_fn(page, c, p, d) end,
      press = function()
        local new = page.pick
        page.pick = nil
        change_fn(n, c, p, new)
      end },
  }
  if want and want.confirm then
    -- K3 is pressed where the question is
    if not want.confirm.shown then page.pos, want.confirm.shown = #rows + 1, true end
    rows[#rows + 1] = { label = "replaces " .. want.confirm.keys .. (want.confirm.keys == 1 and " mapping" or " mappings"),
      value = function() return "K3" end,
      press = function()
        make_fader(n, c, want.confirm.x2, want.confirm.y2, want.kind)
        draw_part(n)
      end }
  elseif want then
    rows[#rows + 1] = { label = want.kind == "step" and "press its up key" or "press the end key" }
  elseif c.fn == "fader" then
    rows[#rows + 1] = { label = "length", value = function() return #cells(c) .. " keys" end,
      change = function(d) change_length(n, c, d) end,
      press = function()
        ctl.want_end = { n = n, c = c, kind = "fader" }
        draw_part(n)
      end }
    if p then
      rows[#rows + 1] = { label = "low", value = function() return value_text(p, c.lo or 0) end,
        change = function(d, fine) change_range(c, p, "lo", d, fine) end }
      rows[#rows + 1] = { label = "high", value = function() return value_text(p, c.hi or 1) end,
        change = function(d, fine) change_range(c, p, "hi", d, fine) end }
      rows[#rows + 1] = { label = "slew", value = function() return NB.slew_text(c) end,
        change = function(d, fine)
          NB.change_slew(c, d, fine)
          if not c.slew then c.cycle = nil end
          save_controls()
        end }
      rows[#rows + 1] = { label = "sync", value = function() return c.sync == "beat" and "beats" or "seconds" end,
        change = function(d)
          local new = d > 0 and "beat" or nil
          if new == c.sync then return end
          c.sync = new
          -- a time in the other unit
          if c.slew then c.slew = new and 4 or 1 end
          ctl.move[c], ctl.cyc[c] = nil, nil
          save_controls()
        end }
      rows[#rows + 1] = { label = "cycle", value = function()
          if not c.slew then return "needs slew" end
          return c.cycle and "on" or "off"
        end,
        change = function(d)
          if not c.slew then return end
          c.cycle = d > 0 or nil
          ctl.move[c], ctl.cyc[c] = nil, nil
          save_controls()
        end }
    end
  end
  if c.fn == "step" and p and not want then
    rows[#rows + 1] = { label = "step size", value = function()
        local n = c.size or 1
        return n .. (n == 1 and " click" or " clicks")
      end,
      change = function(d)
        c.size = util.clamp((c.size or 1) + d, 1, 20)
        save_controls()
      end }
    rows[#rows + 1] = { label = "low", value = function() return value_text(p, c.lo or 0) end,
      change = function(d, fine) change_range(c, p, "lo", d, fine) end }
    rows[#rows + 1] = { label = "high", value = function() return value_text(p, c.hi or 1) end,
      change = function(d, fine) change_range(c, p, "hi", d, fine) end }
  end
  if c.fn == "set" and p and not want then
    rows[#rows + 1] = { label = "value", value = function() return value_text(p, c.value) end,
      change = function(d, fine)
        c.value = util.clamp(c.value + d * step(p, fine), 0, 1)
        save_controls()
      end }
  end
  -- K3, then K3 again. E2 to another row stops it
  rows[#rows + 1] = { label = "clear", value = function() return page.clear and "K3 again to clear" or "K3" end,
    press = function()
      if not page.clear then
        page.clear = true
        return
      end
      page.clear = nil
      clear_control(n, c)
    end }
  return rows
end

local function open_controls(n)
  local page
  open("GRID " .. n .. " CONTROLS", function() return control_rows(n, page) end)
  page = top()
  page.controls = n
  -- K2 on a key goes back to the start of the page first
  page.back = function()
    -- while mapping: out of a group, then the key that waits is let go
    if ctl.mapping[n] then
      if ctl.want_notes and ctl.want_notes.n == n then
        ctl.want_notes = nil
        draw_part(n)
        return true
      end
      if page.group then
        page.group, page.pos = nil, page.back_to or 1
        return true
      end
      if ctl.waiting and ctl.waiting.n == n then
        ctl.waiting = nil
        draw_part(n)
        return true
      end
      return false
    end
    -- the param list: out of a group, then back to the mapping's page
    if page.remap then
      if page.group then
        page.group, page.pos = nil, page.back_to or 1
      else
        page.remap, page.pos = nil, 1
      end
      return true
    end
    if not ctl.sel[n] then return false end
    ctl.sel[n], ctl.sel_key = nil, nil
    if ctl.want_end and ctl.want_end.n == n then ctl.want_end = nil end
    page.pos = 1
    draw_part(n)
    return true
  end
  -- a fader that waits for its end key is not made
  page.on_close = function()
    if ctl.want_end and ctl.want_end.n == n then ctl.want_end = nil end
    if ctl.want_notes and ctl.want_notes.n == n then ctl.want_notes = nil end
    draw_part(n)
  end
end

local function view_text(n)
  local p = parts[n]
  if cfg.views[port_of(n) + 1].as == 0 then return "off >" end
  if not p then return "on >" end
  return p.pages > 1 and p:page() .. "/" .. p.pages .. " >" or "all fits >"
end

local function ask_name(default, heading, done)
  textentry.enter(function(txt)
    if txt then
      done(txt)
      save_table("presets.lua", presets)
    end
    mod.menu.redraw()
  end, default, heading)
end

-- p: the preset. said: what the last press did, shown on that row.
-- sure: the row that asks for a second press
local function preset_rows(p, page)
  local function index()
    for i, q in ipairs(presets) do if q == p then return i end end
  end
  local function row(label, action, careful)
    return { label = label,
      value = function()
        if page.sure == label then return "K3 again" end
        return page.said == label and page.text or ""
      end,
      press = function()
        if careful and page.sure ~= label then
          page.sure, page.said = label, nil
          return
        end
        page.sure, page.said = nil, label
        action()
      end }
  end
  return {
    row("load", function() page.text = apply_preset(p) end),
    row("save over", function()
      local new = current_as_preset(p.name)
      p.layout, p.parts, p.leds, p.as = new.layout, new.parts, new.leds, new.as
      page.text = save_table("presets.lua", presets) and "saved" or "failed"
    end, true),
    row("rename", function()
      page.said = nil
      ask_name(p.name, "rename preset", function(txt)
        p.name = free_name(txt, index())
        page.title = p.name
      end)
    end),
    row("delete", function()
      table.remove(presets, index())
      save_table("presets.lua", presets)
      menu.pages[#menu.pages] = nil
    end, true),
  }
end

local function presets_rows()
  local rows = { { label = "save new", press = function()
    ask_name(nil, "preset name", function(txt)
      presets[#presets + 1] = current_as_preset(free_name(txt))
      local page = top()
      if page.presets then page.pos = #presets + 1 end
    end)
  end } }
  for _, p in ipairs(presets) do
    rows[#rows + 1] = { label = p.name, value = function() return ">" end,
      press = function()
        local page
        open(p.name, function() return preset_rows(p, page) end)
        page = top()
      end }
  end
  return rows
end

local function short(name) return (name:gsub("^monome ", "")) end

local function share_text()
  if not cfg.split then return "off" end
  local t = find_target()
  local name = t and (is_virtual(t.name) and "virtual " .. t.size or short(t.name))
  if cfg.uses == "auto" then return "auto: " .. (name or "no 256 found") end
  return name or "missing grid"
end

local function main_rows()
  local rows = {
    { label = "kollektiv", value = share_text,
      change = function(d)
        local names, at = { false, "auto" }, nil
        for _, c in ipairs(split_choices()) do names[#names + 1] = c.name end
        for i, n in ipairs(names) do if n == (cfg.split and cfg.uses) then at = i end end
        -- the chosen grid isn't connected: it stays in the list, at the end
        if not at then names[#names + 1] = cfg.uses; at = #names end
        set_share(names[util.clamp(at + d, 1, #names)] or nil)
      end },
    { label = "layout",
      value = function() return layout().name end,
      change = function(d)
        local l = layouts_of(size())
        set_layout(l[util.clamp((tabutil.key(l, layout_now()) or 1) + d, 1, #l)])
      end },
    -- of the whole real grid, for varibright grids that get very bright
    { label = "brightness",
      value = function() return brightness() .. " %" end,
      change = function(d)
        cfg.bright[bright_key()] = util.clamp(brightness() + d * 10, 10, 100)
        if src then set_intensity(src.dev, brightness()) end
      end },
    { label = "presets", value = function() return ">" end,
      press = function()
        open("PRESETS", presets_rows)
        top().presets = true
      end },
  }
  for n in ipairs(layout().parts) do
    rows[#rows + 1] = { label = "grid " .. n .. " to",
      value = function()
        if part_cfg(n).controls then return "map controls" end
        local p = port_of(n)
        return p == 0 and "none" or "port " .. p
      end,
      change = function(d)
        if main.turning ~= n then main.turning, main.start = n, ports_now() end
        local at = part_cfg(n).controls and PORTS + 1 or port_of(n)
        set_target(n, util.clamp(at + d, 0, PORTS + 1), main.start)
      end }
    -- only K3 opens it: mapping is never started by turning an encoder
    if part_cfg(n).controls then
      rows[#rows + 1] = { label = "grid " .. n .. " controls",
        value = function() return ctl.mapping[n] and "MAPPING" or ">" end,
        mark = function() return ctl.mapping[n] end,
        press = function() open_controls(n) end }
    end
    rows[#rows + 1] = { label = "grid " .. n .. " rotate",
      value = function() return tostring(part_cfg(n).rot * 90) end,
      change = function(d)
        local r = util.clamp(part_cfg(n).rot + d, 0, 3)
        if r ~= part_cfg(n).rot then set_rotation(n, r) end
      end }
    rows[#rows + 1] = { label = "grid " .. n .. " leds",
      value = function() return LED_MODES[led_cfg(n).mode] .. " >" end,
      change = function(d) set_led(n, "mode", util.clamp(led_cfg(n).mode + d, 0, 2)) end,
      press = function() open("GRID " .. n .. " LEDS", function() return led_rows(n) end) end }
    if not part_cfg(n).controls then
    rows[#rows + 1] = { label = "grid " .. n .. " pages",
      value = function() return view_text(n) end,
      change = function(d)
        local p = parts[n]
        if p and p.pages > 1 then set_page(p, util.clamp(p:page() + d, 1, p.pages)) end
      end,
      press = function()
        local page
        open("GRID " .. n .. " PAGES", function() return view_rows(n, page) end)
        page = top()
      end }
    end
  end
  rows[#rows + 1] = { label = "version", value = function() return VERSION end }
  return rows
end

main = { rows = main_rows, pos = 1 }

menu.init = function()
  main.turning, learn = nil, nil
  menu.pages, menu.shown = { main }, true
end
menu.deinit = function()
  menu.k3 = nil
  for _, page in ipairs(menu.pages) do
    if page.on_close then page.on_close() end
  end
  learn, menu.shown = nil, false
end

menu.key = function(n, z)
  -- K3 held: E3 turns in fine steps
  if n == 3 then menu.k3 = z == 1 end
  if z ~= 1 or not cfg then
    if z == 1 and n == 2 then mod.menu.exit() end
    return
  end
  if n == 2 then
    local page = top()
    if page.back and page.back() then return mod.menu.redraw() end
    if #menu.pages <= 1 then return mod.menu.exit() end
    local gone = menu.pages[#menu.pages]
    menu.pages[#menu.pages], learn = nil, nil
    if gone.on_close then gone.on_close() end
    mod.menu.redraw()
  elseif n == 3 then
    local page = top()
    local row = page.rows()[page.pos]
    if row and row.press then
      row.press()
      save_config()
      -- the name entry has the screen now, and draws the menu when it is done
      if not (row.label == "save new" or row.label == "rename") then mod.menu.redraw() end
    end
  end
end

menu.enc = function(n, d)
  if not cfg or d == 0 then return end
  local page = top()
  if n == 2 then
    page.turning, page.sure, page.said, page.clear, page.pick, page.clear_all, learn = nil, nil, nil, nil, nil, nil, nil
    page.pos = util.clamp(page.pos + (page == main and d or (d > 0 and 1 or -1)), 1, #page.rows())
  elseif n == 3 then
    local row = page.rows()[page.pos]
    if row and row.change then
      row.change(d > 0 and 1 or -1, menu.k3)
      page.pos = util.clamp(page.pos, 1, #page.rows())
      save_config()
    end
  end
  mod.menu.redraw()
end

menu.redraw = function()
  screen.clear()
  if not cfg then
    screen.level(15)
    screen.move(64, 32)
    screen.text_center("restart norns first")
    screen.update()
    return
  end
  local page = top()
  local rows = page.rows()
  page.pos = util.clamp(page.pos, 1, #rows)
  -- text on a lit box, for what must be seen at once (mapping is on)
  local function marked(text, x, y, right, level)
    local w = screen.text_extents(text) or #text * 5
    local left = right and x - w or x
    screen.level(level)
    screen.rect(left - 2, y - 7, w + 4, 9)
    screen.fill()
    screen.level(0)
    screen.move(x, y)
    if right then screen.text_right(text) else screen.text(text) end
  end
  local function line(i, row, selected)
    screen.level(selected and 15 or 4)
    screen.move(0, 10 * i)
    screen.text(row.label:sub(1, 22))
    if row.value then
      local v = row.value()
      if row.mark and row.mark() then
        marked(v, 127, 10 * i, true, selected and 15 or 8)
      else
        screen.move(127, 10 * i)
        screen.text_right(v)
      end
    end
  end
  if page.title then
    if page.mark then
      marked(page.title:sub(1, 26), 2, 10, false, 15)
    else
      screen.level(4)
      screen.move(0, 10)
      screen.text(page.title:sub(1, 26))
    end
    -- four rows fit below the title. with a bottom line, they move up one
    local first = util.clamp(page.pos - 1, 1, math.max(1, #rows - 3))
    local top_line = page.footer and 2 or 3
    for i = first, math.min(first + 3, #rows) do line(i - first + top_line, rows[i], i == page.pos) end
    if page.footer then
      screen.level(2)
      screen.move(0, 53)
      screen.line(127, 53)
      screen.stroke()
      screen.level(8)
      screen.move(0, 62)
      screen.text(page.footer)
    end
  else
    for i = 1, 6 do
      local row = rows[page.pos + i - 3]
      if row then line(i, row, i == 3) end
    end
  end
  screen.update()
end

mod.menu.register(NAME, menu)

-- for the tests
return { menu = menu, main = main, leds = grid_leds, parts = function() return parts end,
  config = function() return cfg end, presets = function() return presets end,
  ctl = ctl, draw = draw_all, set_now = function(f) now = f end,
  pending = function() return pending end, save_controls = function() save_controls() end,
  read_control = function(s) return read_control(s) end, move = function() NB.move_tick() end }
