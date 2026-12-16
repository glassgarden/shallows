-- shallows
-- k-field modulator:
-- random, non-cyclical
-- vibrato / chorus / flange
-- with an envelope lowpass gate
--
-- v1.0.0
--
-- E1: page
-- E2/E3: the two lit knobs
-- K2: bypass
-- K3: disturb the water
--
-- more in PARAMS > INSIDE
--
-- do not dive.

engine.name = 'Shallows'

local shallows = include('lib/shallows_engine')

-- layout
local W = 128
local HORIZON = 27        -- resting waterline
local BOTTOM = 50         -- pool floor (knob strip below)
local KNOB_Y = 57
local MOON_X, MOON_Y, MOON_R = 104, 11, 6
local FPS = 30

local PAGES = { { 1, 2 }, { 3, 4 }, { 5, 6 } }
local page = 1
local touched = { 0, 0, 0, 0, 0, 0 }   -- util.time() of last turn per panel control

-- visual state fed by engine polls
local vis = { mod_l = 0, mod_r = 0, step = 0, open = 0 }
local glow = 0                          -- smoothed `open` for the moon: fast rise, slow fall
local last_step = nil
-- waterline: 'now' is the center column; each side's history travels outward from it,
-- left channel to the left half, right channel to the right half
local HALF = W // 2
local hist_l, hist_r = {}, {}           -- rings of HALF samples, one per frame
local head = 1                          -- ring buffer write position (newest sample)
local TIDE_FRAMES = 5                   -- frames per pixel of outward travel: 6 px/s, ~10 s per half
local acc_l, acc_r, acc_n = 0, 0, 0     -- running average for the sample being written
local ripples = {}
local stars = {}
local frame = 0

local ui_clock
local polls = {}

-------------------------------------------------------------------------------
-- helpers

local function bypassed() return params:get('shallows_bypass') == 1 end

local function spawn_ripple(x, strength)
  if #ripples >= 14 then table.remove(ripples, 1) end
  table.insert(ripples, {
    x = x,
    y = math.random(HORIZON + 7, BOTTOM - 5),
    r = 1,
    life = 0.5 + 0.5 * strength,
  })
end

-- surface height at screen column x. Columns HALF-1 and HALF are 'now'; the further from the
-- center, the older the sample. Mono modes give a symmetric wave; wide modes two independent ones.
local function surface(x, amp)
  local hist, age
  if x < HALF then hist, age = hist_l, HALF - 1 - x else hist, age = hist_r, x - HALF end
  local v = hist[(head - 1 - age) % HALF + 1] or 0
  return HORIZON + v * amp
end

local function surface_amp()
  if bypassed() then return 0 end
  return 1 + 9 * params:get('shallows_depth')
end

-------------------------------------------------------------------------------
-- frame update (runs at FPS, independent of drawing)

local function tick()
  frame = frame + 1
  local b = bypassed()
  -- tide: the newest sample (center) is a live running average, refreshed every frame; every
  -- TIDE_FRAMES it's committed and the history moves one pixel outward
  if acc_n >= TIDE_FRAMES then
    head = head % HALF + 1
    acc_l, acc_r, acc_n = 0, 0, 0
  end
  acc_l = acc_l + (b and 0 or vis.mod_l)
  acc_r = acc_r + (b and 0 or vis.mod_r)
  acc_n = acc_n + 1
  hist_l[head] = acc_l / acc_n
  hist_r[head] = acc_r / acc_n

  -- moonlight: jumps up with the gate, fades over ~1/3 s, so short notes still register
  local target = b and 0 or vis.open
  glow = target > glow and target or glow * 0.9

  -- ripples spread faster when the field is nervous (low damp)
  local damp = params:get('shallows_damp')
  local speed = util.clamp(0.35 + 0.25 / (damp + 0.15), 0.4, 2.0)
  for i = #ripples, 1, -1 do
    local rp = ripples[i]
    rp.r = rp.r + speed
    rp.life = rp.life - 0.022
    if rp.life <= 0 then table.remove(ripples, i) end
  end
end

-------------------------------------------------------------------------------
-- drawing

