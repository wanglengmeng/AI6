-- SPDX-License-Identifier: MIT
local n,fs,json=require('nixio'),require('nixio.fs'),require('luci.jsonc')
local preferences=dofile('/usr/share/39wrt-fwa-webui/led-preferences.lua')
local schedule=dofile('/usr/share/39wrt-fwa-webui/schedule.lua')
local maintenance=dofile('/usr/share/39wrt-fwa-webui/maintenance-lock.lua')
local M={};local lock
local function check(v,msg) if not v then error({code=-32000,message=msg},0) end;return v end
local function now() return tonumber((fs.readfile('/proc/uptime') or ''):match('^[%d.]+')) or 0 end
local function status()
 local p=preferences.read();local actual=json.parse(fs.readfile(preferences.runtime) or '') or {}
 p.available=actual.at and now()-actual.at<5 and not fs.access('/tmp/system-led-upgrade') and not fs.access('/tmp/system-led-reset') or false
 p.applied=p.available and actual.applied and actual.revision==p.revision;p.brightness_supported=actual.brightness_supported==true;return p
end
local function atomic(path,v)
 local f=check(n.open(path..'.new','w','600'),'无法保存 LED 设置');local ok=f:writeall(json.stringify(v)) and f:sync();f:close();check(ok and fs.rename(path..'.new',path),'无法保存 LED 设置');local d=n.open('/etc/39wrt-fwa-webui','r');if d then d:sync();d:close() end
end
function M.close() if lock then lock:close();lock=nil end end
function M.request(req)
 if req.method=='status' then return status() end
 check(req.method=='save','未知 LED 设置');local p=req.params or {};local old=status();check(old.available,'LED 服务暂不可用')
 check(type(p.enabled)=='boolean' and type(p.brightness)=='number' and p.brightness%1==0 and p.brightness>=1 and p.brightness<=100 and schedule.valid(p.schedule),'LED 参数无效')
 check(old.brightness_supported or p.brightness==100,'当前 LED 不支持亮度调节')
 lock=check(n.open('/var/run/39wrt-action.lock','w','600'),'LED 服务暂不可用');check(lock:lock('tlock'),'LED 设置正在处理中')
 check(preferences.read().revision==p.expected_revision,'LED 设置已改变，请刷新后重试')
 local id='led-'..n.getpid()..'-'..math.floor(now()*1000);maintenance.reserve('led',id);maintenance.claim('led',id)
 local ok,err=pcall(function()
  local path='/etc/39wrt-fwa-webui/actions.json';local a=json.parse(fs.readfile(path) or '') or {schema_version=1,led_enabled=1};local before=a.led_enabled;a.led_enabled=p.enabled and 1 or 0
  local written,failure=pcall(function() atomic(path,a);atomic(preferences.path,{version=1,revision=id,brightness=p.brightness,schedule=p.schedule}) end)
  if not written then a.led_enabled=before;atomic(path,a);error(failure,0) end
 end)
 maintenance.finish('led',id);M.close();if not ok then error(err,0) end
 local deadline=now()+4;repeat local s=status();if s.applied then return s end;n.nanosleep(0,100000000) until now()>=deadline
 -- Durable preference stays visible; do not claim the driver confirmed it.
 return status()
end
return M
