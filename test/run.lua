-- tests for kollektiv with a simulated 256, on the real norns lua files.
-- lua5.3 test/run.lua <norns>/lua <sidvagn folder>
-- run it from the kollektiv folder.
local LUA, SIDV = arg[1], arg[2]
package.path = LUA.."/?.lua;"..LUA.."/lib/?.lua;"..LUA.."/core/?.lua;"..package.path
inf = math.huge
local TMP = os.tmpname(); os.remove(TMP); os.execute("mkdir -p "..TMP)
_path = { code = TMP.."/code/", data = TMP.."/" }
paths = { code = _path.code, enabled_mods = TMP.."/mods" }
local realprint, log = print, {}
print = function(...) local t = table.pack(...) for i=1,t.n do t[i]=tostring(t[i]) end log[#log+1]=table.concat(t," ") if os.getenv("SHOWLOG") and (log[#log]:find("kollektiv:") or log[#log]:find("fail")) then realprint(log[#log]) end end

local pass, fail = 0, 0
local function check(name, ok, extra)
  if ok then pass = pass + 1 else fail = fail + 1; realprint("FAIL  "..name.."  "..tostring(extra or "")) end
end

-- simulated devices, with the picture that is really sent to the grid
local dead = {}
local function fake(cols, rows)
  return { cols=cols, rows=rows, rot=0, data={}, shown={}, sent=0 }
end
local function alive(d) assert(d and not d.dead, "wrote to an unplugged or missing grid") end
local menu_reg = {}
_menu = { m = menu_reg, redraw = function() end, set_page = function(p) _menu.page = p end }
tab = require 'tabutil'; util = require 'util'
util.make_dir = function(d) os.execute("mkdir -p "..d) end
local C = {
  grid_rows = function(d) return d.rot%2==1 and d.cols or d.rows end,
  grid_cols = function(d) return d.rot%2==1 and d.rows or d.cols end,
  grid_set_rotation = function(d, v) alive(d) d.rot = v end,
  grid_set_led = function(d,x,y,v,rel) alive(d)
    assert(math.type(x)=="integer" and math.type(y)=="integer" and math.type(v)=="integer")
    assert(x>=1 and y>=1 and x<=16 and y<=16)
    local k=x..","..y; d.data[k] = rel and (d.data[k] or 0)+v or v end,
  grid_all_led = function(d,v,rel) alive(d) assert(not rel) for x=1,16 do for y=1,16 do d.data[x..","..y]=v end end end,
  monome_refresh = function(d) alive(d) d.sent=d.sent+1 for k,v in pairs(d.data) do d.shown[k]=v end end,
  monome_intensity = function(d,v) alive(d) d.int=v end,
  grid_tilt_enable = function(d) alive(d) d.tilt=true end, grid_tilt_disable = function(d) alive(d) d.tilt=false end,
}
_norns = setmetatable({}, {__index=C})
-- names are typed on a stand-in for the text entry
local entry = {}
package.loaded["textentry"] = { enter = function(cb, default, heading) entry = {cb=cb, default=default, heading=heading} end }
grid = require 'core/grid'
norns = { state = nil, script = {} }
local function vports(n) local t={} for i=1,n do t[i]={name="none"} end return t end
local nop = function() end
midi = { vports=vports(16), update_devices=nop, devices={ {name="Push"}, {name="pedal"} } }
local midi_seen = 0
_norns.midi = { event = function() midi_seen = midi_seen + 1 end }; arc = { vports=vports(4), update_devices=nop, devices={} }; hid = { vports=vports(4), update_devices=nop }
screen = setmetatable({}, {__index=function() return nop end})
if not pcall(function() norns.state = require 'core/state' end) then error("state") end
for i=1,16 do norns.state.clock.midi_out[i]=0 end
norns.script.clear = nop; norns.scripterror = nop
local mods = require 'core/mods'
local hooks = require 'core/hook'

local A, B = fake(16,16), fake(16,8)          -- the 256 and a second grid, a 128
local N256, N128 = "monome 256 m256", "monome 128 m128"
local function names() local t={} for i=1,4 do t[i]=grid.vports[i].name end return table.concat(t,"|") end
local function plug(id, d, ser, nm) d.dead=nil; _norns.grid.add(id, ser, nm, d) end
local function unplug(id, d) d.dead=true; _norns.grid.remove(id) end
local function lit(d) local n=0 for _,v in pairs(d.shown) do if v>0 then n=n+1 end end return n end
local function at(d,x,y) return d.shown[x..","..y] or 0 end

-- start as norns does: grids first, then mods, then the saved state
plug(1, A, "m256", "monome 256"); plug(2, B, "m128", "monome 128")
check("before the mod", names()==N256.."|"..N128.."|none|none", names())
norns.state.save_state()
mods.this_name="kollektiv"; local M = dofile("lib/mod.lua"); mods.this_name=nil
hooks.system_post_startup()
for _,l in ipairs(log) do check("start hook", not l:find("failed"), l) end
norns.state.resume()
check("parts on 1 and 2, the 128 moved", names()=="kollektiv 1|kollektiv 2|"..N128.."|none", names())
check("the 256 is hidden", grid.devices[1]==nil)
local g1, g2, g3 = grid.connect(1), grid.connect(2), grid.connect(3)
check("sizes", g1.cols==16 and g1.rows==8 and g2.cols==16 and g2.rows==8 and g3.cols==16)

-- a grid that comes and goes, as in the Verdandi plug-in: it is split when it
-- stays. a script that looked for its grid before the split is loaded again once
do
  local cos, loads = {}, {}
  clock = { run = function(f) cos[#cos + 1] = coroutine.create(f) return #cos end, sleep = function() coroutine.yield() end }
  local function tick() for _, co in ipairs(cos) do if coroutine.status(co) ~= "dead" then assert(coroutine.resume(co)) end end end
  norns.state = norns.state or {}; local old_script, old_sc = norns.state.script, norns.script
  norns.state.script = "/home/we/dust/code/ndls/ndls.lua"
  norns.script = { load = function(f) loads[#loads+1] = f end }
  local TT = 400; M.set_now(function() return TT end)
  local timers = {}
  local old_metro = metro
  metro = { init = function(f, t, c) local m = { event = f, id = #timers + 1, started = false }
      function m:start() self.started = true end; timers[#timers + 1] = m; return m end,
    free = function(id) timers[id].freed = true end }
  -- the timers that run: 2.5 s of time goes by
  local function wait() TT = TT + 2.5; for _, m in ipairs(timers) do if m.started and not m.freed then m.event() end end end
  check("split before", names():find("^kollektiv 1|kollektiv 2|"), names())
  unplug(1,A); check("unplugged", not names():find("kollektiv") and grid.devices[1]==nil, names())
  local sent, rot = A.sent, A.rot; A.rot = 3
  plug(1, A, "m256", "monome 256")
  check("not split at once", M.pending() and M.pending().id==1 and not names():find("kollektiv") and A.sent==sent and A.rot==3 and grid.devices[1]==nil, names())
  unplug(1,A); check("gone before it was split: nothing happens", M.pending()==nil and grid.devices[1]==nil)
  tick(); check("its wait ends without a split", not names():find("kollektiv"))
  plug(1, A, "m256", "monome 256"); tick(); tick()
  check("split when it stayed", M.pending()==nil and names():find("^kollektiv 1|kollektiv 2|") and A.rot==0, names())
  check("no script was loading: not loaded again", #loads==0)
  -- a script change stops every clock: the wait starts again then
  unplug(1,A); plug(1, A, "m256", "monome 256"); cos = {}; hooks.script_post_init(); tick(); tick()
  check("waits again after a script change", names():find("^kollektiv 1|kollektiv 2|"), names())
  -- the split comes while the script loads (its file ran, its engine loads)
  TT = 500; unplug(1,A); hooks.script_pre_init(); TT = 501
  plug(1, A, "m256", "monome 256"); tick(); tick()
  check("split while the script loads: not loaded again yet", #loads==0 and M.ctl.reload_wanted)
  TT = 503; hooks.script_post_init(); tick(); tick()
  check("not at once when it is done", #loads==0 and not M.ctl.reload_wanted, #loads)
  TT = TT + 1; for _, m in ipairs(timers) do if not m.freed then m.event() end end
  check("not after 1 s", #loads==0)
  norns.script.load_pending = { engine = "x" }; wait(); check("not while an engine loads", #loads==0)
  norns.script.load_pending = nil; wait()
  check("2 s after it started: loaded again, by a timer", #loads==1 and loads[1]:find("ndls") and timers[#timers].freed, #loads)
  TT = 520; hooks.script_pre_init(); TT = 521; hooks.script_post_init(); tick(); tick(); wait()
  check("the load again: not again", #loads==1, #loads)
  -- the split comes just after the script started
  TT = 600; hooks.script_pre_init(); TT = 601; hooks.script_post_init(); unplug(1,A); TT = 602; plug(1, A, "m256", "monome 256"); tick(); tick(); tick(); wait()
  check("split just after the script started: loaded again", #loads==2, #loads)
  TT = 606; unplug(1,A); plug(1, A, "m256", "monome 256"); tick(); tick(); tick(); wait()
  check("not again within 10 s", #loads==2, #loads)
  TT = 700; unplug(1,A); plug(1, A, "m256", "monome 256"); tick(); tick(); tick(); wait()
  check("not when the script started long before", #loads==2, #loads)
  TT = 800; hooks.script_pre_init(); TT = 801; hooks.script_post_init(); unplug(1,A); TT = 801.5; plug(1, A, "m256", "monome 256"); tick(); tick(); tick()
  norns.state.script = "/home/we/dust/code/other/other.lua"; wait()
  check("another script loaded meanwhile: not loaded again", #loads==2 and timers[#timers].freed, #loads)
  norns.state.script, norns.script, metro = old_script, old_sc, old_metro
  clock = nil
end

check("sizes again", g1.cols==16 and g1.rows==8 and g2.cols==16 and names()=="kollektiv 1|kollektiv 2|"..N128.."|none", names())

-- keys
local ev = {}
local function rec(n) return function(x,y,z) ev[#ev+1]=n..":"..x..","..y..","..z end end
local function last() return ev[#ev] end
g1.key, g2.key, g3.key = rec(1), rec(2), rec(3)
local key = function(id,x,y,s) _norns.grid.key(id,x,y,s) end
key(1,16,8,1); check("key top", last()=="1:16,8,1", last())
key(1,1,9,1); check("key bottom", last()=="2:1,1,1", last())
key(1,1,9,0); check("key bottom up", last()=="2:1,1,0", last())
key(1,16,8,0); key(2,3,4,1); check("other grid", last()=="3:3,4,1", last()); key(2,3,4,0)

-- leds
g1:all(5); g1:refresh(); check("all is one part", lit(A)==128 and at(A,1,9)==0, lit(A))
g2:led(1,1,1); g2:led(16,8,15); check("nothing before refresh", at(A,16,16)==0)
g1:all(0); g2:refresh(); check("no half drawn neighbour", lit(A)==130 and at(A,1,9)==1 and at(A,16,16)==15, lit(A))
g1:refresh(); check("cleared", lit(A)==2)
g1:led(17,1,9); g1:led(1,9,9); g1:led(0,1,9); g1:refresh(); check("outside is ignored", lit(A)==2)
g1:led(2,2,4); g1:led(2,2,3,true); g1:refresh(); check("relative", at(A,2,2)==7)
g1:all(-3,true); g1:refresh(); check("all relative", at(A,2,2)==4)
g1:led(3.0,1.0,7.6); g1:refresh(); check("float level", at(A,3,1)==7)
local s=A.sent; g1:refresh(); check("no change, nothing sent", A.sent==s)
g1:intensity(3); check("a script cannot change the brightness", A.int==15, A.int)
g1:all(0); g1:refresh()

-- menu helpers
local menu = menu_reg["kollektiv"]
menu.init()
local main = M.main
local function row(label) for i,r in ipairs(main.rows()) do if r.label==label then return i,r end end end
local function turn(label,d,times) menu.enc(2,1) main.pos=assert(row(label),label) for _=1,times or 1 do menu.enc(3,d) end end
local function val(label) local _,r=row(label) return r and r.value() end
for i=1,#main.rows() do menu.enc(2,1); menu.redraw() end
check("row order", main.rows()[1].label=="kollektiv" and main.rows()[2].label=="layout" and main.rows()[3].label=="brightness" and main.rows()[4].label=="presets")
check("menu values", val("kollektiv"):find("^auto") and val("grid 2 to")=="port 2" and val("kollektiv")=="auto: 256 m256")

-- leds: what the menu shows is what is on the grid, and only on this part
local shown_text = {}
screen = setmetatable({}, {__index=function(_,k) return function(v) if k=="clear" then shown_text={} elseif k=="text" or k=="text_right" then shown_text[#shown_text+1]=v end end end})
local function page() menu.redraw(); return table.concat(shown_text," ") end
g1:all(0); g1:led(1,1,2); g1:refresh()
g2:all(0); for v=0,15 do g2:led(v%8+1, v<8 and 1 or 2, v) end; g2:refresh()
local function out() local t={} for v=0,15 do t[#t+1]=at(A, v%8+1, v<8 and 9 or 10) end return table.concat(t,",") end
check("leds off", out()=="0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15", out())
turn("grid 2 leds",1)
check("4-step", out()=="0,4,4,4,4,8,8,8,8,8,8,8,15,15,15,15", out())
check("other part untouched", at(A,1,1)==2)
check("main row", val("grid 2 leds")=="4-step >")
menu.key(3,1); check("page opens", page()=="GRID 2 LEDS mode 4-step low 1-4 mid 5-11 high 12-15", page())
menu.enc(2,1); menu.enc(2,1); menu.enc(3,-1)
check("mid from 4", page()=="GRID 2 LEDS mode 4-step low 1-3 mid 4-11 high 12-15" and out()=="0,4,4,4,8,8,8,8,8,8,8,8,15,15,15,15", page())
for _=1,30 do menu.enc(3,-1) end; check("no overlap down", page():find("low 1 mid 2%-11"), page())
for _=1,30 do menu.enc(3,1) end; check("no overlap up", page():find("low 1%-10 mid 11 high"), page())
menu.enc(2,9); for _=1,30 do menu.enc(3,1) end; menu.enc(2,1); check("last row", page():find("mid 11%-14 high 15"), page())
menu.enc(2,-1); menu.enc(2,-1); menu.enc(2,-1); menu.enc(3,1)
check("mono", page()=="GRID 2 LEDS mode mono on 1-15" and out()=="0"..(",15"):rep(15), out())
menu.enc(2,1); for _=1,7 do menu.enc(3,1) end
check("mono from 8", page():find("on 8%-15") and out()==("0,"):rep(8)..("15,"):rep(7).."15", out())
menu.enc(2,-1); menu.enc(3,-1); menu.enc(3,-1); check("mode off", page()=="GRID 2 LEDS mode off" and out():find("^0,1,2,3,4,5"), page())
_menu.page=nil; menu.key(2,1); check("K2 goes back to the list", _menu.page==nil and val("kollektiv"):find("^auto") and page():find("grid 2 leds"))
menu.key(2,1); check("K2 leaves the menu", _menu.page=="MODS")
g2:all(0); g2:led(1,1,1); g2:led(16,8,15); g2:refresh(); g1:all(0); g1:refresh()
turn("grid 2 leds",1); check("dim key lifted", at(A,1,9)==4)
turn("grid 1 to",1); check("leds follow the port when grids swap", at(A,1,1)==4 and val("grid 1 leds")=="4-step >" and val("grid 2 leds")=="off >", at(A,1,1))
turn("grid 1 to",-1); check("and back", at(A,1,9)==4 and val("grid 2 leds")=="4-step >")
turn("layout",1); check("leds follow through layouts", val("grid 2 leds")=="4-step >" and at(A,9,16)==4, at(A,9,16))
turn("layout",-1); check("picture after two changes", at(A,1,9)==4 and at(A,16,16)==15 and lit(A)==2, lit(A))
-- a script that turned its own grid keeps that too
g2:rotation(2); g2:led(1,1,15); g2:refresh(); turn("layout",1); check("script rotation is kept", at(A,16,1)==15 and lit(A)==1, lit(A))
turn("layout",-1); g2:rotation(0)
turn("grid 2 leds",-1); g2:all(0); g2:led(1,1,1); g2:led(16,8,15); g2:refresh()

-- presets
local function press(times) for _=1,times or 1 do menu.key(3,1) menu.key(3,0) end end
local function sel(n) for _=1,20 do menu.enc(2,-1) end; for _=2,n do menu.enc(2,1) end end
local function home() for _=1,5 do if #menu.pages>1 then menu.key(2,1) end end end
local function presets_page() home(); menu.enc(2,1); main.pos=row("presets"); press() end
presets_page(); check("empty list", page()=="PRESETS save new", page())
press(); check("asks for a name", entry.heading=="preset name"); entry.cb(nil); check("cancel saves nothing", #M.presets()==0)
presets_page(); press(); entry.cb(" live ")
check("saved, name trimmed", page()=="PRESETS save new live >", page())
presets_page(); press(); entry.cb("live"); check("no double names", page()=="PRESETS save new live > live 2 >", page())
home()
turn("layout",1); turn("grid 2 leds",1); turn("grid 1 to",1); turn("grid 2 rotate",1)
local was=names()
presets_page(); sel(3); press(); check("preset page", page()=="live 2 load  save over  rename  delete ", page())
sel(2); press(); check("save over asks", page():find("save over K3 again")); menu.enc(2,1); menu.enc(2,-1); check("moving away cancels", not page():find("again"))
press(2); check("save over", page():find("save over saved") and M.presets()[2].layout=="2x128lr", page())
menu.key(2,1); sel(2); press(); press(); check("load", page():find("load loaded") and names():find("^kollektiv 1|kollektiv 2|") and M.config().layout==1 and M.leds()[3].mode==0, names())
menu.key(2,1); sel(3); press(); press(); check("load the other", names()==was and M.config().layout==2 and M.leds()[2].mode==0 and M.config().parts["2x128lr"][2].rot==2, names())
menu.key(2,1); sel(2); press(); sel(3); press(); check("rename starts from the name", entry.default=="live"); entry.cb("live 2"); check("rename to a used name", M.presets()[1].name=="live 2 2", M.presets()[1].name)
sel(3); press(); entry.cb("first"); check("rename", page():find("^first load"), page())
sel(4); press(); check("delete asks", #M.presets()==2 and page():find("delete K3 again")); press(); check("delete", #M.presets()==1 and page()=="PRESETS save new live 2 >", page())
for i=1,9 do sel(1); press(); entry.cb("p"..i) end
check("cursor on the new one", page():find("p9 >$"), page()); menu.enc(2,-1); check("scrolls", page():find("p7 > p8 > p9 >"), page())
for i=1,9 do sel(3); press(); sel(4); press(2) end; check("all deleted", #M.presets()==1, #M.presets())
do local f=io.open(TMP.."/kollektiv/presets.lua"); check("preset file", f and not io.open(TMP.."/kollektiv/presets.lua.new")); if f then f:close() end end
sel(2); press(); sel(4); press(2); home()
turn("grid 1 to",-1); turn("grid 2 rotate",-1); turn("grid 1 leds",-1); turn("grid 2 leds",-1); turn("layout",-1)
check("as before the presets", names():find("^kollektiv 1|kollektiv 2|") and val("grid 2 leds")=="off >")
g2:all(0); g2:led(1,1,1); g2:led(16,8,15); g2:refresh(); g1:all(0); g1:refresh()

-- rotation is the same as on a real grid (libmonome), and led/key agree
local function real(r,w,h,x,y) if r==1 then return y,w-1-x elseif r==2 then return w-1-x,h-1-y elseif r==3 then return h-1-y,x end return x,y end
for r=0,3 do
  local w,h = 16,8; if r%2==1 then w,h=8,16 end
  g2:rotation(r)
  check("rot size "..r, g2.cols==w and g2.rows==h, g2.cols)
  local ok=true
  for x=1,w do for y=1,h do
    g2:all(0); g2:led(x,y,15); g2:refresh()
    local X,Y=real(r,w,h,x-1,y-1); X,Y=X+1,Y+9
    if at(A,X,Y)~=15 or lit(A)~=1 then ok=false end
    key(1,X,Y,1); if last()~="2:"..x..","..y..",1" then ok=false end; key(1,X,Y,0)
  end end
  check("rotation "..r, ok)
end
g2:rotation(0)

-- ports: swap, held keys and pictures
g1:all(0); g1:led(1,1,11); g1:refresh(); g2:all(0); g2:led(2,2,12); g2:refresh()
key(1,4,4,1)
turn("grid 1 to",1)
check("swap", names()=="kollektiv 2|kollektiv 1|"..N128.."|none", names())
check("held key let go", last()=="1:4,4,0", last())
local n=#ev; key(1,4,4,0); check("no second release", #ev==n)
check("pictures follow the ports", at(A,1,9)==11 and at(A,2,2)==12 and lit(A)==2)
turn("grid 1 to",-1); check("swap back", names():find("^kollektiv 1|kollektiv 2|") and at(A,1,1)==11)
turn("grid 2 to",1); check("part 2 to 3 gives the 128 its port back", names()=="kollektiv 1|"..N128.."|kollektiv 2|none", names())
turn("grid 2 to",-1,3); check("none", val("grid 2 to")=="none" and names()=="kollektiv 1|"..N128.."|none|none", names())
key(1,1,9,1); key(1,1,9,0)
turn("grid 2 to",1,2); check("back", names()=="kollektiv 1|kollektiv 2|"..N128.."|none", names())

-- saved norns settings never have the parts in them
norns.state.save_state()
local f=io.open(TMP.."/system.state"); local txt=f:read("a"); f:close()
check("state is clean", not txt:find("kollektiv") and txt:find("grid.vports%[2%].name = '"..N128.."'") and txt:find("grid.vports%[1%].name = '"..N256.."'"))
check("ports untouched by saving", names()=="kollektiv 1|kollektiv 2|"..N128.."|none")

-- layouts
local adds, removes = 0, 0
grid.add=function(d) adds=adds+1 end; grid.remove=function(d) removes=removes+1; g1:all(9); g1:refresh() end
key(1,2,2,1); turn("layout",1)
check("layout lr", g1.cols==16 and g1.rows==8 and g2.cols==16 and val("grid 1 rotate")=="90")
check("told the script", adds==2 and removes==2)
check("picture kept in the new layout", lit(A)==128 and at(A,1,1)==9 and at(A,9,1)==0, lit(A))
check("held key let go (layout)", last()=="1:2,2,0", last()); key(1,2,2,0)
g1:all(6); g1:refresh(); local ok=true for y=1,16 do for x=1,16 do if (at(A,x,y)==6)~=(x<=8) then ok=false end end end check("left half", ok)
turn("layout",1); check("3 parts", val("layout")=="128 top + 2x64" and val("grid 3 to")=="port 3" and names()=="kollektiv 1|kollektiv 2|kollektiv 3|"..N128, names())
g1:all(0); g1:refresh(); g1:led(1,1,9); g1:refresh(); check("128 on top", at(A,1,1)==9 and g1.cols==16 and g1.rows==8)
turn("layout",1); check("128 bottom", val("layout")=="128 bottom + 2x64" and g1.cols==16 and g1.rows==8 and g2.cols==8)
g1:all(0); g1:refresh(); g1:led(1,1,9); g1:refresh(); g2:all(0); g2:led(1,1,7); g2:refresh(); check("128 at the bottom, 64s on top", at(A,1,9)==9 and at(A,1,1)==7, at(A,1,9))
turn("layout",1); check("128 left", val("layout")=="128 left + 2x64" and g1.cols==16 and g1.rows==8 and g2.cols==8)
g1:all(0); g1:refresh(); g1:led(1,8,9); g1:refresh(); g2:all(0); g2:led(1,1,7); g2:refresh(); check("128 stands on the left", at(A,8,16)==9 and at(A,9,1)==7 and lit(A)==2, lit(A))
turn("layout",1); check("128 right", val("layout")=="128 right + 2x64")
g1:all(0); g1:refresh(); g1:led(1,8,9); g1:refresh(); g2:all(0); g2:led(1,1,7); g2:refresh(); check("128 stands on the right", at(A,16,16)==9 and at(A,1,1)==7 and lit(A)==2, lit(A))
turn("layout",1); check("4 parts, 128 has no port", names()=="kollektiv 1|kollektiv 2|kollektiv 3|kollektiv 4", names())
check("unplug a grid without port", pcall(unplug,2,B)); check("gone", grid.devices[2]==nil); plug(2,B,"m128","monome 128")
key(1,9,9,1); check("part 4 key", true); key(1,9,9,0)
turn("layout",-1,9); check("first layout again", names()=="kollektiv 1|kollektiv 2|"..N128.."|none", names())

-- unplug and replug while keys are down and a script draws in its callbacks
key(1,5,5,1); g1.key=function(x,y,z) ev[#ev+1]="1:"..x..","..y..","..z; g1:all(z); g1:refresh() end
check("unplug", pcall(unplug,1,A)); check("released", last()=="1:5,5,0", last())
check("ports as before", names()==N256.."|"..N128.."|none|none", names())
check("menu says so", val("kollektiv")=="auto: no 256 found")
check("drawing without a grid", pcall(function() g1:all(3); g1:refresh() end))
plug(5,A,"m256","monome 256"); check("replug", names()=="kollektiv 1|kollektiv 2|"..N128.."|none" and g1.cols==16, names())
key(5,1,1,1); check("keys after replug", last()=="1:1,1,1", last()); key(5,1,1,0)

-- a script change, as norns does it
grid.cleanup(); check("cleanup clears", lit(A)==0 and g1.key==nil)
-- a grid menu change by hand is respected
grid.vports[1].name="none"; grid.update_devices(); check("menu shows devices change", val("grid 1 to")=="none")
turn("grid 1 to",1); check("and can set it back", names()=="kollektiv 1|kollektiv 2|"..N128.."|none", names())

-- off and on without restart
turn("kollektiv",-1); check("off", names()==N256.."|"..N128.."|none|none" and g1.cols==16 and g1.rows==16, names())
g1.key=rec(1); key(5,16,16,1); check("whole 256 again", last()=="1:16,16,1"); key(5,16,16,0)
g1:led(16,16,8); g1:refresh(); check("whole 256 leds", at(A,16,16)==8)
turn("kollektiv",1); check("on", names()=="kollektiv 1|kollektiv 2|"..N128.."|none" and lit(A)==0, names())

-- a second 256 and a "virtual" one stay whole
local D=fake(16,16); plug(7,D,"m257","monome 256"); check("second 256 stays whole", grid.devices[7] and grid.devices[7].rows==16); unplug(7,D)

-- choosing the grid
g1.key=rec(1); g2.key=rec(2); grid.vports[4].name="none"; grid.update_devices()
turn("kollektiv",1); check("256 by name, nothing changes", val("kollektiv")=="256 m256" and names()=="kollektiv 1|kollektiv 2|"..N128.."|none", names())
turn("kollektiv",-1); turn("kollektiv",1,2)
check("the 128 is split", val("kollektiv")=="128 m128" and val("layout")=="2x64" and g1.cols==8 and g1.rows==8 and g2.cols==8, val("kollektiv"))
check("the 256 is whole again", grid.devices[5] and grid.devices[5].rows==16 and grid.devices[2]==nil and names()=="kollektiv 1|kollektiv 2|"..N256.."|none", names())
g1:all(0); g2:all(0); g2:led(8,8,9); g1:refresh(); g2:refresh(); check("128 leds", at(B,16,8)==9 and lit(B)==1, lit(B))
key(2,9,1,1); check("128 keys", last()=="2:1,1,1", last()); key(2,9,1,0)
key(5,9,1,1); check("256 keys go to its own port", last()~="2:1,1,1" or #ev>0); key(5,9,1,0)
turn("layout",1); check("whole 128", val("layout")=="whole" and g1.cols==16 and g1.rows==8 and names()=="kollektiv 1|"..N256.."|none|none", names())
turn("layout",1); check("two layouts for a 128", val("layout")=="whole"); turn("layout",-1); check("2x64 again", val("layout")=="2x64" and g2.cols==8)
turn("grid 1 rotate",1); g1:led(1,1,7); g1:refresh(); check("rotated 64", at(B,1,8)==7, lit(B)); turn("grid 1 rotate",-1)
presets_page(); press(); entry.cb("small"); home()
unplug(2,B); check("missing", val("kollektiv")=="missing grid" and names()==N256.."|"..N128.."|none|none", val("kollektiv").." "..names())
check("layout still fits the choice", val("layout")=="2x64")
turn("kollektiv",1); check("missing stays chosen", val("kollektiv")=="missing grid")
plug(2,B,"m128","monome 128"); check("found again", names()=="kollektiv 1|kollektiv 2|"..N256.."|none" and g1.cols==8, names())
turn("kollektiv",-1,9); check("off: both whole", names()==N256.."|"..N128.."|none|none", names()); turn("kollektiv",1,9)
turn("kollektiv",-1); turn("kollektiv",-1); check("auto takes the 256", val("kollektiv")=="auto: 256 m256" and g1.cols==16 and names()=="kollektiv 1|kollektiv 2|"..N128.."|none", names())
presets_page(); sel(2); press(2); check("preset for another size", page():find("load needs a 128") and g1.cols==16, page()); sel(4); press(2); home()
unplug(5,A); check("auto leaves a 128 whole", grid.devices[2] and val("kollektiv")=="auto: no 256 found" and grid.devices[2].cols==16)
plug(5,A,"m256","monome 256"); check("auto again", names()=="kollektiv 1|kollektiv 2|"..N128.."|none")
do local E=fake(16,16); plug(8,E,"m300","monome 256"); check("auto keeps the first", val("kollektiv")=="auto: 256 m256")
  turn("kollektiv",1,2); check("second 256", val("kollektiv")=="256 m300" and grid.devices[5] and not grid.devices[8] and g1.cols==16, val("kollektiv")); turn("kollektiv",-1,9); turn("kollektiv",1); unplug(8,E) end
do local S=fake(8,8); plug(9,S,"m64","monome 64"); turn("kollektiv",1,9); check("a 64 is no choice", val("kollektiv")=="128 m128", val("kollektiv")); turn("kollektiv",-1,9); turn("kollektiv",1); unplug(9,S) end
-- a 128 that a script has turned
B.rot=1; turn("kollektiv",1,2); check("turned 128", val("kollektiv")=="128 m128" and g1.cols==8 and g2.cols==8 and B.rot==0); turn("kollektiv",-1,2)
grid.vports[4].name="none"; grid.update_devices(); g1.key,g2.key=nil,nil

-- the open menu is drawn again when a grid comes or goes
do
  local drawn=0; local was=_menu.redraw; _menu.redraw=function() drawn=drawn+1 end; _menu.mode=true
  menu.init(); local E=fake(16,16); plug(31,E,"m301","monome 256"); check("redrawn on plug", drawn>0)
  drawn=0; unplug(31,E); check("redrawn on unplug", drawn>0)
  menu.deinit(); drawn=0; plug(31,E,"m301","monome 256"); unplug(31,E); check("not drawn when the menu is closed", drawn==0)
  _menu.redraw=was; _menu.mode=nil; menu.init()
end

-- two 256s: when the one in use is unplugged, the other one takes over at once
do
  local E=fake(16,16); plug(30,E,"m300","monome 256")
  g1:all(0); g1:led(2,2,11); g1:refresh(); unplug(5,A)
  check("the second 256 takes over", val("kollektiv")=="auto: 256 m300" and names():find("^kollektiv 1|kollektiv 2|") and at(E,2,2)==11, val("kollektiv").." "..names())
  plug(5,A,"m256","monome 256"); check("the first waits whole", grid.devices[5] and val("kollektiv")=="auto: 256 m300")
  unplug(30,E); check("and takes over again", val("kollektiv")=="auto: 256 m256" and at(A,2,2)==11 and not grid.devices[5], val("kollektiv"))
  g1:all(0); g1:refresh()
end

-- the grid on the screen of Verdandi. there it takes port 1 when it opens
if grid.set_virtual_slot then
  local V, VN = fake(16,16), "virtual grid"
  local before = names()
  plug(20,V,"m0000001",VN); check("a real grid goes first", val("kollektiv")=="auto: 256 m256" and grid.devices[20])
  unplug(20,V); check("closed: ports as before", names()==before, names())
  unplug(5,A); plug(20,V,"m0000001",VN)
  check("the virtual grid is split", val("kollektiv")=="auto: virtual 256" and names():find("^kollektiv 1|kollektiv 2|"), val("kollektiv").." "..names())
  g1.key,g2.key=rec(1),rec(2); g2:led(1,1,9); g2:refresh(); check("virtual leds", at(V,1,9)==9); key(20,1,9,1); check("virtual keys", last()=="2:1,1,1", last())
  unplug(20,V); check("closing lets go", last()=="2:1,1,0" and not names():find("kollektiv") and not names():find("virtual"), names())
  V=fake(16,8); plug(21,V,"m0000001",VN); check("a virtual 128 stays whole", grid.devices[21] and not names():find("kollektiv"), names())
  turn("kollektiv",1,9); check("or is split when chosen", val("kollektiv")=="virtual 128" and g1.cols==8 and g2.cols==8 and not names():find("virtual"), val("kollektiv").." "..names())
  unplug(21,V); V=fake(8,8); plug(22,V,"m0000001",VN); check("a virtual 64 can't be split", val("kollektiv")=="missing grid" and grid.devices[22]); unplug(22,V)
  V=fake(16,16); plug(23,V,"m0000001",VN); check("chosen, and bigger now", val("kollektiv")=="virtual 256" and g1.cols==16)
  turn("kollektiv",-1,9); check("off: whole", grid.devices[23] and names():find("virtual") and not names():find("kollektiv"), names())
  turn("kollektiv",1); check("on again from its port", names():find("^kollektiv 1|kollektiv 2|") and not names():find("virtual"), names())
  plug(5,A,"m256","monome 256"); check("a real one that comes later waits", val("kollektiv")=="auto: virtual 256"); turn("kollektiv",1); check("and can be chosen", val("kollektiv")=="256 m256" and names():find("^kollektiv 1|") , val("kollektiv").." "..names())
  unplug(23,V); turn("kollektiv",-1); check("as before the virtual grid", names():find("^kollektiv 1|kollektiv 2|") and not names():find("virtual"), names())
  -- closed while kollektiv has moved it: no port is blocked when kollektiv is off
  plug(25,V,"m0000001",VN); turn("kollektiv",1,9); turn("kollektiv",-1); unplug(25,V); turn("kollektiv",-1,9)
  check("no port keeps its name", not names():find("virtual") and names():find("^monome"), names()); turn("kollektiv",1)
  -- the grid in use goes, and another one that fits takes over at once
  unplug(5,A); plug(26,V,"m0000001",VN); check("virtual in use", val("kollektiv")=="auto: virtual 256")
  g1:all(0); g1:led(3,3,12); g1:refresh(); g2:all(0); g2:led(5,5,8); g2:refresh()
  plug(5,A,"m256","monome 256"); check("the real one waits", val("kollektiv")=="auto: virtual 256" and grid.devices[5])
  g1.key=rec(1); key(26,4,4,1); unplug(26,V)
  check("held key let go", last()=="1:4,4,0", last())
  check("the real 256 takes over", val("kollektiv")=="auto: 256 m256" and names():find("^kollektiv 1|kollektiv 2|") and not grid.devices[5], val("kollektiv").." "..names())
  check("with the pictures", at(A,3,3)==12 and at(A,5,13)==8 and lit(A)==2, lit(A))
  key(5,1,1,1); check("keys reach the script", last()=="1:1,1,1", last()); key(5,1,1,0)
  g1:led(6,6,9); g1:refresh(); check("leds are live", at(A,6,6)==9)
  -- the real one goes, nothing is left: whole grids are left alone
  unplug(5,A); check("nothing to split", val("kollektiv")=="auto: no 256 found")
  plug(5,A,"m256","monome 256"); g1.key=nil
  plug(24,V,"m9","virtual"); check("combiner is no choice", select(2,row("kollektiv")) and grid.devices[24]); turn("kollektiv",1,9); check("still none", val("kollektiv")~="virtual 256", val("kollektiv")); turn("kollektiv",-1,9); turn("kollektiv",1); unplug(24,V)
  for i=3,4 do if grid.vports[i].name~=N128 then grid.vports[i].name="none" end end; grid.update_devices(); g1.key,g2.key=nil,nil
end

-- leds are kept for each real grid
turn("grid 2 leds",1); turn("kollektiv",1,2); check("leds of the 128 are its own", val("kollektiv")=="128 m128" and val("grid 2 leds")=="off >", val("grid 2 leds"))
turn("kollektiv",-1,2); check("leds of the 256 are back", val("grid 2 leds")=="4-step >"); turn("grid 2 leds",-1)

-- pages
g2.key=rec(2)
local adds2=0; grid.add=function() adds2=adds2+1 end
local function cc(id,n,v) _norns.midi.event(id,{0xb0,n,v}) end
turn("layout",1,6); check("4x64", val("layout")=="4x64" and g2.cols==8)
turn("grid 2 pages",0); press(); check("page menu", page()=="GRID 2 PAGES acts as own size page button K3 to learn", page())
menu.enc(3,1); check("acts as a 128", g2.cols==16 and g2.rows==8 and adds2>0 and page()=="GRID 2 PAGES acts as 128 page 1/2 page button K3 to learn", page())
for x=1,16 do for y=1,8 do g2:led(x,y,x) end end; g2:refresh()
local function sees(first) for x=1,8 do for y=1,8 do if at(A,8+x,y)~=math.min(15,first+x-1) then return false end end end return true end
check("first half", sees(1)); menu.enc(2,1); menu.enc(3,1); check("second half", sees(9) and page():find("page 2/2"), page())
menu.enc(3,1); check("stops at the last", sees(9)); 
key(5,9,1,1); check("key on page 2", last()=="2:9,1,1", last())
menu.enc(3,-1); check("a held key stays held", last()=="2:9,1,1" and sees(1)); key(5,10,1,1); check("and another on page 1", last()=="2:2,1,1", last()); key(5,9,1,0); check("released where it was pressed", last()=="2:9,1,0", last()); key(5,10,1,0)
-- learn
menu.enc(2,1); press(); check("learning", page():find("press it now")); local seen=midi_seen
_norns.midi.event(1,{0xf8}); check("clock is no button", page():find("press it now") and midi_seen==seen+1); cc(1,44,0); cc(1,44,127)
check("learned", page():find("cc 44 ch 1") and midi_seen==seen+2, page()); cc(1,44,0); check("only a press counts", sees(1)); cc(1,44,127); check("next page", sees(9)); check("scripts get it", midi_seen==seen+4, midi_seen-seen)
cc(1,44,0); cc(1,44,127); check("and around", sees(1)); cc(2,44,127); _norns.midi.event(1,{0xb1,44,127}); _norns.midi.event(1,{0x90,44,99}); check("other device, channel, kind", sees(1))
press(); menu.key(2,1); cc(1,50,127); check("leaving stops learning", M.config().views[3].button.num==44)
check("E3 on the main row", val("grid 2 pages")=="1/2 >"); turn("grid 2 pages",1); check("page from the main list", sees(9)); turn("grid 2 pages",-1)
-- as a 256: four pages, and rotation of the window
turn("grid 2 pages",0); press(); menu.enc(2,-1); menu.enc(3,1); check("as a 256", g2.cols==16 and g2.rows==16 and page():find("1/4"), page())
for r=0,3 do for sr=0,3 do
  home(); turn("grid 2 rotate",-1,3); turn("grid 2 rotate",1,r); g2:rotation(sr); local ok,n=true,0
  for pg=1,4 do for gx=9,16 do for gy=1,8 do key(5,gx,gy,1); local x,y=last():match("^2:(%d+),(%d+),1"); key(5,gx,gy,0)
    g2:all(0); g2:led(tonumber(x),tonumber(y),15); g2:refresh(); if at(A,gx,gy)~=15 then ok=false end; n=n+1 end end; cc(1,44,127) end
  check("led and key agree, turned "..r.." "..sr, ok and n==256)
end end
g2:rotation(0); turn("grid 2 rotate",-1,3)
g2:all(0); g2:led(9,9,15); g2:refresh(); cc(1,44,127); cc(1,44,127); check("page 3 is below page 1", at(A,9,1)==0); cc(1,44,127); check("page 4", at(A,9,1)==15); cc(1,44,127)
-- the size stays when the layout changes, and the setting follows the port
turn("grid 2 pages",0); press(); menu.enc(3,-1); home(); g2:all(0); g2:led(12,3,10); g2:refresh(); adds2=0
turn("layout",-1,9); check("same picture on a whole 128", at(A,12,11)==10 and val("grid 2 pages")=="all fits >" and g2.cols==16, val("grid 2 pages"))
turn("layout",1,6); turn("grid 2 to",-1); check("swapped: pages follow", val("grid 1 pages")=="1/2 >" and g2.cols==16 and g1.cols==8, val("grid 1 pages")); turn("grid 2 to",1)
presets_page(); press(); entry.cb("paged"); home(); turn("grid 2 pages",0); press(); menu.enc(3,-1); check("own size again", g2.cols==8 and page()=="GRID 2 PAGES acts as own size page button cc 44 ch 1", page())
presets_page(); sel(2); press(2); check("preset has the pages", g2.cols==16 and M.config().views[3].as==128); sel(4); press(2); home()
turn("grid 2 pages",0); press(); menu.enc(2,1); menu.enc(2,1); 
for _,d in ipairs{1,-1} do menu.enc(3,d); check("E3 asks first", page():find("K3 to clear") and M.config().views[3].button); menu.enc(2,-1); menu.enc(2,1); check("moving away keeps it", page():find("cc 44 ch 1"), page()) end
menu.enc(3,1); menu.key(2,1); press(); menu.enc(2,1); menu.enc(2,1); check("going back keeps it", page():find("cc 44 ch 1"), page())
press(); check("K3 alone learns again", page():find("press it now")); press()
menu.enc(3,1); press(); check("button cleared", page():find("K3 to learn") and not M.config().views[3].button, page()); menu.enc(3,1); check("nothing to clear", page():find("K3 to learn")); press(); cc(2,7,127); home()
turn("layout",-1,9); grid.add=function() end


-- map controls
do
  math.pow = math.pow or function(a, b) return a ^ b end -- norns has the 5.1 functions
  norns.pmap = { data = {} }; _menu.binarystates = { triggered = {}, on = {} }
  params = require('core/paramset').new()
  local cs = require 'core/controlspec'
  params:add_control("cutoff", "cutoff", cs.new(20, 20000, 'exp', 0, 1000, 'hz'))
  params:add_binary("loop", "loop", "toggle", 0)
  params:add_option("mode", "mode", { "a", "b", "c" }, 1)
  params:add_number("level", "level", 0, 7, 0)
  params:add_trigger("go", "go")
  local fired = 0; params:set_action("go", function() fired = fired + 1 end)
  params:add_binary("gate", "gate", "momentary", 0)
  params:add_number("steps", "steps", 1, 16, 4)
  params:add_group("fx", "fx", 2)
  params:add_number("fx_amt", "fx amt", 0, 10, 0)
  params:add_option("fx_route", "fx route", { "off", "output 1", "output 2" }, 1)
  -- two params with one id, as orgnwrms has: the second is the one lookup finds
  local resets = { a = 0, b = 0 }
  params:add { id = "reset", type = "binary", behavior = "trigger", action = function() resets.a = resets.a + 1 end }
  local first_reset = params.params[#params.params]
  params:add { id = "reset", type = "binary", behavior = "trigger", action = function() resets.b = resets.b + 1 end }
  norns.state.name = "test/test script"; hooks.script_post_init()
  check("notes group in PARAMS", params.lookup["kollektiv_notes"] and params.lookup["kollektiv_p2_scale"], tostring(params.lookup["kollektiv_notes"]))
  local T = 0; M.set_now(function() return T end)
  local ON_FAST, OFF_FAST, ON_SLOW, OFF_SLOW = 0.1, 0.3, 0.1, 0.7
  local function blink(t) T = t; M.draw() end
  local function bottom(v) local n=0 for x=1,16 do for y=9,16 do if at(A,x,y)==v then n=n+1 end end end return n end
  local function k(x,y) key(5,x,y+8,1); key(5,x,y+8,0) end
  local list = function() return M.ctl.maps["2x128tb"][2] or {} end
  local function fn_at(x,y) for _,c in ipairs(list()) do if c.x==x and c.y==y then return c.fn, c end end end
  local function go(label) local t=menu.pages[#menu.pages] for i,r in ipairs(t.rows()) do if r.label==label then t.pos=i return true end end end
  local function controls_page(n) home(); turn("grid "..(n or 2).." controls",0); press() end
  local function mapping(on, n) controls_page(n); if not on and not M.ctl.mapping[n or 2] then home() return end
    if on then if M.ctl.sel[n or 2] then menu.key(2,1) end; check("row start", go("start mapping")) end
    press(); home() end
  home(); menu.init()
  check("before: grid 2 on port 2", val("grid 2 to")=="port 2")
  turn("grid 2 to",1,3); check("map controls", val("grid 2 to")=="map controls" and grid.devices[9002]==nil and not names():find("kollektiv 2"), names())
  check("its rows", val("grid 2 controls")==">" and not row("grid 2 pages") and row("grid 2 controls")==row("grid 2 to")+1)
  turn("grid 2 controls",1); check("E3 does not start mapping", not M.ctl.mapping[2])
  turn("grid 2 to",1); check("the last choice", val("grid 2 to")=="map controls")
  check("dark with no controls", bottom(0)==128)
  g2.key=rec(2); local n=#ev; key(5,1,9,1); key(5,1,9,0); check("no keys reach a script", #ev==n)
  -- map mode
  controls_page(); check("start view", page()=="GRID 2 CONTROLS  test sc.. start mapping K3 edit a mapping press it clear all none saved: data/kol../controls/", page())
  go("start mapping"); press(); check("mapping view", page()=="MAPPING GRID 2 press a key next to it: step pair further on: fader K3 stop mapping" and menu.pages[#menu.pages].mark, page()); home()
  blink(OFF_FAST); check("mapping: empty keys glow", val("grid 2 controls")=="MAPPING" and bottom(4)==128, bottom(4))
  k(1,1); blink(ON_FAST); check("waiting key blinks", at(A,1,9)==15); blink(OFF_FAST); check("and off", at(A,1,9)==0)
  params:set("cutoff", 500); check("a script change maps nothing", #list()==0)
  params:delta("cutoff", 3); check("a turn maps it", #list()==1 and fn_at(1,1)=="set" and M.ctl.waiting==nil)
  blink(ON_SLOW); check("set value: low, slow blink", at(A,1,9)==4); blink(OFF_SLOW); check("set value off phase", at(A,1,9)==0)
  k(2,1); params:delta("loop",1); check("binary toggle", fn_at(2,1)=="toggle"); blink(OFF_SLOW); check("toggle steady high", at(A,2,9)==15)
  k(3,1); params:delta("mode",1); check("option: next value", fn_at(3,1)=="next"); blink(ON_SLOW); check("next: mid", at(A,3,9)==9)
  k(4,1); params:delta("gate",1); check("momentary: hold", fn_at(4,1)=="hold"); blink(OFF_SLOW); check("hold steady mid", at(A,4,9)==9)
  _menu.mode=nil; k(5,1); params:set("go"); check("trigger set by a script maps nothing", #list()==4)
  _menu.mode=true; params:set("go"); check("trigger pressed in params", fn_at(5,1)=="trigger"); _menu.mode=nil
  -- the first of two params with the same id
  k(7,1); first_reset:delta(1); local _, rc = fn_at(7,1); check("same id: the right param is mapped", rc and rc.fn=="trigger" and rc.index and params.params[rc.index]==first_reset, rc and rc.index)
  resets.a, resets.b = 0, 0
  -- a fader: hold one key, press another in its row
  key(5,1,11,1); key(5,8,11,1); key(5,8,11,0); key(5,1,11,0)
  check("fader waits", M.ctl.waiting and M.ctl.waiting.x2==8); blink(ON_FAST); local ok=true for x=1,8 do if at(A,x,11)~=15 then ok=false end end check("its keys blink", ok)
  params:delta("level",1); check("fader mapped", fn_at(1,3)=="fader" and select(2,fn_at(1,3)).x2==8); blink(ON_FAST); check("fader fast", at(A,5,11)==15); blink(OFF_FAST); check("fader off phase", at(A,5,11)==0)
  -- a fader from a mapped key, up a column: the first key is the low end
  k(6,8); k(6,5); params:delta("steps",1)
  local _, f = fn_at(6,8); check("vertical fader", f and f.fn=="fader" and f.x2==6 and f.y2==5 and #list()==8, #list())
  local before = params:get("level"); params:delta("cutoff",1); check("waiting ends after mapping", #list()==8 and params:get("level")==before)
  -- pressing keys never changes a mapped fader
  k(1,3); k(5,3); local _, lf = fn_at(1,3); check("a mapped fader keeps its length", lf and lf.x2==8 and M.ctl.waiting and M.ctl.waiting.c==lf and M.ctl.waiting.x2==8, lf and lf.x2)
  M.ctl.waiting = nil; M.ctl.sel[2] = f
  -- play
  controls_page(); menu.enc(2,1); press(); check("after mapping: the last mapped key", page():find("^GRID 2  mapping 6,8 param steps function fader"), page()); home()
  blink(0)
  check("play mode", val("grid 2 controls")==">" and not M.ctl.mapping[2])
  params:set("loop",0); k(2,1); check("toggle on", params:get("loop")==1 and at(A,2,9)==15)
  k(2,1); check("toggle off", params:get("loop")==0 and at(A,2,9)==4)
  local stored = select(2,fn_at(1,1)).value; params:set("cutoff",20); M.draw(); check("set value idle", at(A,1,9)==9)
  k(1,1); check("set value sets", math.abs(params:get_raw("cutoff")-stored)<0.001 and at(A,1,9)==15, params:get_raw("cutoff"))
  params:set("mode",3); k(3,1); check("next value wraps", params:get("mode")==1); k(3,1); check("next", params:get("mode")==2)
  key(5,4,9,1); check("hold down", params:get("gate")==1 and at(A,4,9)==15); key(5,4,9,0); check("hold up", params:get("gate")==0 and at(A,4,9)==4)
  local was=fired; k(5,1); check("trigger", fired==was+1)
  resets.a, resets.b = 0, 0; k(7,1); check("same id: plays the right one", resets.a==1 and resets.b==0, resets.a.." "..resets.b)
  local _, lc = fn_at(2,1); local keep = lc.index; lc.index = 1; params:set("loop",0); k(2,1); check("moved param: found by its id", params:get("loop")==1); k(2,1); lc.index = keep
  k(5,3); check("fader", params:get("level")==4 and at(A,5,11)==15 and at(A,6,11)==2 and at(A,1,11)==6, params:get("level"))
  k(8,3); check("fader top", params:get("level")==7); k(1,3); check("fader bottom", params:get("level")==0 and at(A,1,11)==15 and at(A,2,11)==2)
  k(6,8); check("vertical: bottom is low", params:get("steps")==1); k(6,5); check("vertical top", params:get("steps")==16)
  params:set("level",7); M.draw(); check("follows the param", at(A,8,11)==15)
  check("empty keys dark in play", at(A,16,16)==0)
  -- 4-step and mono
  turn("grid 2 leds",1); M.draw(); check("4-step levels", at(A,2,9)==4 and at(A,8,11)==15 and at(A,3,9)==8)
  turn("grid 2 leds",1); M.draw(); check("mono: off keys dark", at(A,2,9)==0 and at(A,3,9)==0 and at(A,8,11)==15)
  mapping(true); blink(OFF_FAST); check("mono map mode", at(A,16,16)==0 and at(A,4,9)==15 and at(A,2,9)==15 and at(A,1,9)==15)
  mapping(false); menu.init(); turn("grid 2 leds",0); press(); check("leds page: mode and pulse", page()=="GRID 2 LEDS mode mono pulse 3x", page()); home(); turn("grid 2 leds",-1,2)
  -- the controls page
  controls_page(); k(6,8); check("a fader key", page()=="GRID 2  mapping 6,8 param steps function fader length 4 keys low 1", page())
  params:set("loop",0); k(2,1); check("pressing chooses, doesn't play", params:get("loop")==0 and page()=="GRID 2  mapping 2,1 param loop function toggle clear K3", page())
  menu.key(2,1); check("K2: back to the start", page():find("^GRID 2 CONTROLS  test sc.. start mapping") and #menu.pages==2, page())
  k(9,1); check("empty key", page():find("key 9,1 not mapped"), page())
  _menu.mode=false; params:set("loop",0); k(2,1); check("menu not on the screen: keys play", params:get("loop")==1); k(2,1); _menu.mode=nil
  k(2,1); go("function"); menu.enc(3,1); check("picked, not given yet", fn_at(2,1)=="toggle" and page():find("function momentary %*"), page())
  menu.enc(2,1); menu.enc(2,-1); check("E2 away drops it", not page():find("%*") and fn_at(2,1)=="toggle", page())
  menu.enc(3,1); k(3,1); k(2,1); check("another key drops it", not page():find("%*") and fn_at(2,1)=="toggle", page())
  params:set("loop",0); k(2,1); check("the edited key plays", params:get("loop")==1); k(2,1); check("and again", params:get("loop")==0)
  k(2,1); go("function"); menu.enc(3,1); press(); check("function to hold", fn_at(2,1)=="hold" and page():find("function momentary"), page())
  menu.enc(3,1); check("a toggle param has no more", fn_at(2,1)=="hold")
  k(1,1); go("value"); check("set value row", page():find("value") and page():find("hz"), page())
  local v=select(2,fn_at(1,1)).value; menu.enc(3,1); check("value changes", select(2,fn_at(1,1)).value>v)
  -- change to a fader: then the end key
  go("function"); menu.enc(3,1); menu.enc(3,1); press(); check("asks for the end key", page():find("param cutoff function fader press the end key") and fn_at(1,1)=="set", page())
  blink(OFF_FAST); check("row and column glow", at(A,9,9)==9 and at(A,1,16)==9 and at(A,2,9)==4, at(A,9,9))
  home(); check("leaving cancels", fn_at(1,1)=="set" and M.ctl.want_end==nil)
  controls_page(); k(1,1); go("function"); menu.enc(3,1); menu.enc(3,1); press(); k(3,2); check("not in line: ignored", M.ctl.want_end)
  k(3,1); check("covers keys: asks", page():find("replaces 2 mappings K3") and fn_at(2,1)=="hold", page())
  press(); check("fader made", fn_at(1,1)=="fader" and not fn_at(2,1) and not fn_at(3,1) and #list()==6, #list())
  check("length row", page():find("length 3 keys") and menu.pages[#menu.pages].rows()[menu.pages[#menu.pages].pos].label=="length", page())
  menu.enc(3,-1); check("shorter", select(2,fn_at(1,1)).x2==2 and page():find("2 keys")); menu.enc(3,1); check("longer", select(2,fn_at(1,1)).x2==3)
  menu.enc(3,1); check("onto a mapped key asks", page():find("replaces 1 mapping K3") and select(2,fn_at(1,1)).x2==3, page())
  menu.key(2,1); controls_page(); k(1,1)
  -- range
  check("full range at first", page():find("low 20.0 hz") or page():find("low 20 hz"), page())
  go("high"); for _=1,20 do menu.enc(3,-1) end; go("low"); for _=1,10 do menu.enc(3,1) end
  local c1=select(2,fn_at(1,1)); check("range set", math.abs(c1.lo-0.1)<0.001 and math.abs(c1.hi-0.8)<0.001, tostring(c1.lo).." "..tostring(c1.hi))
  for _=1,200 do menu.enc(3,1) end; check("low stays below high", c1.lo<c1.hi)
  go("high"); local hi0=c1.hi; menu.key(3,1); menu.enc(3,-1); menu.key(3,0); check("K3 held: fine step", math.abs(hi0-c1.hi-0.0005)<0.00001, hi0-c1.hi)
  menu.enc(3,1); check("normal step again", math.abs(c1.hi-hi0-0.0095)<0.00001, c1.hi-hi0); c1.hi=hi0
  go("low"); for _=1,200 do menu.enc(3,-1) end; go("low"); for _=1,10 do menu.enc(3,1) end
  home(); k(1,1); check("first key is low", math.abs(params:get_raw("cutoff")-0.1)<0.001); k(3,1); check("end key is high", math.abs(params:get_raw("cutoff")-0.8)<0.001)
  k(2,1); check("between", math.abs(params:get_raw("cutoff")-0.45)<0.001)
  params:set_raw("cutoff",0.95); M.draw(); check("above: all lit", at(A,1,9)==8 and at(A,2,9)==11 and at(A,3,9)==15, at(A,1,9))
  params:set_raw("cutoff",0); M.draw(); check("below: first only", at(A,1,9)==15 and at(A,2,9)==2)
  -- the range is saved, and a new fader starts with the full range
  M.ctl.maps={}; hooks.script_post_init(); c1=select(2,fn_at(1,1)); check("range is saved", c1 and math.abs(c1.hi-0.8)<0.001)
  controls_page(); k(1,1); go("function"); menu.enc(3,-1); menu.enc(3,-1); press(); check("back from fader keeps the first key", fn_at(1,1)=="set" and select(2,fn_at(1,1)).x2==nil and select(2,fn_at(1,1)).hi==nil)
  go("clear"); check("clear shows K3", page():find("clear K3$"), page()); press(); check("one K3 does not clear", #list()==6 and page():find("clear K3 again to clear"), page())
  go("function"); go("clear"); menu.enc(2,-1); menu.enc(2,1); check("E2 away stops it", page():find("clear K3$"), page()); press(); press(); check("cleared", #list()==5 and page():find("^GRID 2 CONTROLS  test sc.. start mapping"), page())
  home()
  -- guided mapping: choose the param on the page
  controls_page(); if M.ctl.sel[2] then menu.key(2,1) end; go("start mapping"); press()
  local function has(label) local t=menu.pages[#menu.pages] for _,r in ipairs(t.rows()) do if r.label==label then return true end end end
  k(10,6); check("one key waits", page():find("^MAP key 10,6") and has("> fx"), page())
  check("groups hide their params", not has("fx amt"))
  go("> fx"); press(); check("inside the group", page():find("fx amt 0") and page():find("fx route off"), page())
  menu.key(2,1); check("K2: out of the group", page():find("> fx") and M.ctl.waiting, page())
  go("> fx"); press(); go("fx route"); press(); local _, gc = fn_at(10,6)
  check("mapped from the list", gc and gc.fn=="next" and M.ctl.waiting==nil and page():find("^MAPPING GRID 2 mapped: fx route next value"), page())
  -- a step pair: the first key is down
  k(11,6); k(12,6); check("step pair waits", page():find("^MAP step 11,6 12,6"), page())
  go("> fx"); press(); go("fx route"); press(); local _, sc = fn_at(11,6)
  check("step mapped", sc and sc.fn=="step" and sc.x2==12 and sc.y2==6, sc and sc.fn)
  k(13,6); k(13,7); go("> fx"); press(); go("fx amt"); press(); local _, vc = fn_at(13,6)
  check("vertical, the first key is down", vc and vc.fn=="step" and vc.x2==13 and vc.y2==7, vc and vc.y2)
  -- a fader waits, further along
  k(1,7); k(5,7); check("fader waits", page():find("^MAP fader 5 keys"), page())
  go("loop"); check("a param that can't be one", page():find("loop no fader"), page()); press(); check("is not mapped", M.ctl.waiting and not fn_at(1,7))
  menu.key(2,1); check("K2 lets it go", M.ctl.waiting==nil and page():find("^MAPPING GRID 2"), page())
  k(2,8); k(9,8); check("over mapped keys: says so", page():find("replaces"), page()); menu.key(2,1)
  check("bottom line", page():find("K3 stop mapping$"), page()); press(); home()
  -- playing step
  params:set("fx_route",1); blink(0); check("at the first option: down is dark", at(A,11,14)==2 and at(A,12,14)==8, at(A,11,14))
  k(12,6); check("up", params:get("fx_route")==2); k(12,6); check("up again", params:get("fx_route")==3)
  blink(0); check("at the last: up is dark", at(A,12,14)==2 and at(A,11,14)==8); k(12,6); check("stops at the end", params:get("fx_route")==3)
  k(11,6); check("down", params:get("fx_route")==2)
  key(5,12,14,1); M.draw(); check("pressed: bright", at(A,12,14)==15); key(5,12,14,0)
  do
    local cos = {}
    clock = { run = function(f) cos[#cos+1] = coroutine.create(f) return #cos end, sleep = function() coroutine.yield() end }
    local function tick() for _,co in ipairs(cos) do if coroutine.status(co)~="dead" then assert(coroutine.resume(co)) end end end
    params:set("fx_amt",0); key(5,13,15,1); check("held: one step at once", params:get("fx_amt")==1)
    tick(); check("then it waits", params:get("fx_amt")==1)
    tick(); check("held: repeats", params:get("fx_amt")==2); tick(); check("and on", params:get("fx_amt")==3)
    key(5,13,15,0); tick(); tick(); check("let go: stops", params:get("fx_amt")==3)
    k(13,6); check("down key", params:get("fx_amt")==2)
    clock = nil
  end
  -- step size and range
  controls_page(); if M.ctl.sel[2] then menu.key(2,1) end; k(13,6)
  check("step page", page():find("^GRID 2  mapping 13,6 param fx amt function step step size 1 click"), page())
  go("step size"); menu.enc(3,1); check("step size 2", select(2,fn_at(13,6)).size==2 and page():find("2 clicks"), page())
  go("low"); menu.enc(3,2); menu.enc(3,1); go("high"); for _=1,3 do menu.enc(3,-1) end
  local st=select(2,fn_at(13,6)); check("range set", math.abs(st.lo-0.2)<0.001 and math.abs(st.hi-0.7)<0.001, tostring(st.lo).." "..tostring(st.hi)); home()
  params:set("fx_amt",2); k(13,7); check("2 clicks up", params:get("fx_amt")==4); k(13,7); check("again", params:get("fx_amt")==6)
  k(13,7); check("stops at high", params:get("fx_amt")==7, params:get("fx_amt")); blink(0); check("at high: up key dark", at(A,13,15)==2 and at(A,13,14)==8)
  for _=1,5 do k(13,6) end; check("stops at low", params:get("fx_amt")==2, params:get("fx_amt")); blink(0); check("at low: down key dark", at(A,13,14)==2)
  -- the pulse: faster the closer the param is to the key's end
  check("pulse: 3x slower by default", M.leds()[6].pulse==3)
  M.leds()[6].pulse = 1
  params:set("fx_amt",6); blink(0.25); local up_fast = at(A,13,15); local down_slow = at(A,13,14)
  check("closer to high: the up key pulses faster", up_fast < down_slow, up_fast.." "..down_slow)
  turn("grid 2 leds",1); blink(0); check("4-step: at rest mid", at(A,13,14)==8 and at(A,13,15)==8); blink(0.4); check("4-step: pulses to low", at(A,13,15)==4, at(A,13,15))
  turn("grid 2 leds",1); blink(0); check("mono: at rest on", at(A,13,14)==15); params:set("fx_amt",2); blink(0); check("mono: at an end dark", at(A,13,14)==0)
  turn("grid 2 leds",-1,2)
  -- slower pulses, and steady
  params:set("fx_amt",5); M.leds()[6].pulse = 3; blink(0); local r3 = at(A,13,14); blink(0.75); local h3 = at(A,13,14)
  M.leds()[6].pulse = 1; blink(0.75); local h1 = at(A,13,14)
  check("3x: slower to fade", h3 > h1, h3.." "..h1)
  controls_page(); if M.ctl.sel[2] then menu.key(2,1) end; home(); turn("grid 2 leds",0); press()
  local lp=menu.pages[#menu.pages]; for i,r in ipairs(lp.rows()) do if r.label=="pulse" then lp.pos=i end end
  for _=1,10 do menu.enc(3,1) end; check("pulse: steady", page():find("pulse steady") and M.leds()[6].pulse==0, page())
  for t=0,2,0.3 do blink(t); check("steady: no pulse", at(A,13,14)==8 and at(A,13,15)==8) end
  menu.enc(3,-1); check("8x", page():find("pulse 8x")); for _=1,10 do menu.enc(3,-1) end; check("1x", page():find("pulse 1x") and M.leds()[6].pulse==1, page())
  home()
  do
    local cos, slept = {}, {}
    clock = { run = function(f) cos[#cos+1] = coroutine.create(f) return #cos end, sleep = function(t) slept[#slept+1] = t coroutine.yield() end }
    local function tick() for _,co in ipairs(cos) do if coroutine.status(co)~="dead" then assert(coroutine.resume(co)) end end end
    local st2=select(2,fn_at(13,6)); st2.size, st2.lo, st2.hi = nil, nil, nil
    params:set("fx_amt",0); key(5,13,15,1); for _=1,60 do tick() end
    check("faster the longer it is held", slept[1]==0.4 and math.abs(slept[2]-1/12)<1e-9 and math.abs(slept[#slept]-1/50)<1e-9, #slept)
    key(5,13,15,0); clock = nil
  end
  -- K3 on param: another param for the same keys
  do
    controls_page(); if M.ctl.sel[2] then menu.key(2,1) end; k(13,6)
    go("param"); press(); check("the param list", page():find("^MAP again 13,6") and page():find("K3 map   K2 back$"), page())
    menu.key(2,1); check("K2: back, nothing changed", page():find("^GRID 2  mapping 13,6 param fx amt"), page())
    go("param"); press(); go("level"); press(); local _, rc = fn_at(13,6)
    check("another param, still a step pair", rc and rc.id=="level" and rc.fn=="step" and rc.x2==13 and rc.y2==7 and page():find("^GRID 2  mapping 13,6 param level"), page())
    go("param"); press(); go("> fx"); press(); menu.key(2,1); check("K2: out of the group first", page():find("^MAP again 13,6"), page())
    go("> fx"); press(); go("fx amt"); press(); check("and back", select(2,fn_at(13,6)).id=="fx_amt")
    local _, c1 = fn_at(10,6); local fn1 = c1.fn; c1.fn = "toggle"
    menu.key(2,1); k(10,6); go("param"); press(); go("level"); press(); check("a single key keeps its function", c1.id=="level" and c1.fn=="toggle", c1.fn)
    go("param"); press(); go("go"); press(); check("unless the param can't have it", c1.id=="go" and c1.fn=="trigger", c1.fn)
    go("param"); press(); go("> fx"); press(); go("fx route"); press(); c1.fn = fn1; M.save_controls(); home()
    check("back as it was", c1.id=="fx_route" and c1.fn=="next")
  end
  -- the LED clock: stopped without the cleanup hook, it starts again
  do
    local ran = 0
    clock = { threads = {}, run = function(f) local id = #clock.threads + 1; clock.threads[id] = f; ran = ran + 1; return id end, sleep = function() end }
    hooks.script_post_init(); local first = ran
    clock.threads = {}; hooks.script_post_init()
    check("a stopped LED clock starts again", ran == first + 1, ran)
    clock.threads = {}; key(5,1,16,1); key(5,1,16,0); check("also at a key press", ran == first + 2, ran)
    clock = nil; M.ctl.ticker = nil
  end
  -- the bottom line while a key waits
  mapping(true); controls_page(); k(9,7); check("list: bottom line", page():find("K3 map   K2 back, K3 stop$"), page())
  menu.key(2,1); menu.enc(2,1); press(); check("K3 on any row stops", not M.ctl.mapping[2]); home()

  -- playing a fader on the page never changes it
  controls_page(); k(1,3); key(5,1,11,1); key(5,5,11,1); key(5,5,11,0); key(5,1,11,0)
  local _, pf = fn_at(1,3); check("played on the page, same length", pf and pf.x2==8 and params:get("level")==4, pf and pf.x2); home()

  -- the middle zone of a step pair: both keys pulse together
  do
    M.leds()[6].pulse = 1; params:set("fx_amt",5)
    local same = true
    for t=0,3,0.13 do blink(t); if at(A,13,14)~=at(A,13,15) then same=false end end
    check("in the middle both keys pulse together", same)
    params:set("fx_amt",3); local differ = false
    for t=0,3,0.13 do blink(t); if at(A,13,14)~=at(A,13,15) then differ=true end end
    check("outside the middle they don't", differ)
    M.leds()[6].pulse = 0; params:set("fx_amt",5); blink(0); check("steady: brighter in the middle", at(A,13,14)==11 and at(A,13,15)==11, at(A,13,14))
    params:set("fx_amt",3); blink(0); check("steady: rest outside", at(A,13,14)==8)
    M.leds()[6].pulse = 3
  end
  -- fader slew and cycle
  do
    local _, fc = fn_at(1,3)
    controls_page(); if M.ctl.sel[2] then menu.key(2,1) end; k(1,3)
    local function rowval(label) local t=menu.pages[#menu.pages] for _,r in ipairs(t.rows()) do if r.label==label then return r.value() end end end
    check("slew rows", rowval("slew")=="off" and rowval("sync")=="seconds" and rowval("cycle")=="needs slew", tostring(rowval("slew")))
    go("cycle"); menu.enc(3,1); check("no cycle without slew", not fc.cycle)
    go("slew"); for _=1,10 do menu.enc(3,1) end; check("slew 1 s", fc.slew==1 and page():find("slew 1 s"), page())
    menu.enc(3,1); check("1.5 s", fc.slew==1.5); menu.enc(3,-1); check("back to 1 s", fc.slew==1)
    menu.k3 = true; menu.enc(3,1); menu.k3 = nil; check("fine: a tenth of a step", math.abs(fc.slew-1.05)<1e-9, fc.slew); menu.enc(3,-1); check("and back to the list", fc.slew==1, fc.slew)
    home()
    params:set("level",0); T=100; k(8,3); check("slew: it doesn't jump", params:get("level")==0)
    T=100.5; M.move(); check("half the time, half way", params:get("level")==4 or params:get("level")==3, params:get("level"))
    k(1,3); check("another key: turns from where it is", M.ctl.move[fc] and M.ctl.move[fc].to==0)
    T=101.5; M.move(); check("and arrives", params:get("level")==0 and not M.ctl.move[fc], params:get("level"))
    -- beats and cycle
    local B = 0
    clock = { get_beats = function() return B end }
    controls_page(); k(1,3); go("sync"); menu.enc(3,1); check("beats: 1 bar", fc.sync=="beat" and fc.slew==4 and page():find("slew 1 bar"), page())
    go("cycle"); menu.enc(3,1); check("cycle on", fc.cycle and page():find("cycle on"), page()); home()
    B=0; M.move(); check("a bar line: low", params:get("level")==0)
    B=2; M.move(); check("half a bar: high", params:get("level")==7)
    B=3; M.move(); check("and down", params:get("level")==4 or params:get("level")==3, params:get("level"))
    B=4; M.move(); check("next bar line: low", params:get("level")==0)
    B=10; M.move(); check("at high", params:get("level")==7)
    k(1,3); check("a key: it jumps there", params:get("level")==0)
    B=11; M.move(); check("and cycles on, up", params:get("level")==4 or params:get("level")==3, params:get("level"))
    controls_page(); k(1,3); go("sync"); menu.enc(3,-1); check("seconds, with Hz", fc.slew==1 and page():find("slew 1 s  1 Hz"), page()); home()
    M.save_controls(); M.ctl.maps={}; hooks.script_post_init(); local _, f2 = fn_at(1,3)
    check("saved", f2 and f2.slew==1 and f2.cycle and f2.sync==nil, f2 and tostring(f2.slew))
    controls_page(); k(1,3); go("slew"); for _=1,20 do menu.enc(3,-1) end; check("slew off: no cycle", f2.slew==nil and f2.cycle==nil and rowval("cycle")=="needs slew", page())
    home(); clock = nil; M.save_controls()
  end

  -- clear all, with K3 twice
  do
    local before = #list()
    controls_page(); if M.ctl.sel[2] then menu.key(2,1) end
    go("clear all"); check("clear all row", page():find("clear all "..before.." mappings  K3"), page())
    press(); check("asks first", #list()==before and page():find("clear "..before.." mappings%? K3 again"), page())
    menu.enc(2,-1); menu.enc(2,1); check("E2 away: no", page():find("clear all "..before.." mappings"), page())
    local saved = {} for i,c in ipairs(list()) do saved[i] = c end
    go("clear all"); press(); press(); check("all cleared", #list()==0 and page():find("clear all none"), page())
    M.draw(); check("grid 2 dark", bottom(0)==128, bottom(0))
    for i,c in ipairs(saved) do list()[i] = c end
    M.save_controls(); home()
  end

  -- saved for the script, and loaded with it
  local f=io.open(TMP.."/kollektiv/controls/test_test_script.lua"); check("saved", f); if f then f:close() end
  M.ctl.maps={}; hooks.script_post_init(); check("loaded again", #list()==8 and fn_at(5,1)=="trigger" and fn_at(11,6)=="step", #list())
  norns.state.name="other"; hooks.script_post_init(); check("other script: none", #list()==0)
  norns.state.name="test/test script"; hooks.script_post_init()
  key(5,4,9,1); hooks.script_post_cleanup(); check("a held key is let go at cleanup", params:get("gate")==0); key(5,4,9,0)
  -- notes: a fake MIDI device keeps every note on and off
  do
    local sent = {}
    local vp1 = midi.vports[1]
    midi.vports[1] = { name = "fake synth",
      note_on = function(_, n, v, ch) sent[#sent+1] = "on "..n.." "..v.." "..ch end,
      note_off = function(_, n, v, ch) sent[#sent+1] = "off "..n.." "..ch end }
    local function lastn() return sent[#sent] end
    local function notes() for _,c in ipairs(list()) do if c.fn=="notes" then return c end end end
    local function has(label) local t=menu.pages[#menu.pages] for _,r in ipairs(t.rows()) do if r.label==label then return true end end end
    local count = #list()
    hooks.script_post_init()
    check("no notes: hidden in PARAMS", not params:visible("kollektiv_notes"))
    mapping(true); controls_page(); k(1,5)
    check("notes in the list", has("notes") and menu.pages[#menu.pages].rows()[1].label=="notes", page())
    go("notes"); press(); check("asks for the corner", page():find("^MAP notes 1,5 press top%-right key") and page():find("K2 back$"), page())
    blink(ON_FAST); check("the root blinks, the corners glow", at(A,1,13)==15 and at(A,4,12)==9 and at(A,16,9)==9)
    k(3,6); check("below the root: nothing", not notes() and M.ctl.want_notes)
    menu.key(2,1); check("K2 cancels", not M.ctl.want_notes and page():find("^MAPPING GRID 2"), page())
    k(1,5); go("notes"); press(); k(4,4)
    local c = notes()
    check("notes made", c and c.x==1 and c.y==5 and c.x2==4 and c.y2==4 and #list()==count+1, c and c.x2)
    check("mapped: notes", page():find("mapped: notes 8 keys"), page())
    check("defaults", c.scale==4 and c.root==0 and c.oct==3 and c.rowstep==3 and c.high==110 and c.low==60 and c.spread==0)
    blink(OFF_FAST); check("map mode: roots mid, the rest low, steady", at(A,1,13)==9 and at(A,2,13)==4 and at(A,1,12)==4)
    mapping(false)
    blink(0); check("play: roots mid, others low", at(A,1,13)==9 and at(A,2,13)==4)
    key(5,1,13,1); check("root: C3 is 60", lastn()=="on 60 110 1", lastn())
    M.draw(); check("pressed: full", at(A,1,13)==15)
    key(5,4,13,1); M.draw(); check("the same note lights where else it is", at(A,4,13)==15 and at(A,1,12)==12 and at(A,2,12)==4, at(A,1,12))
    turn("grid 2 leds",1); M.draw(); check("4-step: same note full", at(A,1,12)==15); turn("grid 2 leds",-1); key(5,4,13,0)
    M.draw(); check("let go: not lit", at(A,1,12)==4)
    key(5,1,13,0); check("note off", lastn()=="off 60 1", lastn())
    local function play(x,y) key(5,x,y+8,1); local on=lastn(); key(5,x,y+8,0); return on end
    check("dorian steps", play(2,5)=="on 62 110 1" and play(3,5)=="on 63 110 1" and play(4,5)=="on 65 110 1")
    check("a row up is a 4th", play(1,4)=="on 65 110 1" and play(4,4)=="on 70 110 1", play(4,4))
    -- the settings: in PARAMS
    controls_page(); if M.ctl.sel[2] then menu.key(2,1) end; k(2,4)
    check("notes page", page()=="GRID 2  notes 1,5 4,4 settings PARAMS  > kollektiv notes clear K3", page()); home()
    local IDS = { scale="scale", root="root", octave="oct", ["row step"]="rowstep", channel="ch", high="high", low="low", spread="spread", ["midi out"]="midi" }
    local function pv(label) return params:get("kollektiv_p2_"..IDS[label]) end
    local function set(label, d) params:delta("kollektiv_p2_"..IDS[label], d) end
    check("in PARAMS, shown", params:visible("kollektiv_notes") and params:visible("kollektiv_p2_scale") and not params:visible("kollektiv_p1_scale"))
    check("shows the settings", pv("scale")==4 and pv("root")==1 and pv("octave")==3 and pv("row step")==3 and pv("high")==110)
    check("not in PSETs", not params:lookup_param("kollektiv_p2_scale").save and not params:lookup_param("kollektiv_p2_voice").save)
    key(5,1,13,1); set("scale", -3); check("a change ends the notes", lastn()=="off 60 1" and c.scale==1, lastn().." "..c.scale); key(5,1,13,0)
    check("one note off only", sent[#sent-1]~="off 60 1")
    check("chromatic, a 4th", play(1,4)=="on 65 110 1" and play(2,5)=="on 61 110 1")
    set("row step", -2); check("continue", play(1,4)=="on 64 110 1", play(1,4))
    set("row step", 2); set("scale", 13)
    check("minor pentatonic, a 4th is 2 steps", play(1,4)=="on 65 110 1" and play(2,4)=="on 67 110 1", play(2,4))
    set("scale", -9); set("root", 2); set("octave", -1); check("root D, octave 2", play(1,5)=="on 50 110 1", play(1,5))
    check("roots lit", (function() blink(0) return at(A,1,13)==9 end)())
    set("octave", 20); set("root", 20); local n = #sent; key(5,4,12,1); key(5,4,12,0); check("above 127: nothing", #sent==n)
    blink(0); check("out of range: dark", at(A,4,12)==0)
    set("octave", -20); set("root", -20); set("octave", 5); set("channel", 8); set("high", 5)
    check("channel and high", play(1,5)=="on 60 115 9", play(1,5))
    set("low", -100); set("high", 12); set("spread", 100)
    local lo, hi = 200, 0
    for _=1,40 do local v = tonumber(play(1,5):match("on 60 (%d+)")) lo, hi = math.min(lo, v), math.max(hi, v) end
    check("spread: between low and high", lo>=1 and hi<=127 and hi-lo>20, lo.." "..hi)
    set("spread", -100); set("low", 59); set("channel", -7)
    set("high", -200); check("low is never above high", c.low==1 and c.high==1, c.low.." "..c.high); set("high", 126); set("low", 59)
    set("midi out", 1); check("midi out 2", c.port==2); set("midi out", -1); check("port 1", c.port==1 and params:string("kollektiv_p2_midi"):find("^1: "), params:string("kollektiv_p2_midi"))
    set("midi out", -1); check("midi off: no channel, nothing sent", c.port==0 and not params:visible("kollektiv_p2_ch") and (function() local n=#sent; key(5,1,13,1); key(5,1,13,0); return #sent==n end)())
    set("midi out", 1); check("midi on again", c.port==1 and params:visible("kollektiv_p2_ch"))
    -- mapped to a step pair, like any param
    mapping(true); controls_page(); k(15,1); k(16,1); go("> kollektiv notes"); press(); go("octave")
    local t=menu.pages[#menu.pages]; for i,r in ipairs(t.rows()) do if r.label=="octave" then t.pos=i end end; press(); mapping(false)
    local sp = nil; for _,x in ipairs(list()) do if x.x==15 and x.y==1 then sp=x end end
    check("the step pair", sp and sp.fn=="step" and sp.id=="kollektiv_p2_oct", sp and (tostring(sp.fn).." "..tostring(sp.id).." "..tostring(sp.x2)))
    k(16,1); check("a step pair moves the octave", c.oct==4, c.oct); k(15,1); check("and down", c.oct==3)
    controls_page(); k(15,1); go("clear"); press(); press(); home()
    -- saved with its settings
    hooks.script_post_init(); local c2 = notes()
    check("notes loaded", c2 and c2.oct==3 and c2.high==127 and c2.low==60 and c2.x2==4 and c2.ch==2, c2 and c2.oct)
    c = c2
    -- moved: the settings stay
    mapping(true); controls_page(); k(2,5); go("notes"); check("move", page():find("notes move K3"), page()); press(); k(5,5)
    check("moved", c.x==2 and c.x2==5 and c.y2==5 and c.oct==3 and #list()==count+1)
    -- over other mappings it asks
    k(10,7); go("notes"); press(); k(13,6); check("asks to replace", page():find("replaces %d mappings? K3"), page())
    press(); check("replaced", c.x==10 and c.x2==13 and #list()<count+1, #list())
    mapping(false)
    -- a held note ends at cleanup
    key(5,10,15,1); hooks.script_post_cleanup(); check("cleanup ends it", lastn():find("^off"), lastn()); key(5,10,15,0)
    hooks.script_post_init(); c = notes()
    key(5,10,15,1); turn("grid 2 to",-1,3); check("the part goes: note off", lastn():find("^off"), lastn()); key(5,10,15,0)
    turn("grid 2 to",1,3)
    -- nb voices: a fake nb mod
    do
      local oldp = params
      local played, act = {}, {}
      note_players = {
        ["fake voice"] = {
          add_params = function() params:add_group("fv", "fake voice", 1); params:add_number("fv_cut", "fv cut", 0, 10, 5); params:hide("fv") end,
          note_on = function(_, n, v) played[#played+1] = "on "..n.." "..string.format("%.2f", v) end,
          note_off = function(_, n) played[#played+1] = "off "..n end,
          active = function() act[#act+1] = "active"; params:show("fv") end,
          inactive = function() act[#act+1] = "inactive"; params:hide("fv") end },
        ["midi: x 1"] = {} }
      local function fresh(script_adds)
        params = require('core/paramset').new(); params:add_number("level", "level", 0, 7, 0)
        if script_adds then note_players["fake voice"].add_params(); params:add_binary("nb_sentinel_param", "nb_sentinel_param") end
        hooks.script_post_init(); c = notes()
      end
      fresh()
      local opts = params:lookup_param("kollektiv_p2_voice").options
      check("nb voices in the list, not nb's midi", opts[1]=="off" and opts[2]=="fake voice" and #opts==2, table.concat(opts, ","))
      check("voice settings added, not in PSETs", params.lookup["fv_cut"] and not params:lookup_param("fv_cut").save and params.lookup["nb_sentinel_param"])
      params:set("kollektiv_p2_voice", 2)
      check("the voice is used", c.voice=="nb:fake voice" and act[#act]=="active" and nb_player_refcounts["fake voice"]==1, tostring(c.voice))
      check("voice settings shown", params:visible("fv"))
      local nm = #sent; key(5,10,15,1); check("plays the voice and MIDI", played[#played]=="on 60 1.00" and #sent==nm+1, played[#played]); key(5,10,15,0)
      check("and ends both", played[#played]=="off 60" and lastn()=="off 60 2", lastn())
      params:set("kollektiv_p2_midi", 1); nm = #sent; key(5,10,15,1); key(5,10,15,0); check("midi off: only the voice", #sent==nm and played[#played]=="off 60")
      key(5,10,15,1); params:set("kollektiv_p2_voice", 1); check("voice off while a note plays: it ends", played[#played]=="off 60" and nb_player_refcounts["fake voice"]==nil); key(5,10,15,0)
      params:set("kollektiv_p2_voice", 2)
      params:set("fv_cut", 8); hooks.script_post_cleanup()
      check("cleanup: not used", act[#act]=="inactive" and nb_player_refcounts["fake voice"]==nil)
      fresh(); check("voice settings come back", params:get("fv_cut")==8 and c.voice=="nb:fake voice" and act[#act]=="active", params:get("fv_cut"))
      hooks.script_post_cleanup()
      fresh(true); check("the script added them: not again, in its PSETs", params:lookup_param("fv_cut").save and params:get("fv_cut")==5)
      nb_player_refcounts["fake voice"] = nb_player_refcounts["fake voice"] + 1 -- the script uses it too
      params:set("kollektiv_p2_voice", 1); check("voice off: the script keeps it", c.voice==nil and nb_player_refcounts["fake voice"]==1 and act[#act]=="active")
      hooks.script_post_cleanup(); note_players = nil; nb_player_refcounts = nil
      params = oldp; hooks.script_post_init(); c = notes()
    end
    do
      local old = M.read_control({ fn="notes", x=1, y=5, x2=4, y2=4, port=3, voice="nb:fake voice" })
      local new = M.read_control({ fn="notes", x=1, y=5, x2=4, y2=4, port=3, voice="nb:fake voice", out=2 })
      check("saved before 0.8.1: a voice means no MIDI", old.port==0 and old.voice=="nb:fake voice" and new.port==3)
    end
    -- clear with K3 twice
    controls_page(); if M.ctl.sel[2] then menu.key(2,1) end; k(10,7); go("clear"); press(); press()
    check("notes cleared", not notes(), page()); home()
    midi.vports[1] = vp1
    -- the mappings the notes replaced come back for the tests after this
    M.ctl.maps={}; hooks.script_post_init()
  end

  -- rotation
  turn("grid 2 rotate",1); M.draw(); check("rotated: drawn in the turned grid", bottom(0)<128 and M.parts()[2].win_w==8, bottom(0)); turn("grid 2 rotate",-1)
  -- back to a port
  turn("grid 2 to",-1,3); check("back to port 2", val("grid 2 to")=="port 2" and names():find("^kollektiv 1|kollektiv 2|") and grid.devices[9002], names())
  ev={}; key(5,1,9,1); check("keys go to the script again", last()=="2:1,1,1", last()); key(5,1,9,0)
  -- whole layout
  turn("layout",1,7); check("whole", val("layout")=="whole" and g1.cols==16 and g1.rows==16 and not row("grid 2 to"), val("layout"))
  g1:all(0); g1:led(16,16,11); g1:refresh(); check("whole leds", at(A,16,16)==11 and lit(A)==1)
  turn("grid 1 to",1,5); check("a whole 256 of controls", val("grid 1 to")=="map controls")
  mapping(true,1); key(5,1,1,1); key(5,1,16,1); key(5,1,16,0); key(5,1,1,0); params:delta("steps",1)
  local c=(M.ctl.maps.whole or {})[1]; c=c and c[1]; check("16 key fader", c and c.fn=="fader" and c.y2==16)
  mapping(false,1); key(5,1,16,1); key(5,1,16,0); check("plays", params:get("steps")==16)
  turn("grid 1 to",-1,4); turn("layout",-1,9); check("as before", names():find("^kollektiv 1|kollektiv 2|"), names())
  params = nil; norns.pmap = nil
end

-- brightness of the whole real grid
do
  home(); check("brightness 100 %", val("brightness")=="100 %")
  turn("brightness",-1,3); check("70 %", val("brightness")=="70 %" and A.int==util.round(70*15/100), A.int)
  turn("brightness",-1,9); check("not below 10 %", val("brightness")=="10 %" and A.int==2, A.int)
  turn("brightness",1,9); check("back to 100 %", A.int==15)
  turn("brightness",-1,5)
  local f=io.open(TMP.."/kollektiv/settings.lua"); local t=f and f:read("a") or ""; if f then f:close() end
  check("saved", t:find("bright") and t:find("50"), #t)
  turn("brightness",1,5)
end

-- the log
do
  local f = io.open(TMP.."/kollektiv/log.txt"); local text = f and f:read("a") or ""; if f then f:close() end
  check("log written", text:find("grid added") and text:find("split ") and text:find("ports claimed:") and text:find("menu: kollektiv set to"), #text)
  local n = 0 for _ in text:gmatch("\n") do n = n + 1 end
  check("log stays short", n <= 1000, n)
end

-- sidvagn's own port code
if SIDV then
  local f=io.open(SIDV.."/lib/mod.lua"); local t=f:read("a"); f:close()
  local a=t:match("local function set_grid_port.-\nend\n"); local b=t:match("local function init_grid.-\nend\n")
  local env=setmetatable({gk={},gs=grid.connect(2),sidv_grid=rec("s"),clear_held_keys=nop,clear_held_kit=nop,clock={run=nop}},{__index=_G})
  assert(load("event_q_clock=nil "..a..b.." I,S=init_grid,set_grid_port","sidv","t",env))()
  env.I(); check("sidvagn sees two grids", env.gk.num_ports==2, env.gk.num_ports)
  key(5,1,16,1); check("sidvagn gets the bottom", last()=="s:1,8,1", last()); key(5,1,16,0)
  local b=names(); env.S(1); check("sidvagn leaves the ports", names()==b, names())
end

-- settings: kept, and a damaged file is survived
turn("kollektiv",1); turn("layout",1); turn("grid 2 rotate",1); turn("grid 1 leds",1)
mods.this_name="kollektiv"
local M2
local function reload() M2=dofile("lib/mod.lua"); hooks.system_post_startup(); return M2.config() end
local save_g = {grid.update_devices}
local c=reload(); check("page settings kept", c.views[3].as==128 and c.views[3].button.dev=="pedal" and c.views[3].button.num==7)
check("settings kept", c.uses==N256 and c.layout==2 and c.parts["2x128lr"][2].rot==2 and M2.leds()[2].mode==1)
local function saved(t) tab.save(t, TMP.."/kollektiv/settings.lua"); reload(); return M2.leds() end
c=saved{split=true,layout="2x128tb",parts={["2x128tb"]={{port=1,rot=0,lift=false},{port=2,rot=0,lift=true}}}}
check("lift dim from 0.1 becomes 4-step", c[2].mode==0 and c[3].mode==1 and c[3].mid==5, c[3].mode)
c=saved{layout="2x128tb",parts={["2x128tb"]={{port=2,rot=0,leds=1,low=1,mid=4,high=12,on=1},{port=1,rot=0,leds=0}}}}
check("led settings from 0.2 are kept", c[3].mode==1 and c[3].mid==4 and c[2].mode==0)
M2.menu.init(); M2.menu.redraw(); local save_check=M2.leds()[3].mid; check("opening the menu without a grid loses nothing", M2.config().old_leds[3].mid==4 and save_check==4)
c=saved{leds={["monome 256 m1"]={{},{mode=2,on=9}}}}; check("leds by grid are read", M2.config().leds["monome 256 m1"][2].on==9)
c=saved{leds={{},{mode=7,low=9,mid=4,high=99,on=0}}}
check("impossible steps are not used", c[2].mode==0 and c[2].low==1 and c[2].mid==5 and c[2].high==12 and c[2].on==1)
for _,bad in ipairs{"","return 5","return {","return { {parts=3,layout={},split='x'} }","error('x')"} do
  local f=io.open(TMP.."/kollektiv/settings.lua","w"); f:write(bad); f:close()
  c=reload(); check("damaged settings: "..bad, c and c.layout==1 and c.split==true)
end
do
  local function put(t) local f=io.open(TMP.."/kollektiv/presets.lua","w"); f:write(t); f:close() end
  put("return {{{2},},{name=5,layout='4x64',parts='x',leds={3}}}"); reload(); check("odd preset", #M2.presets()==1 and M2.presets()[1].name=="5" and M2.presets()[1].parts[4].port==4)
  put("return {"); reload(); local f=io.open(TMP.."/kollektiv/presets.damaged"); check("damaged presets are kept aside", #M2.presets()==0 and f); if f then f:close() end
end
for _,l in ipairs(log) do if l:find("failed") or l:find("^kollektiv: grid%.") then check("log", false, l) end end
os.execute("rm -r "..TMP)
realprint(pass.." passed, "..fail.." failed"); os.exit(fail==0 and 0 or 1)
