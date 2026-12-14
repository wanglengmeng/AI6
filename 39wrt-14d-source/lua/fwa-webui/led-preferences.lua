-- SPDX-License-Identifier: MIT
-- Evaluated by the native LED owner; WebUI never writes sysfs.
local fs,json=require('nixio.fs'),require('luci.jsonc')
local schedule=dofile('/usr/share/39wrt-fwa-webui/schedule.lua')
local clock=dofile('/usr/share/39wrt-fwa-webui/system-clock.lua')
local M={};M.path='/etc/39wrt-fwa-webui/led.json';M.runtime='/var/run/39wrt-led-state.json'
function M.default_brightness(board_path)
 local board=(fs.readfile(board_path or '/tmp/sysinfo/board_name') or ''):match('^%s*(.-)%s*$')
 return board=='softbank,air6-a775' and 50 or 100
end
local function read_preferences(load,default)
 local p=load(M.path) or {};local a=load('/etc/39wrt-fwa-webui/actions.json') or {}
 local plan=schedule.valid(p.schedule) and p.schedule or {all_day=true}
 -- An all-day schedule is independent of clock trust. Avoid repeatedly
 -- parsing its boot/monotonic anchor when there is no timed decision.
 local trusted=plan.all_day or clock.status().trusted
 local enabled=a.led_enabled~=0;local percent=tonumber(p.brightness) or default or M.default_brightness();percent=math.max(1,math.min(100,math.floor(percent)))
 return {enabled=enabled,brightness=percent,schedule=plan,revision=tostring(p.revision or 0)..':'..(enabled and '1' or '0'),
  effective=enabled and (not trusted or schedule.active(plan,os.time(),trusted)),clock_waiting=not plan.all_day and not trusted}
end
function M.read()
 return read_preferences(function(path)return json.parse(fs.readfile(path) or '')end)
end
-- Long-lived LED owners can avoid decoding unchanged configuration. Files
-- are still read each time: second-resolution mtimes cannot hide rapid edits.
-- Keep the ordinary API reader uncached, and do not cache timed decisions.
function M.new_reader()
 local cache={};local default=M.default_brightness()
 return function()
  return read_preferences(function(path)
   local raw=fs.readfile(path) or '';local old=cache[path]
   if not old or old.raw~=raw then old={raw=raw,value=json.parse(raw)};cache[path]=old end
   return old.value
  end,default)
 end
end
function M.report(p,applied)
 local bright=false
 for name in fs.dir('/sys/class/leds') do if (tonumber(fs.readfile('/sys/class/leds/'..name..'/max_brightness')) or 0)>1 then bright=true end end
 p.applied=applied==true;p.brightness_supported=bright;p.at=tonumber((fs.readfile('/proc/uptime') or ''):match('^[%d.]+')) or 0
 fs.writefile(M.runtime..'.new',json.stringify(p));fs.rename(M.runtime..'.new',M.runtime)
end
return M
