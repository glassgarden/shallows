-- run harness setup then capture frames
local CORE, PROJ, OUT = arg[1], arg[2], arg[3]
math.pow = math.pow or function(a, b) return a ^ b end
_norns = { get_time = function() return 1, 0 end }
audio = { level_monitor = function() end }
package.path = CORE .. '/lua/?.lua;' .. CORE .. '/lua/lib/?.lua;' .. CORE .. '/lua/core/?.lua;' .. package.path
util = require 'lib/util'; tab = require 'lib/tabutil'; controlspec = require 'core/controlspec'
norns = { state = { data = '/tmp/x/' }, pmap = { data = {} } }
_menu = { binarystates = { triggered = {}, on = {} } }
params = require('core/paramset').new()
engine = setmetatable({}, { __index = function() return function() end end })
local log
screen = setmetatable({}, { __index = function(_, k) return function(...)
  if log then local t = {k}; for _, v in ipairs({...}) do t[#t+1] = tostring(v) end; log:write(table.concat(t, '\t'), '\n') end end end })
local polls = {}
poll = { set = function(name, cb) local p = { cb = cb, start = function() end, stop = function() end }; polls[name] = p; return p end }
local clocks = {}
clock = { run = function(f) clocks[#clocks+1] = f; return 1 end, cancel = function() end, sleep = coroutine.yield }
function include(p) return dofile(PROJ .. '/' .. p .. '.lua') end
math.randomseed(7)
dofile(PROJ .. '/shallows.lua')
init()
local co = coroutine.wrap(clocks[1])
-- a stepped, damped random field
local target, cur = 0, 0
for i = 1, 400 do
  if math.random() < 0.06 then target = math.random() * 2 - 1 end
  cur = cur + (target - cur) * 0.12
  polls.shallows_mod_l.cb(cur); polls.shallows_mod_r.cb(cur * -0.6 + 0.2)
  polls.shallows_step.cb(target)
  polls.shallows_open.cb(0.75)
  if i == 390 then enc(3, 2) end
  co()
end
local function shot(name) log = io.open(OUT .. '/' .. name .. '.txt', 'w'); redraw(); log:close(); log = nil end
shot('play')
-- moon/reflection at three gate levels (silence, half, full) for the LPG visuals
for _, g in ipairs{ { 'gate_closed', 0 }, { 'gate_half', 0.45 }, { 'gate_open', 1 } } do
  for i = 1, 45 do polls.shallows_open.cb(g[2]); co() end
  shot(g[1])
end
-- moon/reflection at rest (gate closed) for LPG 0, 0.5, 1
for _, l in ipairs{ { 'lpg_0', 0 }, { 'lpg_50', 0.5 }, { 'lpg_100', 1 } } do
  params:set('shallows_lpg', l[2])
  for i = 1, 45 do polls.shallows_open.cb(0); co() end
  shot(l[1])
end
params:set('shallows_lpg', 0.6)
-- mono field: both halves get the same values, so the waves are symmetric
for i = 1, 330 do
  if math.random() < 0.06 then target = math.random() * 2 - 1 end
  cur = cur + (target - cur) * 0.12
  polls.shallows_mod_l.cb(cur); polls.shallows_mod_r.cb(cur)
  polls.shallows_step.cb(target)
  co()
end
shot('mono')
params:set('shallows_bypass', 1); for i = 1, 40 do co() end
shot('bypass')
