-- SPDX-License-Identifier: MIT
local n,fs,json=require('nixio'),require('nixio.fs'),require('luci.jsonc')
local auth=dofile('/usr/share/39wrt-fwa-webui/auth.lua')
local maintenance=dofile('/usr/share/39wrt-fwa-webui/maintenance-lock.lua')
local sha=dofile('/usr/share/39wrt-fwa-webui/sha256.lua')
local M={};local root='/var/run/39wrt-cellular-advanced';local prefs='/etc/39wrt-fwa-webui/cellular.json';local lock
local function check(v,msg) if not v then error({code=-32000,message=msg},0) end;return v end
local function now() return tonumber((fs.readfile('/proc/uptime') or ''):match('^[%d.]+')) or 0 end
local function atomic(path,v)
 local f=check(n.open(path..'.new','w','600'),'无法保存蜂窝设置');local ok=f:writeall(json.stringify(v)) and f:sync();f:close()
 check(ok and fs.rename(path..'.new',path),'无法保存蜂窝设置')
 local d=n.open(path:match('^(.*)/'),'r');if d then d:sync();d:close() end
end
local function acquire()
 local st=fs.lstat(root);check(not st or st.type=='dir' and st.uid==0,'蜂窝设置不可用');if not st then check(fs.mkdir(root,'700'),'蜂窝设置不可用') end
 lock=check(n.open(root..'/lock','w','600'),'蜂窝设置不可用');check(lock:lock('tlock'),'蜂窝设置正在处理中')
end
function M.close() if lock then lock:close();lock=nil end end
local function read() return json.parse(fs.readfile(root..'/state.json') or '') or {phase='idle',revision=0} end
local function saved() return json.parse(fs.readfile(prefs) or '') or {version=1} end
local function save(s) atomic(root..'/state.json',s) end
local function native(method,value)
 local ok,text=auth.command(method=='operator.scan' and 190 or method=='operator.set' and 170 or 20,json.stringify({method=method,value=value})..'\n','/usr/libexec/quectel-rg620-singal-advanced')
 local r=ok and json.parse(text);check(r and r.rc==0 and r.verified,r and r.rc==-1014 and '蜂窝设置正在处理中' or '模组未确认设置，请刷新后重试');return r