-- cairo's arc joins the pen's last position (e.g. the end of some text) to the
-- circle with a straight line; start the pen on the circle so nothing stray is drawn
local function circle(x, y, r)
  screen.move(x + r, y)
  screen.circle(x, y, r)
end

local function ellipse(cx, cy, rx, ry)
  local n = 18
  for i = 0, n do
    local a = i / n * 2 * math.pi
    local x, y = cx + math.cos(a) * rx, cy + math.sin(a) * ry
    if i == 0 then screen.move(x, y) else screen.line(x, y) end
  end
  screen.stroke()
end

local function draw_sky(b)
  -- stars, gently twinkling
  for i, s in ipairs(stars) do
    local tw = ((frame + s.phase) % 90) < 4
    screen.level(tw and 6 or s.level)
    screen.pixel(s.x, s.y)
    screen.fill()
  end
  -- halo: the LPG knob's setting, i.e. how far the gate *can* open (visible in silence too)
  local lpg = params:get('shallows_lpg')
  screen.level(b and 1 or 2)
  circle(MOON_X, MOON_Y, MOON_R + 1 + lpg * 4)
  screen.stroke()
  if b then
    screen.level(4)
    circle(MOON_X, MOON_Y, MOON_R)
    screen.stroke()
    return
  end
  -- the moon itself: the gate right now. Dark between notes, swelling with each one.
  -- the OLED compresses the top levels, so spend more of the range low (power < 1)
  local g = glow ^ 0.6
  if glow > 0.25 then
    screen.level(math.floor(1 + glow * 5))
    circle(MOON_X, MOON_Y, MOON_R + 1 + lpg * 4 * glow)
    screen.stroke()
  end
  screen.level(math.floor(1 + g * 14 + 0.5))
  circle(MOON_X, MOON_Y, MOON_R - 1 + glow * 1.5)
  screen.fill()
  screen.level(b and 4 or math.floor(3 + g * 6))
  circle(MOON_X, MOON_Y, MOON_R - 1 + glow * 1.5)
  screen.stroke()
end

local function draw_water(b)
  local amp = surface_amp()
  -- body of water: one filled polygon under the surface
  screen.level(1)
  screen.move(0, surface(0, amp))
  for x = 1, W - 1 do screen.line(x, surface(x, amp)) end
  screen.line(W, BOTTOM)
  screen.line(0, BOTTOM)
  screen.close()
  screen.fill()

  -- moon reflection: broken dashes that sway with the field; the path of light on the water
  -- gets longer and brighter as the gate opens, and disappears when it closes
  local open = b and 0 or glow
  local rows = math.floor((BOTTOM - HORIZON - 4) / 3)
  local lit = math.floor(open * rows + 0.5)
  for row = 0, lit - 1 do
    local y = HORIZON + 4 + row * 3
    local fade = 1 - row / rows
    local sway = (surface(MOON_X - row * 3, amp) - HORIZON) * 0.8
      + math.sin(frame * 0.13 + row * 1.7) * (0.5 + open)
    local half = math.max(1, (MOON_R + 1) * fade + math.sin(frame * 0.07 + row) * 1.5)
    local lvl = math.floor((1 + open ^ 0.6 * 12) * fade + 0.5)
    if lvl > 1 then
      screen.level(lvl)
      screen.move(MOON_X + sway - half, y)
      screen.line(MOON_X + sway + half, y)
      screen.stroke()
    end
  end

  -- ripples: each random step lands somewhere in the pool
  for _, rp in ipairs(ripples) do
    local lvl = math.floor(rp.life * 10 + 0.5)
    if lvl > 1 then
      screen.level(lvl)
      ellipse(rp.x, rp.y, rp.r, rp.r * 0.32)
    end
  end

  -- the surface itself
  screen.level(b and 5 or 13)
  screen.move(0, surface(0, amp))
  for x = 1, W - 1 do screen.line(x, surface(x, amp)) end
  screen.stroke()

  if b then
    screen.level(6)
    screen.move(W / 2, BOTTOM - 7)
    screen.text_center('do not dive')
  end
end

