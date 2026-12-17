-- lib/mod.lua (the fx mod effect) against the real norns paramset and the fx mod's lib/fx.lua.
-- usage: lua mod_harness.lua <norns core dir> <project dir> <fx mod checkout>
local CORE, PROJ, FX = arg[1], arg[2], arg[3]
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
package.loaded['core/mods'] = {
  this_name = 'shallows',
  is_enabled = function(n) return enabled[n] == true end,
  hook = { register = function(which, name, fn) hooks[which .. ':' .. name] = fn end },
}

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
print('OK quiet without the fx mod enabled')

enabled.fx = true
load_mod()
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
os.execute('rm -rf "' .. CODE .. '"')
print('OK mod harness')
