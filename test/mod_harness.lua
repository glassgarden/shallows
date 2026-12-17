-- lib/mod.lua (the fx mod effect) against the real norns paramset and the fx mod's lib/fx.lua.
-- usage: lua mod_harness.lua <norns core dir> <project dir> <fx mod checkout> [preview out dir]
local CORE, PROJ, FX, OUT = arg[1], arg[2], arg[3], arg[4]
math.pow = math.pow or function(a, b) return a ^ b end
package.path = CORE .. '/lua/?.lua;' .. CORE .. '/lua/lib/?.lua;' .. CORE .. '/lua/core/?.lua;' .. package.path
util = require 'lib/util'
tab = require 'lib/tabutil'
controlspec = require 'core/controlspec'
_menu = { binarystates = { triggered = {}, on = {} }, rebuild_params = function() end }
norns = { state = { data = '/tmp/' }, pmap = { data = {} } }
local ParamSet = require 'core/paramset'

-- dust/code layout: <code>/shallows (this project) and <code>/fx
local CODE = os.tmpname() .. '.code/'
os.execute('mkdir -p "' .. CODE .. '" && ln -s "' .. PROJ .. '" "' .. CODE .. 'shallows" && ln -s "' .. FX .. '" "' .. CODE .. 'fx"')
_path = { code = CODE }
package.path = CODE .. '?.lua;' .. package.path

