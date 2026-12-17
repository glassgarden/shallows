-- SYSTEM > MODS > SHALLOWS: a small panel for the fx mod effect (lib/mod.lua).
-- E2 picks a control, E3 changes it, K3 disturbs the water, K2 goes back. (E1 belongs to the
-- system menu.) It edits the real fx_shallows_* params, so PSETs and PMAP stay in step. It's
-- static: the menu redraws only on input, and the effect has no polls to animate from.

local mods = require 'core/mods'

-- what the effect's controls are called on the panel, in E2 order; knobs for all but the slot
local ITEMS = {
  { id = 'fx_shallows_slot', label = 'SLOT' },
  { id = 'fx_shallows_rate', label = 'RATE' },
  { id = 'fx_shallows_damp', label = 'DAMP' },
  { id = 'fx_shallows_depth', label = 'DEPTH' },
  { id = 'fx_shallows_lpg', label = 'LPG' },
  -- the slot's dry/wet: v1 frameworks (our add_slot) and the vehka/fx rack name it differently
  { ids = { 'fx_shallows_slot_drywet', 'fx_shallows_mix' }, label = 'MIX' },
  { id = 'fx_shallows_volume', label = 'VOLUME' },
}
local KNOB_Y = 57
local WATER_Y = 27

-- circle with a straight line; start the pen on the circle so nothing stray is drawn
local function circle(x, y, r)
  screen.move(x + r, y)
  screen.circle(x, y, r)
end

-- unavailable: nil when the effect can run, else the reason, shown instead of the panel
return function(unavailable)
  local sel = 2 -- start on RATE: the slot is a deliberate choice

  -- the param id of an item, for items whose id depends on the fx framework
  local function pid(item)
    if item.id then return item.id end
    for _, id in ipairs(item.ids) do
      if params.lookup[id] then return id end
    end
    return item.ids[1]
  end

  local function ready()
    return unavailable == nil and params.lookup['fx_shallows_slot'] ~= nil and params.lookup[pid(ITEMS[6])] ~= nil
  end
  local function raw(id) return params:get_raw(id) end
  local function is_insert() return params:get('fx_shallows_slot') == 4 end

  local function message(lines)
    screen.level(15)
    screen.move(64, 12)
    screen.text_center('SHALLOWS')
    screen.level(5)
    for i, l in ipairs(lines) do
      screen.move(64, 26 + i * 10)
      screen.text_center(l)
    end
  end

  -- a still pool: the wave is as deep as DEPTH and as busy as RATE
  local function draw_water()
    local amp = 0.5 + raw('fx_shallows_depth') * 5
    local k = 0.03 + raw('fx_shallows_rate') * 0.22
    local slot_on = params:get('fx_shallows_slot') ~= 1
    screen.level(slot_on and 10 or 3)
    screen.move(0, WATER_Y + math.sin(0) * amp)
    for x = 2, 128, 2 do
      screen.line(x, WATER_Y + math.sin(x * k) * amp)
    end
    screen.stroke()
  end

  local function draw_knobs()
    for i = 2, #ITEMS do
      local x = 11 + (i - 2) * 21
      local on = sel == i
      local dim = ITEMS[i].label == 'MIX' and not is_insert()
      local a = math.pi * 0.75 + raw(pid(ITEMS[i])) * math.pi * 1.5
      screen.level(on and 12 or (dim and 1 or 3))
      circle(x, KNOB_Y, 4)
      screen.stroke()
      screen.level(on and 15 or (dim and 2 or 5))
      screen.move(x, KNOB_Y)
      screen.line(x + math.cos(a) * 4, KNOB_Y + math.sin(a) * 4)
      screen.stroke()
    end
  end

  local function draw_panel()
    -- header: name, and the slot (bright when it's in use or selected)
    screen.level(4)
    screen.move(1, 7)
    screen.text('SHALLOWS')
    local slot = params:string('fx_shallows_slot')
    screen.level(sel == 1 and 15 or (params:get('fx_shallows_slot') ~= 1 and 8 or 3))
    screen.move(127, 7)
    screen.text_right(slot)
    if sel == 1 then
      screen.move(127 - screen.text_extents(slot), 9)
      screen.line(127, 9)
      screen.stroke()
    end
    draw_water()
    -- the selected control, large enough to read at a glance
    local item = ITEMS[sel]
    local value = params:string(pid(item))
    if item.label == 'MIX' and not is_insert() then value = 'insert only' end
    screen.level(6)
    screen.move(1, 45)
    screen.text(item.label)
    screen.level(15)
    screen.move(127, 45)
    screen.text_right(value)
    draw_knobs()
  end

  local menu = {}

  function menu.init() end
  function menu.deinit() end

  function menu.key(n, z)
    if z ~= 1 then return end
    if n == 2 then
      mods.menu.exit()
    elseif n == 3 and ready() then
      params:set('fx_shallows_kick', 1)
    end
  end

  function menu.enc(n, d)
    if not ready() then return end
    if n == 2 then
      sel = util.clamp(sel + d, 1, #ITEMS)
    elseif n == 3 then
      params:delta(pid(ITEMS[sel]), d)
    end
    mods.menu.redraw()
  end

  function menu.redraw()
    screen.clear()
    screen.aa(0)
    screen.line_width(1)
    if unavailable then
      message(unavailable)
    elseif not ready() then
      message({ 'no script running:', 'load one to use the effect' })
    else
      draw_panel()
    end
    screen.update()
  end

  return menu
end
