-- params for Engine_Shallows
-- actions drive the engine; the host script decides when to bang / load PSETs.

local Shallows = {}

Shallows.specs = {
  rate   = controlspec.new(0.05, 25, 'exp', 0, 1.5, 'Hz'),
  damp   = controlspec.new(0.002, 6, 'exp', 0, 0.3, 's'),
  depth  = controlspec.new(0, 1, 'lin', 0, 0.5, ''),
  lpg    = controlspec.new(0, 1, 'lin', 0, 0.6, ''),
  mix    = controlspec.new(0, 1, 'lin', 0, 0.5, ''),
  volume = controlspec.new(-40, 12, 'lin', 0, 0, 'dB'),
  time   = controlspec.new(0.5, 30, 'exp', 0, 8, 'ms'),
  floor  = controlspec.new(120, 4000, 'exp', 0, 500, 'Hz'),
  noise  = controlspec.new(0, 1, 'lin', 0, 0.15, ''),
  send   = controlspec.new(0, 1, 'lin', 0, 0, ''),
}

-- the six front-panel controls, in panel order
Shallows.panel = {
  { id = 'shallows_rate',   label = 'RATE' },
  { id = 'shallows_damp',   label = 'DAMP' },
  { id = 'shallows_depth',  label = 'DEPTH' },
  { id = 'shallows_lpg',    label = 'LPG' },
  { id = 'shallows_mix',    label = 'MIX' },
  { id = 'shallows_volume', label = 'VOLUME' },
}

Shallows.input_options = { 'pad -6dB', 'normal', 'boost +6dB' }
Shallows.input_db = { -6, 0, 6 }
local input_db = Shallows.input_db
-- option order is PSET-stable: append new modes, never reorder
Shallows.stereo_options = { 'mono', 'wide', 'mono > wide' }

local function fmt_time(s)
  if s < 1 then return string.format('%d ms', math.floor(s * 1000 + 0.5)) end
  return string.format('%.2f s', s)
end

local function pct(p) return string.format('%d%%', math.floor(p:get() * 100 + 0.5)) end

-- param formatters, shared with the fx mod effect (lib/mod.lua)
Shallows.fmt = {
  rate = function(p) return string.format('%.2f Hz', p:get()) end,
  damp = function(p) return fmt_time(p:get()) end,
  pct = pct,
  volume = function(p) return string.format('%+.1f dB', p:get()) end,
  time = function(p) return string.format('%.1f ms', p:get()) end,
  floor = function(p) return string.format('%d Hz', math.floor(p:get() + 0.5)) end,
}
local fmt = Shallows.fmt

-- put the input monitor back to the user's system MIX setting
function Shallows.restore_monitor()
  local db = params.lookup['monitor_level'] and params:get('monitor_level') or norns.state.mix.monitor
  audio.level_monitor(util.dbamp(db))
end

-- the fx mod (sixolet/fx or the sonocircuit fork) is installed in dust/code/fx; mods load at boot,
-- so is_loaded() is true only when it's enabled and norns has restarted since
function Shallows.fx_mod_loaded()
  local ok, mods = pcall(require, 'core/mods')
  return ok and type(mods) == 'table' and mods.is_loaded ~= nil and mods.is_loaded('fx') or false
end

function Shallows.add_params(on_change)
  local function changed() if on_change then on_change() end end
  local function ctl(id, name, spec, fn, formatter)
    params:add_control(id, name, spec, formatter)
    params:set_action(id, function(v) fn(v); changed() end)
  end

  params:add_separator('shallows_panel', 'SHALLOWS')
  ctl('shallows_rate', 'rate', Shallows.specs.rate, function(v) engine.rate(v) end, fmt.rate)
  ctl('shallows_damp', 'damp', Shallows.specs.damp, function(v) engine.damp(v) end, fmt.damp)
  ctl('shallows_depth', 'depth', Shallows.specs.depth, function(v) engine.depth(v) end, pct)
  ctl('shallows_lpg', 'lpg', Shallows.specs.lpg, function(v) engine.lpg(v) end, pct)
  ctl('shallows_mix', 'mix', Shallows.specs.mix, function(v) engine.mix(v) end,
    function(p)
      local v = p:get()
      if v <= 0.005 then return 'dry' end
      if v >= 0.995 then return 'vibrato' end
      return string.format('%d%% wet', math.floor(v * 100 + 0.5))
    end)
  ctl('shallows_volume', 'volume', Shallows.specs.volume, function(v) engine.volume(util.dbamp(v)) end,
    fmt.volume)

  params:add_separator('shallows_inside', 'INSIDE')
  ctl('shallows_time', 'delay time', Shallows.specs.time, function(v) engine.time(v / 1000) end, fmt.time)
  ctl('shallows_floor', 'lpg adjust', Shallows.specs.floor, function(v) engine.floor(v) end, fmt.floor)
  params:add_option('shallows_input', 'input stage', Shallows.input_options, 2)
  params:set_action('shallows_input', function(i) engine.input(input_db[i]); changed() end)
  ctl('shallows_noise', 'bbd noise', Shallows.specs.noise, function(v) engine.noise(v) end, pct)
  params:add_option('shallows_stereo', 'field', Shallows.stereo_options, 2)
  params:set_action('shallows_stereo', function(i) engine.stereo(i - 1); changed() end)
  -- the system input monitor sends dry input straight to the outputs, beside the engine;
  -- muting it here never writes the saved system mix level (see Shallows.restore_monitor)
  params:add_option('shallows_monitor', 'dry monitor', { 'muted', 'system level' }, 1)
  params:set_action('shallows_monitor', function(i)
    if i == 1 then audio.level_monitor(0) else Shallows.restore_monitor() end
    changed()
  end)
  params:add_binary('shallows_bypass', 'bypass', 'toggle', 0)
  params:set_action('shallows_bypass', function(v) engine.bypass(v); changed() end)
  params:add_trigger('shallows_kick', 'disturb the water')
  params:set_action('shallows_kick', function() engine.kick(); changed() end)

  -- sends to the fx mod's "send a" / "send b" effects; inserts need nothing from us
  if Shallows.fx_mod_loaded() then
    params:add_separator('shallows_fx', 'FX SENDS')
    ctl('shallows_send_a', 'send a', Shallows.specs.send, function(v) engine.send_a(v) end, pct)
    ctl('shallows_send_b', 'send b', Shallows.specs.send, function(v) engine.send_b(v) end, pct)
  end
end

return Shallows
