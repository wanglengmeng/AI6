-- SPDX-License-Identifier: MIT
local schedule=dofile('/usr/share/39wrt-fwa-webui/schedule.lua')
local M={}
function M.mac(v)
 if type(v)~='string' then return end
 v=v:upper():gsub('-',':')
 if not v:match('^%x%x:%x%x:%x%x:%x%x:%x%x:%x%x$') or tonumber(v:sub(1,2),16)%2==1 or v=='00:00:00:00:00:00' then return end
 return v
end
function M.validate(p,own)
 if type(p)~='table' or type(p.enabled)~='boolean' or type(p.rules)~='table' or #p.rules>64 then return nil end
 local seen,ids,rules={},{},{}
 for _,r in ipairs(p.rules) do
  if type(r)~='table' then return end
  local mac=M.mac(r.mac)
  if not mac or seen[mac] or (own and own[mac]) or type(r.id)~='string' or #r.id<1 or #r.id>48 or not r.id:match('^[%w_%-]+$') or ids[r.id] then return end
  if type(r.name)~='string' or #r.name>128 or r.name:find('[%z\1-\31\127]') or type(r.enabled)~='boolean' or not schedule.valid(r.schedule) then return end
  for _,key in ipairs({'upload','download'}) do local v=r[key];if type(v)~='number' or v%1~=0 or v<0 or v>10000000 or (v>0 and v<64) then return end end
  if r.upload==0 and r.download==0 then return end
  seen[mac]=true;ids[r.id]=true
  rules[#rules+1]={id=r.id,mac=mac,name=r.name,enabled=r.enabled,upload=r.upload,download=r.download,schedule=r.schedule}
 end
 return {version=1,enabled=p.enabled,rules=rules}
end
function M.active(config,wall,trusted,date)
 local active,states={},{}
 for _,r in ipairs(config.rules) do
  local state
  if not config.enabled or not r.enabled then state='disabled'
  elseif not r.schedule.all_day and not trusted then state='clock_waiting'
  elseif schedule.active(r.schedule,wall,trusted,date) then state='active';active[#active+1]=r
  else state='scheduled' end
  states[r.id]=state
 end
 table.sort(active,function(a,b) return a.mac<b.mac end)
 return active,states
end
return M