local function draw_text()
  local now = util.time()
  local pair = PAGES[page]
  for row, ctl in ipairs(pair) do
    local c = shallows.panel[ctl]
    local hot = (now - touched[ctl]) < 1.5
    local y = 7 + (row - 1) * 9
    screen.level(hot and 15 or 5)
    screen.move(1, y)
    screen.text(c.label)
    screen.level(hot and 15 or 3)
    screen.move(31, y)
    screen.text(params:string(c.id))
  end
end

local function draw_knobs(b)
  local lit = {}
  for _, i in ipairs(PAGES[page]) do lit[i] = true end
  for i, c in ipairs(shallows.panel) do
    local x = 11 + (i - 1) * 21
    local raw = params:get_raw(c.id)
    local a = math.pi * 0.75 + raw * math.pi * 1.5
    local on = lit[i]
    screen.level(on and (b and 6 or 12) or 2)
    circle(x, KNOB_Y, 4)
    screen.stroke()
    screen.level(on and 15 or 4)
    screen.move(x, KNOB_Y)
    screen.line(x + math.cos(a) * 4, KNOB_Y + math.sin(a) * 4)
    screen.stroke()
  end
  -- page marker under the lit pair
  local x0 = 11 + (PAGES[page][1] - 1) * 21
  screen.level(b and 3 or 6)
  screen.move(x0 - 4, 63)
  screen.line(x0 + 25, 63)
  screen.stroke()
end

function redraw()
  local b = bypassed()
  screen.clear()
  screen.aa(0)
  screen.line_width(1)
  draw_sky(b)
  draw_water(b)
  draw_text()
  draw_knobs(b)
  screen.update()
end

-------------------------------------------------------------------------------
-- input

function enc(n, d)
  if n == 1 then
    page = util.clamp(page + d, 1, #PAGES)
    local now = util.time()
    for _, i in ipairs(PAGES[page]) do touched[i] = now end
  elseif n == 2 or n == 3 then
    local ctl = PAGES[page][n - 1]
    params:delta(shallows.panel[ctl].id, d)
    touched[ctl] = util.time()
  end
end

function key(n, z)
  if z ~= 1 then return end
  if n == 2 then
    params:set('shallows_bypass', bypassed() and 0 or 1)
  elseif n == 3 and not bypassed() then
    params:set('shallows_kick', 1)
    spawn_ripple(HALF + math.random(-6, 6), 1)
  end
end

-------------------------------------------------------------------------------
-- lifecycle

local function start_polls()
  local sinks = {
    shallows_mod_l = function(v) vis.mod_l = v end,
    shallows_mod_r = function(v) vis.mod_r = v end,
    shallows_open = function(v) vis.open = v end,
    shallows_step = function(v)
      if last_step and math.abs(v - last_step) > 1e-4 and not bypassed() then
        -- new steps land near 'now' (the center), nudged left/right by their value
        spawn_ripple(HALF + v * 24, math.abs(v - last_step) * 0.5)
      end
      last_step = v
      vis.step = v
    end,
  }
  for name, fn in pairs(sinks) do
    local p = poll.set(name, fn)
    if p then
      p.time = 1 / FPS
      p:start()
      table.insert(polls, p)
    else
      print('shallows: missing poll ' .. name)
    end
  end
end

function init()
  for i = 1, HALF do hist_l[i] = 0; hist_r[i] = 0 end
  for i = 1, 14 do
    local x, y
    repeat
      x, y = math.random(66, W - 2), math.random(2, HORIZON - 9)
    until math.abs(x - MOON_X) > MOON_R + 4 or math.abs(y - MOON_Y) > MOON_R + 4
    stars[i] = { x = x, y = y, level = math.random(1, 3), phase = math.random(0, 89) }
  end

  shallows.add_params()
  params:bang()          -- startup policy: defaults; load PSETs from PARAMS

  start_polls()
  ui_clock = clock.run(function()
    while true do
      clock.sleep(1 / FPS)
      tick()
      redraw()
    end
  end)
end

function cleanup()
  if ui_clock then clock.cancel(ui_clock); ui_clock = nil end
  for _, p in ipairs(polls) do p:stop() end
  polls = {}
  -- core doesn't reset the input monitor between scripts: hand it back
  shallows.restore_monitor()
end
