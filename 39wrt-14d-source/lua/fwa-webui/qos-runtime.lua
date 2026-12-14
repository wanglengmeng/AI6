-- SPDX-License-Identifier: MIT
-- Router-local traffic is exempt. Matching is by MAC for both IP families;
-- a single IFB provides one upload budget per client across its addresses.
local fs,json=require('nixio.fs'),require('luci.jsonc')
local auth=dofile('/usr/share/39wrt-fwa-webui/auth.lua')
local M={};local bridge='br-lan';local ifb='fwaqos0';local marker='0x40000000/0x40000000'
local function check(ok,msg) if not ok then error(msg,0) end;return ok end
local function cmd(...) local ok,text=auth.command(8,nil,...);check(ok,'设备限速规则应用失败');return text or '' end
local function query(...) local ok,text=auth.command(5,nil,...);return ok and json.parse(text or '') or nil end
local function tc(...) return cmd('/sbin/tc',...) end
function M.context()
 local rows=check(query('/sbin/ip','-j','address','show'),'无法读取网络接口')
 local own,addresses={},{};local found=false
 for _,r in ipairs(rows) do
  if r.ifname~=ifb then
  if r.ifname==bridge then found=true end
  if type(r.address)=='string' then own[r.address:upper()]=true end
  for _,a in ipairs(r.addr_info or {}) do
   if (a.family=='inet' or a.family=='inet6') and type(a['local'])=='string' and a['local']:match('^[%x:%.]+$') then
    addresses[#addresses+1]={ip=a['local'],protocol=a.family=='inet' and 'ip' or 'ipv6'}
   end
  end
  end
 end
 table.sort(addresses,function(a,b)return a.ip<b.ip end)
 local u=require('uci').cursor();local software=false
 u:foreach('firewall','defaults',function(s)if s.flow_offloading=='1' or s.flow_offloading_hw=='1' then software=true end end);u:close()
 return {own=own,addresses=addresses,bridge=found,software_offload=software}
end
local function qdiscs(dev) return query('/sbin/tc','-j','qdisc','show','dev',dev) or {} end
local function owned(dev)
 for _,q in ipairs(qdiscs(dev)) do if q.root and q.handle=='39:' and q.kind=='htb' then return true end end
 return false
end
function M.supported(c)
 if not c.bridge then return false,'局域网接口未就绪' end
 if c.software_offload then return false,'请先关闭软件流量卸载，再启用设备限速' end
 if fs.access('/proc/hnat') and not fs.access('/dev/hwnat0') then return false,'硬件加速控制不可用' end
 for _,q in ipairs(qdiscs(bridge)) do
  if q.root and q.handle~='39:' and q.kind~='noqueue' and q.kind~='fq_codel' and q.kind~='pfifo_fast' then return false,'已有其他服务管理限速规则' end
  if q.kind=='clsact' then return false,'已有其他服务管理限速规则' end
  if q.kind=='ingress' and not owned(bridge) then return false,'已有其他服务管理限速规则' end
 end
 if fs.access('/sys/class/net/'..ifb) and not owned(ifb) and (fs.readfile('/sys/class/net/'..ifb..'/ifalias') or ''):match('^39wrt%-fwa%-qos')==nil then return false,'已有其他服务管理限速规则' end
 return true
end
function M.clear()
 if owned(bridge) then
  auth.command(5,nil,'/sbin/tc','qdisc','del','dev',bridge,'ingress')
  tc('qdisc','del','dev',bridge,'root')
 end
 if owned(ifb) or (fs.readfile('/sys/class/net/'..ifb..'/ifalias') or ''):match('^39wrt%-fwa%-qos') then cmd('/sbin/ip','link','del',ifb) end
end
local function root(dev) tc('qdisc','replace','dev',dev,'root','handle','39:','htb','default','0','direct_qlen','1000') end
local function class(dev,id,rate)
 if rate<=0 then return end
 local burst=tostring(math.max(1600,math.min(125000,math.ceil(rate*1000/8/100))))
 tc('class','add','dev',dev,'parent','39:','classid','39:'..id,'htb','rate',rate..'kbit','ceil',rate..'kbit','burst',burst,'cburst',burst,'quantum','1514')
 tc('qdisc','add','dev',dev,'parent','39:'..id,'handle',id..':','fq_codel')
end
function M.apply(active,c)
 local ok,why=M.supported(c);check(ok,why)
 if #active==0 then M.clear();return end
 -- We own only these explicit qdisc handles. Leave other interfaces untouched.
 M.clear();root(bridge)
 tc('qdisc','add','dev',bridge,'handle','ffff:','ingress')
 cmd('/sbin/ip','link','add','name',ifb,'alias','39wrt-fwa-qos','type','ifb');cmd('/sbin/ip','link','set',ifb,'addrgenmode','none');root(ifb);cmd('/sbin/ip','link','set',ifb,'up')
 for i,a in ipairs(c.addresses) do
  -- clsact/ingress precedes IP input; exclude exact router addresses before
  -- redirecting so WebUI, SSH, backup and firmware transfers remain full-speed.
  tc('filter','add','dev',bridge,'parent','ffff:','protocol',a.protocol,'pref',tostring(i),'flower','skip_hw','dst_ip',a.ip,'action','pass')
  tc('filter','add','dev',bridge,'parent','39:','protocol',a.protocol,'pref',tostring(i),'flower','skip_hw','src_ip',a.ip,'classid','39:0','action','pass')
 end
 -- Keep local discovery and address configuration out of a congested upload queue.
 tc('filter','add','dev',bridge,'parent','ffff:','protocol','ipv6','pref','900','flower','skip_hw','dst_ip','ff02::/16','action','pass')
 tc('filter','add','dev',bridge,'parent','ffff:','protocol','ip','pref','901','flower','skip_hw','dst_ip','255.255.255.255/32','action','pass')
 for i,r in ipairs(active) do
  local id=string.format('%x',256+i)
  class(bridge,id,r.download);class(ifb,id,r.upload)
  for j,protocol in ipairs({'ip','ipv6'}) do
   local pref=tostring(1000+i*2+j)
   local upload={'filter','add','dev',bridge,'parent','ffff:','protocol',protocol,'pref',pref,'flower','skip_hw','src_mac',r.mac,'action','skbedit','mark',marker}
   if r.upload>0 then
    for _,v in ipairs({'action','mirred','egress','redirect','dev',ifb}) do upload[#upload+1]=v end
    tc('filter','add','dev',ifb,'parent','39:','protocol',protocol,'pref',pref,'flower','skip_hw','src_mac',r.mac,'classid','39:'..id)
   else upload[#upload+1]='action';upload[#upload+1]='pass' end
   tc(unpack(upload))
   tc('filter','add','dev',bridge,'parent','39:','protocol',protocol,'pref',pref,'flower','skip_hw','dst_mac',r.mac,'classid',r.download>0 and '39:'..id or '39:0','action','skbedit','mark',marker)
  end
 end
 -- A rule must also catch connections already bound in either PPE. This
 -- invalidates learned flows once; unmarked clients may immediately rebind.
 if fs.access('/proc/hnat') then cmd('/usr/libexec/39wrt-fwa-hnat-ctl','flush') end
end
function M.verify(active)
 if #active==0 then return not owned(bridge) and not owned(ifb) end
 if not owned(bridge) or not owned(ifb) then return false end
 for _,side in ipairs({{bridge,'download'},{ifb,'upload'}}) do
  local classes=query('/sbin/tc','-j','class','show','dev',side[1]);if not classes then return false end
  local by_id={};for _,class in ipairs(classes) do by_id[class.handle or class.classid]=class end
  for i,r in ipairs(active) do
   if r[side[2]]>0 then
    local class=by_id['39:'..string.format('%x',256+i)]
    if not class or (class.kind or class.class)~='htb' then return false end
    local rate=tonumber((class.options or class).rate)
    if not rate or math.abs(rate-r[side[2]]*125)>1 then return false end
   end
  end
 end
 local down=query('/sbin/tc','-j','filter','show','dev',bridge,'parent','39:')
 local ingress=query('/sbin/tc','-j','filter','show','dev',bridge,'parent','ffff:')
 local up=query('/sbin/tc','-j','filter','show','dev',ifb,'parent','39:')
 if not down or not ingress or not up then return false end
 local function matches(rows,protocol,key,mac,classid,marked,redirect)
  for _,f in ipairs(rows) do
   local o=f.options or {};local keys=o.keys or {}
   if f.kind=='flower' and f.protocol==protocol and tostring(keys[key] or ''):upper()==mac and
      (not classid or o.classid==classid or classid=='39:0' and o.classid=='39:') then
    local mark_ok=not marked;local redirect_ok=not redirect
    for _,a in ipairs(o.actions or {}) do
     if a.kind=='skbedit' and tonumber(a.mark)==1073741824 then mark_ok=true end
     if a.kind=='mirred' and a.mirred_action=='redirect' and a.to_dev==ifb then redirect_ok=true end
    end
    if mark_ok and redirect_ok then return true end
   end
  end
  return false
 end
 for i,r in ipairs(active) do
  local id='39:'..string.format('%x',256+i)
  for _,protocol in ipairs({'ip','ipv6'}) do
   if not matches(down,protocol,'dst_mac',r.mac,r.download>0 and id or '39:0',true,false) or
      not matches(ingress,protocol,'src_mac',r.mac,nil,true,r.upload>0) or
      r.upload>0 and not matches(up,protocol,'src_mac',r.mac,id,false,false) then return false end
  end
 end
 return true
end
function M.counters()
 local result={}
 for _,dev in ipairs({bridge,ifb}) do result[dev]=query('/sbin/tc','-j','-s','class','show','dev',dev) or {} end
 return result
end
return M
