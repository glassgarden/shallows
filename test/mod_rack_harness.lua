-- lib/mod.lua and the mods menu page against the vehka/fx rack (v2 branch): the rack's own
-- core builds the params from our declaration, like its script_post_init does.
-- usage: lua mod_rack_harness.lua <norns core dir> <project dir> <vehka fx checkout>
local CORE, PROJ, FX = arg[1], arg[2], arg[3]
math.pow = math.pow or function(a, b) return a ^ b end
package.path = CORE .. '/lua/?.lua;' .. CORE .. '/lua/lib/?.lua;' .. CORE .. '/lua/core/?.lua;' .. package.path
util = require 'lib/util'
tab = require 'lib/tabutil'
controlspec = require 'core/controlspec'
_menu = { binarystates = { triggered = {}, on = {} }, rebuild_params = function() end }
local CODE = os.tmpname() .. '.code/'
local DATA = os.tmpname() .. '.data/'
os.execute('mkdir -p "' .. CODE .. '" "' .. DATA .. '" && ln -s "' .. PROJ .. '" "' .. CODE .. 'shallows" && ln -s "' .. FX .. '" "' .. CODE .. 'fx"')
_path = { code = CODE, data = DATA, dust = DATA }
norns = { state = { data = DATA, name = 'test' }, pmap = { data = {} } }
package.path = CODE .. '?.lua;' .. package.path
local ParamSet = require 'core/paramset'
params = ParamSet.new()

local osc_out = {}
osc = { send = function(to, path, args) osc_out[#osc_out + 1] = { path, table.unpack(args or {}) } end }
clock = { run = function() return 1 end, cancel = function() end, get_tempo = function() return 120 end }
audio = setmetatable({}, { __index = function() return function() end end })
softcut = setmetatable({}, { __index = function() return function() end end })
_norns = { get_time = function() return 1000, 0 end }
local texts = {}
screen = setmetatable({ text_extents = function(t) return #tostring(t) * 4, 6 end,
  text_center = function(t) texts[#texts + 1] = t end },
  { __index = function() return function() end end })
local menu
package.loaded['core/mods'] = {
  this_name = 'shallows',
  is_enabled = function(n) return n == 'fx' end,
  is_loaded = function(n) return n == 'fx' end,
  hook = { register = function() end },
  menu = { register = function(name, m) if name == 'shallows' then menu = m end end,
    redraw = function() menu.redraw() end, exit = function() end },
}

local unit = require 'shallows/lib/mod'
local core = require 'fx/lib/core'
assert(core.units.shallows == unit and not unit.legacy, 'not a native rack unit')
assert(core.units.fx_shallows == nil, 'v1 unit registered too')
print('OK native rack unit: ' .. #unit.params .. ' params declared')

core.enabled = true
core.add_params()
for _, id in ipairs{ 'fx_shallows_slot', 'fx_shallows_mix', 'fx_shallows_bypass', 'fx_shallows_rate',
  'fx_shallows_damp', 'fx_shallows_depth', 'fx_shallows_lpg', 'fx_shallows_volume', 'fx_shallows_time',
  'fx_shallows_floor', 'fx_shallows_input', 'fx_shallows_noise', 'fx_shallows_stereo', 'fx_shallows_kick' } do
  assert(params.lookup[id], 'missing param ' .. id)
end
print('OK rack params', params:string('fx_shallows_volume'), params:string('fx_shallows_time'),
  params:string('fx_shallows_stereo'))

-- values reach SC under the keys the native unit converts
local function last_set(key)
  for i = #osc_out, 1, -1 do
    local m = osc_out[i]
    if m[1] == '/fx/set' and m[2] == 'shallows' and m[3] == key then return m[4] end
  end
end
osc_out = {}
params:set('fx_shallows_volume', -6)
params:set('fx_shallows_time', 20)
params:set('fx_shallows_input', 3)
params:set('fx_shallows_stereo', 3)
params:set('fx_shallows_kick', 1)
assert(math.abs(last_set('volume_db') + 6) < 1e-6 and math.abs(last_set('time_ms') - 20) < 1e-6, 'volume/time keys')
assert(last_set('input_i') == 3 and last_set('stereo_i') == 3 and last_set('t_kick') == 1, 'option/kick keys')
print('OK /fx/set keys: volume_db time_ms input_i stereo_i t_kick')

-- the mods menu page drives the rack's params
assert(menu, 'menu not registered')
menu.redraw()
osc_out = {}
menu.enc(2, -10)
for i = 1, 3 do menu.enc(3, 1) end
assert(params:get('fx_shallows_slot') == 4, 'slot not insert')
local placed = false
for _, m in ipairs(osc_out) do if m[1] == '/fx/slot' and m[4] == 'shallows' then placed = true end end
assert(placed, 'insert did not place the unit in the rack')
menu.enc(2, 5) -- MIX
local before = params:get('fx_shallows_mix')
menu.enc(3, -10)
assert(params:get('fx_shallows_mix') < before, 'MIX should edit fx_shallows_mix')
for i = 1, 7 do
  menu.enc(2, -10); menu.enc(2, i - 1)
  for d = 1, 100 do menu.enc(3, 1) end
  for d = 1, 200 do menu.enc(3, -1) end
end
menu.key(3, 1)
print('OK mods menu on the rack: slot places the unit, MIX is fx_shallows_mix')

-- watching on the rack: the same /fx_shallows/watch (FxShallows finds the \shallows unit), and the
-- rack's bypass stills the pool
osc_out = {}
menu.init()
assert(osc_out[#osc_out][1] == '/fx_shallows/watch' and osc_out[#osc_out][2] == 1, 'init should watch')
osc.event('/fx_shallows/field', { 0.5, -0.2, 0.3, 0.8 })
params:set('fx_shallows_slot', 4); params:set('fx_shallows_bypass', 1)
texts = {}; menu.redraw()
assert(table.concat(texts, ' '):find('do not dive'), 'bypassed: ' .. table.concat(texts, ' '))
menu.deinit()
assert(osc_out[#osc_out][1] == '/fx_shallows/watch' and osc_out[#osc_out][2] == 0, 'deinit should stop watching')
print('OK watching on the rack; bypass says do not dive')
os.execute('rm -rf "' .. CODE .. '" "' .. DATA .. '"')
print('OK rack harness')