local osc_out = {}
osc = { send = function(to, path, args) osc_out[#osc_out + 1] = { path, args[1], args[2] } end }
local hooks = {}
local enabled = { fx = true }
local menu, exited, redraws = nil, 0, 0
package.loaded['core/mods'] = {
  this_name = 'shallows',
  is_enabled = function(n) return enabled[n] == true end,
  hook = { register = function(which, name, fn) hooks[which .. ':' .. name] = fn end },
  menu = {
    register = function(name, m) assert(name == 'shallows'); menu = m end,
    redraw = function() redraws = redraws + 1; menu.redraw() end,
    exit = function() exited = exited + 1 end,
  },
}

-- screen: valid levels, no NaNs; logs the draw calls for raster.py when a preview is wanted
local log, texts = nil, {}
screen = setmetatable({
  text_extents = function(t) return #tostring(t) * 4, 6 end,
}, { __index = function(_, k) return function(...)
  local a = { ... }
  if k == 'level' then assert(math.type(a[1]) == 'integer' and a[1] >= 0 and a[1] <= 15, 'bad level ' .. tostring(a[1])) end
  for _, v in ipairs(a) do if type(v) == 'number' then assert(v == v, 'NaN to screen.' .. k) end end
  if k:find('^text') then texts[#texts + 1] = a[1] end
  if log then local t = { k }; for _, v in ipairs(a) do t[#t + 1] = tostring(v) end; log:write(table.concat(t, '\t'), '\n') end
end end })
local function draw(name)
  texts = {}
  if OUT and name then log = io.open(OUT .. '/' .. name .. '.txt', 'w') end
  menu.redraw()
  if log then log:close(); log = nil end
  return table.concat(texts, ' | ')
end

local function load_mod()
  package.loaded['shallows/lib/mod'] = nil
  package.loaded['shallows/lib/shallows_engine'] = nil
  hooks = {}
  return require 'shallows/lib/mod'
end

-- fx mod not enabled: the mod loads, registers nothing
enabled.fx = false
load_mod()
assert(next(hooks) == nil, 'hooks registered without the fx mod')
assert(menu, 'menu page not registered without the fx mod')
assert(draw('menu_nofx'):find('enable fx'), 'menu should say fx is off')
menu.enc(3, 1); menu.key(3, 1); menu.key(2, 1); assert(exited == 1, 'K2 should exit')
print('OK quiet without the fx mod enabled; menu says why')

enabled.fx = true
load_mod()
params = ParamSet.new() -- no script running yet
assert(draw('menu_noscript'):find('no script'), 'menu should ask for a script')
menu.enc(2, 1); menu.enc(3, 1); menu.key(3, 1)
local post = hooks['script_post_init:fx shallows post init']
assert(post, 'post init hook missing')
assert('fx shallows post init' > '_fx mod post init', 'must run after the fx mod builds its groups')

-- two script loads in a row, each with a fresh param set (as norns does)
for run = 1, 2 do
  params = ParamSet.new()
  osc_out = {}
  post()
  local slot, last_slot_msg
  local set = {}
  for i, m in ipairs(osc_out) do
    if m[1] == '/fx_shallows/slot' then slot = i; last_slot_msg = m[2]
    else assert(m[1] == '/fx_shallows/set', 'bad path ' .. m[1]); set[m[2]] = m[3] end
  end
  assert(last_slot_msg == 'none', 'slot not reset to none')
  assert(slot == #osc_out, 'slot must be sent after the values')
  for _, k in ipairs{ 'rate', 'damp', 'depth', 'lpg', 'volume', 'time', 'floor', 'input', 'noise', 'stereo', 'drywet' } do
    assert(set[k] ~= nil, k .. ' not sent on load')
  end
  assert(set.t_kick == nil, 'kick fired on load')
  assert(math.abs(set.time - 0.008) < 1e-9 and set.volume == 1 and set.stereo == 1 and set.input == 0,
    'converted defaults wrong')
  -- the group holds exactly its params
  local g = params:lookup_param('fx_shallows')
  local gi = params.lookup['fx_shallows']
  assert(gi + g.n == params.count, 'group count ' .. g.n .. ' vs ' .. (params.count - gi) .. ' params')
  print('OK run ' .. run .. ': ' .. g.n .. ' params, defaults sent, slot none')
end

osc_out = {}
params:set('fx_shallows_slot', 4)
params:set('fx_shallows_volume', -6)
params:set('fx_shallows_time', 20)
params:set('fx_shallows_input', 3)
params:set('fx_shallows_stereo', 3)
params:set('fx_shallows_kick', 1)
local got = {}
for _, m in ipairs(osc_out) do got[m[2]] = m[3] end
assert(got.insert == nil and osc_out[1][2] == 'insert', 'slot insert not sent')
assert(math.abs(got.volume - util.dbamp(-6)) < 1e-9, 'volume not in amp')
assert(math.abs(got.time - 0.02) < 1e-9, 'time not in seconds')
assert(got.input == 6 and got.stereo == 2 and got.t_kick == 1, 'option/kick mapping')
assert(not params.hidden[params.lookup['fx_shallows_slot_drywet']], 'dry/wet hidden on insert')
for _, id in ipairs{ 'fx_shallows_rate', 'fx_shallows_damp', 'fx_shallows_depth', 'fx_shallows_lpg',
  'fx_shallows_volume', 'fx_shallows_time', 'fx_shallows_floor', 'fx_shallows_noise' } do
  local p = params:lookup_param(id)
  for d = 1, 300 do params:delta(id, 1) end
  for d = 1, 600 do params:delta(id, -1) end
  assert(type(params:string(id)) == 'string')
end
print('OK actions', params:string('fx_shallows_volume'), params:string('fx_shallows_time'), params:string('fx_shallows_stereo'))

-- the SYSTEM > MODS page edits the same params
params:set('fx_shallows_slot', 1)
osc_out = {}
local shown = draw()
assert(shown:find('RATE') and shown:find('none'), 'panel: ' .. shown)
menu.enc(2, -10) -- to SLOT
for i = 1, 3 do menu.enc(3, 1) end
assert(params:string('fx_shallows_slot') == 'insert', 'E3 on SLOT should reach insert')
assert(osc_out[#osc_out][2] == 'insert')
draw('menu_slot')
menu.enc(2, 1) -- RATE
local before = params:get('fx_shallows_rate')
menu.enc(3, 5); assert(params:get('fx_shallows_rate') > before, 'E3 should raise rate')
menu.enc(2, 4) -- MIX
menu.enc(3, -10); assert(draw():find('MIX'))
draw('menu_mix')
menu.enc(2, 1); assert(draw():find('VOLUME'))
menu.enc(2, 10); assert(draw():find('VOLUME'), 'E2 should stop at the last control')
-- sweep every control both ways, drawing each step
for i = 1, 7 do
  menu.enc(2, -10); menu.enc(2, i - 1)
  for d = 1, 200 do menu.enc(3, 1) end
  for d = 1, 400 do menu.enc(3, -1) end
end
params:set('fx_shallows_slot', 2)
menu.enc(2, -10); menu.enc(2, 5) -- MIX
assert(draw():find('insert only'), 'MIX outside insert should say so')
osc_out = {}
menu.key(3, 1); menu.key(3, 0)
assert(#osc_out == 1 and osc_out[1][2] == 't_kick', 'K3 should kick')
params:set('fx_shallows_slot', 4); params:set('fx_shallows_depth', 0.8); params:set('fx_shallows_rate', 4)
menu.enc(2, -10); menu.enc(2, 3)
draw('menu_depth')
print('OK mods menu: ' .. redraws .. ' redraws, ' .. draw())
os.execute('rm -rf "' .. CODE .. '"')
print('OK mod harness')
