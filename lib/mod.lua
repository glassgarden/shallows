-- shallows as an effect for the norns fx mod (https://github.com/sixolet/fx or the sonocircuit fork):
-- puts the k-field on any script's output (insert) or on its send a / send b.
-- Enable both "fx" and "shallows" in SYSTEM > MODS, then restart. The SuperCollider side is
-- lib/FxShallows.sc. The effect's params appear in every script, in the "fx shallows" group, and on
-- the SYSTEM > MODS > SHALLOWS page (lib/mod_menu.lua).

local mods = require 'core/mods'

local NAME = mods.this_name -- the folder name, normally "shallows"
local SUBPATH = '/fx_shallows' -- must match FxShallows.subPath

-- without the fx framework there's nothing to plug into: stay quiet rather than fail the mod load.
-- The SYSTEM > MODS page (lib/mod_menu.lua) is registered either way, so it can say why.
local unavailable
if not util.file_exists(_path.code .. 'fx/lib/fx.lua') then
  unavailable = { 'needs the fx mod:', 'install it in dust/code/fx' }
elseif not mods.is_enabled('fx') then
  unavailable = { 'needs the fx mod:', 'enable fx, then restart' }
end
mods.menu.register(NAME, require(NAME .. '/lib/mod_menu')(unavailable))
if unavailable then
  print(NAME .. ': ' .. table.concat(unavailable, ' ') .. '; the shallows effect is off')
  return {}
end

local Fx = require 'fx/lib/fx'
local Shallows = require(NAME .. '/lib/shallows_engine')
local specs, fmt = Shallows.specs, Shallows.fmt

-- vehka/fx (the rack) has a declarative API: it makes the group, slot, dry/wet ("fx_shallows_mix")
-- and bypass itself, adds the params after the script's init, restores them and places the unit.
-- SC side: the native unit \shallows (FxShallows.rackField). Values arrive at SC as the params hold
-- them, so the controls whose units differ get keys of their own (volume_db, time_ms, input_i,
-- stereo_i) under the same param IDs as the v1 path below.
if Fx.register then
  local unit = Fx.register {
    name = 'shallows',
    title = 'fx shallows',
    params = {
      { id = 'rate', name = 'rate', spec = specs.rate, formatter = fmt.rate },
      { id = 'damp', name = 'damp', spec = specs.damp, formatter = fmt.damp },
      { id = 'depth', name = 'depth', spec = specs.depth, formatter = fmt.pct },
      { id = 'lpg', name = 'lpg', spec = specs.lpg, formatter = fmt.pct },
      { id = 'volume_db', param_id = 'fx_shallows_volume', name = 'volume', spec = specs.volume, formatter = fmt.volume },
      { id = 'time_ms', param_id = 'fx_shallows_time', name = 'delay time', spec = specs.time, formatter = fmt.time },
      { id = 'floor', name = 'lpg adjust', spec = specs.floor, formatter = fmt.floor },
      { id = 'input_i', param_id = 'fx_shallows_input', name = 'input stage', type = 'option',
        options = Shallows.input_options, default = 2 },
      { id = 'noise', name = 'bbd noise', spec = specs.noise, formatter = fmt.pct },
      { id = 'stereo_i', param_id = 'fx_shallows_stereo', name = 'field', type = 'option',
        options = Shallows.stereo_options, default = 2 },
      { id = 't_kick', param_id = 'fx_shallows_kick', name = 'disturb the water', type = 'binary',
        behavior = 'trigger' },
    },
  }
  print(NAME .. ': registered with the fx rack')
  return unit
end

-- sixolet/fx and the sonocircuit fork (v1): our own params, added after the script's init
local FxShallows = Fx:new { subpath = SUBPATH }

local function send(key, val)
  osc.send({ 'localhost', 57120 }, SUBPATH .. '/set', { key, val })
end

-- every param here except the slot's own pair, so they can be banged after the script's init
local ids = {}
local function add(id, name, key, spec, formatter, convert)
  params:add_control(id, name, spec, formatter)
  params:set_action(id, function(v) send(key, convert and convert(v) or v) end)
  table.insert(ids, id)
end

-- param IDs are stable (PSET/PMAP): keep them. 13 params in the group.
function FxShallows:add_params()
  ids = {}
  params:add_group('fx_shallows', 'fx shallows', 13)
  -- slot ("fx_shallows_slot") and its dry/wet ("fx_shallows_slot_drywet", shown for insert only)
  self:add_slot('fx_shallows_slot', 'slot')
  add('fx_shallows_rate', 'rate', 'rate', specs.rate, fmt.rate)
  add('fx_shallows_damp', 'damp', 'damp', specs.damp, fmt.damp)
  add('fx_shallows_depth', 'depth', 'depth', specs.depth, fmt.pct)
  add('fx_shallows_lpg', 'lpg', 'lpg', specs.lpg, fmt.pct)
  add('fx_shallows_volume', 'volume', 'volume', specs.volume, fmt.volume, util.dbamp)
  add('fx_shallows_time', 'delay time', 'time', specs.time, fmt.time, function(v) return v / 1000 end)
  add('fx_shallows_floor', 'lpg adjust', 'floor', specs.floor, fmt.floor)
  params:add_option('fx_shallows_input', 'input stage', Shallows.input_options, 2)
  params:set_action('fx_shallows_input', function(i) send('input', Shallows.input_db[i]) end)
  table.insert(ids, 'fx_shallows_input')
  add('fx_shallows_noise', 'bbd noise', 'noise', specs.noise, fmt.pct)
  params:add_option('fx_shallows_stereo', 'field', Shallows.stereo_options, 2)
  params:set_action('fx_shallows_stereo', function(i) send('stereo', i - 1) end)
  table.insert(ids, 'fx_shallows_stereo')
  params:add_trigger('fx_shallows_kick', 'disturb the water')
  params:set_action('fx_shallows_kick', function() send('t_kick', 1) end)
end

-- After the script's init (its PSET loading and bang are done), so our values are sent here.
-- The name sorts after the fx mod's own "_fx mod post init", which builds the groups and adds the
-- "fx" separator. The slot is banged too: a new script starts at "none", which also clears a slot
-- left over from the previous script (its synth went with the old fx groups).
mods.hook.register('script_post_init', 'fx shallows post init', function()
  FxShallows:add_params()
  for _, id in ipairs(ids) do params:lookup_param(id):bang() end
  params:lookup_param('fx_shallows_slot_drywet'):bang()
  params:lookup_param('fx_shallows_slot'):bang()
end)

return FxShallows
