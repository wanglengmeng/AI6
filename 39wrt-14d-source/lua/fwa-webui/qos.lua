-- SPDX-License-Identifier: MIT
local n,fs,json=require('nixio'),require('nixio.fs'),require('luci.jsonc')
local model=dofile('/usr/share/39wrt-fwa-webui/qos-model.lua')
local runtime=dofile('/usr/share/39wrt-fwa-webui/qos-runtime.lua')
local clock=dofile('/usr/share/39wrt-fwa-webui/system-clock.lua')
local maintenance=dofile('/usr/share/39wrt-fwa-webui/maintenance-lock.lua')
local M={};local path='/etc/39wrt-fwa-webui/qos.json';local status='/var/run/39wrt-fwa-qos.json';local lock
local function check(v,msg)if not v then error({code=-32000,message=msg},0)end;return v end
local function now()return tonumber((fs.readfile('/proc/uptime') or ''):match('^[%d.]+')) or 0 end
local function atomic(p,v)
 local tmp=p..'.'..n.getpid();local f=check(n.open(tmp,'w','600'),'无法保存设备限速配置');local text=json.stringify(v);local ok=f:writeall(text)==#text and f:sync();f:close()
 check(ok and fs.rename(tmp,p),'无法保存设备限速配置');local d=n.open(p:match('^(.*)/'),'r');if d then d:sync();d:close() end
end
local function clients()
 local rows,seen={},{}
 for line in (fs.readfile('/tmp/dhcp.leases') or ''):gmatch('[^\n]+') do
  local mac,name=line:match('^%d+%s+(%S+)%s+%S+%s+(%S+)');mac=model.mac(mac)
  if mac and not seen[mac] then seen[mac]=true;rows[#rows+1]={mac=mac,name=name~='*' and name or ''} end
 end
 return rows
end
local function saved()
 local p=json.parse(fs.readfile(path) or '') or {enabled=false,rules={},revision=0}
 check(model.validate(p),'设备限速配置无效');return p
end
function M.close() if lock then lock:close();lock=nil end end
function M.request(req)
 lock=check(n.open('/var/run/39wrt-fwa-qos-config.lock','w','600'),'设备限速暂不可用');check(lock:lock('tlock'),'设备限速正在处理中')
 local c=runtime.context();local p=saved()
 if req.method=='save' then
  local v=req.params or {};check(v.expected_revision==p.revision,'设备限速配置已改变，请刷新后重试')
  local next=check(model.validate(v,c.own),'设备限速参数无效')
  if next.enabled then local ok,why=runtime.supported(c);check(ok,why) end
  local id='qos-'..n.getpid();maintenance.reserve('qos',id);maintenance.claim('qos',id)
  next.revision=(p.revision or 0)+1;local ok,err=pcall(atomic,path,next);maintenance.finish('qos',id);if not ok then error(err,0) end;p=next
 else check(req.method=='status','未知设备限速操作') end
 local r=json.parse(fs.readfile(status) or '') or {};local fresh=type(r.at)=='number' and now()-r.at<15
 local ok,why=runtime.supported(c)
 return {config=p,clients=clients(),available=ok,reason=why,applied=fresh and r.revision==p.revision and r.applied==true,states=fresh and r.states or {},error=fresh and r.error or nil}
end
function M.daemon()
 local fd=n.open('/var/run/39wrt-fwa-qos-daemon.lock','w','600');if not fd or not fd:lock('tlock') then return end
 local last,previous,verified=nil,nil,0
 while true do
  local result={at=now(),applied=false};local id='qos-runtime-'..n.getpid()
  local ok,err=pcall(function()
   local p=saved();local c=runtime.context();local active,states=model.active(p,os.time(),clock.status().trusted)
   result.revision=p.revision;result.states=states
   local fingerprint=json.stringify({active,c.addresses,c.software_offload,c.bridge})
   local due=now()-verified>=15
   local intact=not due or runtime.verify(active)
   if due then verified=now() end
   if fingerprint~=last or not intact then
    maintenance.reserve('qos',id);maintenance.claim('qos',id)
    local applied,why=pcall(function()if #active==0 then runtime.clear() else runtime.apply(active,c) end;check(runtime.verify(active),'设备限速规则读回不一致') end)
    if not applied then
     last=nil
     -- Restore the last confirmed rules when a new candidate cannot be applied.
     pcall(runtime.clear)
     if previous and #previous>0 and runtime.supported(c) then pcall(runtime.apply,previous,c) end
     error(why,0)
    end
    last=fingerprint;previous=active
   end
   result.applied=true
  end)
  maintenance.finish('qos',id)
  if not ok then result.error=type(err)=='table' and err.message or tostring(err) end
  atomic(status,result);n.nanosleep(3,0)
 end
end
if arg and arg[1]=='daemon' then M.daemon() end
return M