end
local function apn_read()
 local u=require('uci').cursor();local v=u:get_all('network','wan') or {};u:close()
 return {available=v.proto=='ql_datacall',automatic=v.auto_conf~='0',apn=v.apn or '',username=v.username or '',has_password=type(v.password)=='string' and #v.password>0,auth=v.auth or '0',iptype=v.cellular_iptype or v.iptype or '3'}
end
local function apn_validate(p)
 check(type(p.automatic)=='boolean','APN 参数无效')
 if p.automatic then return {automatic=true} end
 check(type(p.apn)=='string' and #p.apn>0 and #p.apn<=100 and p.apn:match('^[%w%.%-]+$') and not p.apn:find('%.%.') and not p.apn:match('^[%.%-]') and not p.apn:match('[%.%-]$'),'APN 名称无效')
 check(p.auth=='0' or p.auth=='1' or p.auth=='2' or p.auth=='3','APN 认证方式无效');check(p.iptype=='1' or p.iptype=='2' or p.iptype=='3','IP 类型无效')
 for _,key in ipairs({'username','password'}) do local v=p[key];check(key=='password' and v==nil or type(v)=='string' and #v<=128 and not v:find('[%z\1-\31\127]'),'APN 凭据无效') end
 check(p.auth=='0' or (p.password==nil and apn_read().has_password or type(p.password)=='string' and #p.password>0),'APN 凭据无效')
 return {automatic=false,apn=p.apn,username=p.auth=='0' and '' or p.username,password=p.auth=='0' and '' or p.password,auth=p.auth,iptype=p.iptype}
end
local function apn_apply(p)
 local lane=check(n.open('/var/run/quectel-rg620-control.lock','w','600'),'蜂窝设置不可用');check(lane:lock('tlock'),'蜂窝设置正在处理中')
 local ok,err=pcall(function()
  check(apn_read().available,'当前拨号接口不支持 APN 配置')
  local before=check(fs.readfile('/etc/config/network'),'无法读取网络配置');local temp=root..'/uci';fs.mkdir(temp,'700');fs.unlink(temp..'/network')
  local u=require('uci').cursor(nil,temp);local shared=require('uci').cursor();local changes=shared:changes('network');shared:close();check(not changes or not next(changes),'网络配置存在尚未保存的更改')
  local values={auto_conf=p.automatic and '1' or '0'}
  if not p.automatic then values.apn=p.apn;values.iaapn=p.apn;values.username=p.username;values.password=p.password;values.auth=p.auth;values.iptype=p.iptype;values.roamingtype=p.iptype;values.iaiptype=p.iptype;values.iaroamingtype=p.iptype;values.cellular_iptype=p.iptype end
  for k,v in pairs(values) do check(u:set('network','wan',k,v),'无法保存 APN 配置') end
  if not p.automatic and p.auth=='0' then u:delete('network','wan','username');u:delete('network','wan','password') end
  if p.automatic then u:delete('network','wan','cellular_iptype');u:delete('network','wan','x300max_iptype');u:delete('network','wan','plmn');u:delete('network','wan','gid1') end
  check(fs.readfile('/etc/config/network')==before,'网络配置已改变，请重试');check(u:commit('network'),'无法保存 APN 配置');u:close();fs.unlink(temp..'/network')
  local actual=apn_read();check(actual.automatic==p.automatic and (p.automatic or actual.apn==p.apn and actual.auth==p.auth and actual.iptype==p.iptype),'APN 配置回读失败')
  check(auth.command(20,nil,'/bin/ubus','call','network','reload'),'拨号接口重载失败，请检查网络状态')
 end)
 lane:close();if not ok then error(err,0) end
end
local function valid_cell(p)
 check(type(p.enabled)=='boolean','PCI 锁定参数无效');if not p.enabled then return {enabled=false} end
 local nr=p.rat=='nr';check(nr or p.rat=='lte','PCI 锁定网络类型无效')
 for key,max in pairs({pci=nr and 1007 or 503,arfcn=nr and 3279165 or 262143}) do check(type(p[key])=='number' and p[key]%1==0 and p[key]>=0 and p[key]<=max,'PCI 或频点超出范围') end
 return {enabled=true,rat=p.rat,pci=p.pci,arfcn=p.arfcn}
end
local function valid_operator(p)
 check(p.mode=='auto' or p.mode=='manual','运营商选择模式无效')
 check(p.mode=='auto' or type(p.plmn)=='string' and (#p.plmn==5 or #p.plmn==6) and p.plmn:match('^%d+$'),'运营商代码必须为 5 或 6 位数字')
 return {mode=p.mode,plmn=p.mode=='manual' and p.plmn or nil}
end
function M.request(req)
 acquire();local s=read();local p=req.params or {}
 if s.phase=='running' and now()-(s.started or 0)>3 and not (s.pid and n.kill(s.pid,0)) then s.phase='error';s.error='蜂窝操作中断，请刷新后重试';save(s) end
 if req.method=='status' then s.apn=apn_read();s.native_available=fs.access('/usr/libexec/quectel-rg620-singal-advanced');return s end
 if s.phase=='running' then check(p.request_id==s.id and p.request_id,'蜂窝设置正在处理中');return s end
 local allowed={refresh=true,['operator.scan']=true,['operator.set']=true,['cell.set']=true,['apn.set']=true};check(allowed[req.method],'未知蜂窝设置')
 check(type(p.request_id)=='string' and #p.request_id>=8 and #p.request_id<=80 and p.request_id:match('^[%w_%-]+$'),'请求编号无效')
 check(p.expected_revision==s.revision,'蜂窝设置已改变，请刷新后重试')
 local value
 if req.method=='cell.set' then value=valid_cell(p.value or {}) elseif req.method=='operator.set' then value=valid_operator(p.value or {}) elseif req.method=='apn.set' then value=apn_validate(p.value or {}) end
 if req.method~='refresh' then check(p.confirm==true,'请确认蜂窝设置操作') end
 maintenance.reserve('cellular',p.request_id)
 s.phase='running';s.id=p.request_id;s.method=req.method;s.started=now();s.error=nil;s.revision=(s.revision or 0)+1
 -- Credentials remain in a root-only job file, never process arguments or public status.
 atomic(root..'/request.json',{method=req.method,value=value,id=s.id})
 local pid=check(n.fork(),'无法启动蜂窝操作')
 if pid==0 then n.setsid();M.close();local d=n.open('/dev/null','r+');n.dup(d,n.stdin);n.dup(d,n.stdout);n.dup(d,n.stderr);d:close();n.exec('/usr/bin/lua','/usr/share/39wrt-fwa-webui/cellular-advanced.lua','worker',s.id);os.exit(127) end
 s.pid=pid;save(s);return s
end
function M.worker(id)
 n.nanosleep(0,200000000);local s=read();local req=json.parse(fs.readfile(root..'/request.json') or '');if s.id~=id or not req or req.id~=id then return end
 local ok,err=pcall(function()
  maintenance.claim('cellular',id)
  if req.method=='apn.set' then apn_apply(req.value)
  elseif req.method=='refresh' then
   local a,cell=pcall(native,'cell.get');local b,op=pcall(native,'operator.get');s.cell=a and cell.value or nil;s.operator=b and op.value or nil;check(a or b,'模组状态暂不可用')
  else
   local r=native(req.method,req.value)
   if req.method=='operator.scan' then s.entries=r.entries;s.scan_at=now()
   else
    local key=req.method=='cell.set' and 'cell' or 'operator';s[key]=r.value;local config=saved();config[key]=req.value;atomic(prefs,config)
   end
  end
  s.phase='done';s.observed_at=now()
 end)
 if not ok then s.phase='error';if req.method=='cell.set' then s.cell=nil elseif req.method=='operator.set' then s.operator=nil end;s.error=type(err)=='table' and err.message or '蜂窝设置失败，请重试' end
 fs.unlink(root..'/request.json');s.pid=nil;s.revision=s.revision+1;save(s);maintenance.finish('cellular',id)
end
function M.restore()
 -- Restore only explicit WebUI choices. Absent preferences adopt the modem's
 -- existing configuration, including settings made by the administrator via AT.
 local id='cell-restore-'..n.getpid()
 for _=1,24 do
  local ok=pcall(function()
   acquire();local job=read();check(job.phase~='running','蜂窝设置正在处理中')
   maintenance.reserve('cellular',id);maintenance.claim('cellular',id)
   local p=saved()
   for _,entry in ipairs({{'cell',valid_cell},{'operator',valid_operator}}) do
    local key=entry[1]
    if p[key] then
     local want=entry[2](p[key]);local actual=native(key..'.get').value;local same=type(actual)=='table'
     for name,value in pairs(want) do if type(actual)~='table' or actual[name]~=value then same=false end end
     if not same then native(key..'.set',want) end
    end
   end
  end)
  maintenance.finish('cellular',id);M.close()
  if ok then return end;n.nanosleep(5,0)
 end
end
function M.clean(action)
 acquire();check(read().phase~='running','蜂窝设置正在处理中')
 local path='/tmp/39wrt-clean-cellular.json'
 local function attempt(method,value)
  local ok,err=pcall(native,method,value)
  if not ok then
   local message='Clean upgrade '..method..': '..(type(err)=='table' and err.message or 'modem unavailable')
   n.syslog('warning',message);io.stderr:write(message..'\n')
  end
  return ok
 end
 if action=='prepare-clean' then
  local p=saved();local reset={version=1}
  if type(p.cell)=='table' and p.cell.enabled==true then reset.cell=valid_cell(p.cell) end
  if type(p.operator)=='table' and p.operator.mode=='manual' then reset.operator=valid_operator(p.operator) end
  -- Replace any previous attempt's journal only after acquiring the lock and
  -- validating the current preferences. Even an empty journal is owned by
  -- this attempt, so a later failure cannot replay stale modem settings.
  atomic(path,reset)
  if reset.cell then attempt('cell.set',{enabled=false}) end
  if reset.operator then attempt('operator.set',{mode='auto'}) end
 elseif action=='rollback-clean' then
  local p=json.parse(fs.readfile(path) or '')
  if type(p)=='table' then
   local ok=true
   if p.cell then ok=attempt('cell.set',valid_cell(p.cell)) and ok end
   if p.operator then ok=attempt('operator.set',valid_operator(p.operator)) and ok end
   if ok then fs.unlink(path) end
  end
 end
 return true
end
if arg and (arg[1]=='prepare-clean' or arg[1]=='rollback-clean') then
 local ok,err=pcall(M.clean,arg[1]);M.close()
 if not ok then local message=type(err)=='table' and err.message or 'Cellular clean-up failed';n.syslog('err',message);io.stderr:write(message..'\n');os.exit(1) end
elseif arg and arg[1]=='worker' then M.worker(arg[2]) elseif arg and arg[1]=='restore' then M.restore() end
return M
