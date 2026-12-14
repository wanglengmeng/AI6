-- SPDX-License-Identifier: MIT
-- Installed IPKs are trusted system code. This boundary limits what a browser
-- can invoke; it is not a sandbox for a malicious root-installed package.
local fs,json,n=require('nixio.fs'),require('luci.jsonc'),require('nixio')
local auth=dofile('/usr/share/39wrt-fwa-webui/auth.lua')
local M={}
local manifests='/usr/share/39wrt-fwa-webui/toolbox.d'
local assets='/usr/share/39wrt-fwa-plugins'
local executables='/usr/libexec/39wrt-fwa-plugins'
local locks='/var/run/39wrt-fwa-toolbox'
local icons={tools=true,chart=true,network=true,terminal=true,info=true,settings=true,speedometer=true,shield=true,layers=true,wifi=true}
local reserved={at=true,ttyd=true,speedtest=true,plugins=true,luci=true,signaling=true}
local lock
local function check(ok,message) if not ok then error({code=-32000,message=message},0) end;return ok end
local function id(value) return type(value)=='string' and #value>=1 and #value<=48 and value:match('^[a-z][a-z0-9%-]*$') and not reserved[value] end
local function trusted(path,kind,limit)
 local st=fs.lstat(path)
 -- nixio exposes symbolic permissions, not a POSIX st_mode bitmask.
 return st and st.type==kind and st.uid==0 and type(st.modestr)=='string' and #st.modestr==9 and st.modestr:sub(5,5)=='-' and st.modestr:sub(8,8)=='-' and (not limit or st.size<=limit) and st
end
local function directory(path)
 if not trusted(path,'dir') then return false end
 local parent=path:match('^(.*)/[^/]+$')
 return parent=='' or parent=='/' or directory(parent)
end
local function fields(object,allowed)
 if type(object)~='table' then return false end
 for key in pairs(object) do if not allowed[key] then return false end end
 return true
end
local function label(value)
 return type(value)=='string' and #value>0 and #value<=160 and not value:find('[%z\1-\31\127]')
end
local function validate(value,name)
 if not fields(value,{schema_version=true,id=true,title=true,icon=true,order=true,methods=true}) or value.schema_version~=1 or not id(value.id) or name~=value.id..'.json' then return false end
 if not fields(value.title,{['zh-CN']=true,en=true,ja=true}) or not label(value.title.en) then return false end
 for _,v in pairs(value.title) do if not label(v) then return false end end
 if not icons[value.icon] or type(value.order)~='number' or value.order%1~=0 or value.order<0 or value.order>10000 then return false end
 if type(value.methods)~='table' or #value.methods>32 then return false end
 local seen,count={},0
 for key,v in pairs(value.methods) do
  if type(key)~='number' or key<1 or key>#value.methods or key%1~=0 or type(v)~='string' or #v>48 or not v:match('^[a-z][a-z0-9_.%-]*$') or seen[v] then return false end
  seen[v]=true;count=count+1
 end
 if count~=#value.methods then return false end
 local folder=assets..'/'..value.id
 if not directory(folder) or not trusted(folder..'/index.html','reg',1048576) then return false end
 if #value.methods>0 and (not directory(executables..'/'..value.id) or not trusted(executables..'/'..value.id..'/rpc','reg',1048576) or not fs.access(executables..'/'..value.id..'/rpc','x')) then return false end
 return true
end
local function index()
 local result,entries,counts,rejected={},{},{},0
 if not directory(manifests) then return result,0 end
 local total=0
 for name in fs.dir(manifests) do
  if name:match('^[a-z][a-z0-9%-]*%.json$') then
   total=total+1
   if total>128 then return {},total end
   local path=manifests..'/'..name
   local value=trusted(path,'reg',16384) and json.parse(fs.readfile(path) or '')
   if type(value)=='table' and id(value.id) then counts[value.id]=(counts[value.id] or 0)+1 end
   if validate(value,name) then entries[#entries+1]=value else rejected=rejected+1 end
  end
 end
 for _,entry in ipairs(entries) do
  if counts[entry.id]==1 then result[#result+1]=entry else rejected=rejected+1 end
 end
 table.sort(result,function(a,b) return a.order==b.order and a.id<b.id or a.order<b.order end)
 return result,rejected
end
function M.close() if lock then lock:close();lock=nil end end
-- jsonc deliberately maps both empty JSON containers to an empty Lua table and
-- drops null members. Keep the authenticated request's params slice intact.
-- The scanner checks JSON syntax and locates slices; jsonc remains the decoder.
local function skip_space(text,pos)
 while text:sub(pos,pos):match('[ \t\r\n]') do pos=pos+1 end
 return pos
end
local function string_end(text,pos)
 check(text:sub(pos,pos)=='"','插件操作不可用')
 pos=pos+1
 while pos<=#text do
  local c=text:sub(pos,pos)
  if c=='\\' then
   local escape=text:sub(pos+1,pos+1)
   if escape=='u' then
    check(text:sub(pos+2,pos+5):match('^%x%x%x%x$'),'插件操作不可用');pos=pos+6
   else
    check(escape:match('^["\\/bfnrt]$'),'插件操作不可用');pos=pos+2
   end
  elseif c=='"' then return pos+1
  else check(c:byte()>=32,'插件操作不可用');pos=pos+1 end
 end
 check(false,'插件操作不可用')
end
local function value_end(text,pos,depth)
 depth=(depth or 0)+1;check(depth<=64,'插件操作不可用')
 local c=text:sub(pos,pos)
 if c=='"' then return string_end(text,pos) end
 if c=='{' or c=='[' then
  local object=c=='{';local close=object and '}' or ']'
  pos=skip_space(text,pos+1)
  if text:sub(pos,pos)==close then return pos+1 end
  while true do
   if object then
    pos=skip_space(text,string_end(text,pos));check(text:sub(pos,pos)==':','插件操作不可用');pos=skip_space(text,pos+1)
   end
   pos=skip_space(text,value_end(text,pos,depth))
   if text:sub(pos,pos)==close then return pos+1 end
   check(text:sub(pos,pos)==',','插件操作不可用');pos=skip_space(text,pos+1)
  end
 end
 for _,literal in ipairs({'true','false','null'}) do
  if text:sub(pos,pos+#literal-1)==literal then return pos+#literal end
 end
 if c=='-' then pos=pos+1 end
 c=text:sub(pos,pos)
 if c=='0' then pos=pos+1
 else
  check(c:match('^[1-9]$'),'插件操作不可用')
  repeat pos=pos+1 until not text:sub(pos,pos):match('^%d$')
 end
 if text:sub(pos,pos)=='.' then
  pos=pos+1;check(text:sub(pos,pos):match('^%d$'),'插件操作不可用')
  repeat pos=pos+1 until not text:sub(pos,pos):match('^%d$')
 end
 c=text:sub(pos,pos)
 if c=='e' or c=='E' then
  pos=pos+1;c=text:sub(pos,pos);if c=='+' or c=='-' then pos=pos+1 end
  check(text:sub(pos,pos):match('^%d$'),'插件操作不可用')
  repeat pos=pos+1 until not text:sub(pos,pos):match('^%d$')
 end
 return pos
end
local function member(text,name)
 local pos=skip_space(text,1);check(text:sub(pos,pos)=='{','插件操作不可用')
 check(skip_space(text,value_end(text,pos))>#text,'插件操作不可用');pos=skip_space(text,pos+1)
 local found
 while text:sub(pos,pos)~='}' do
  local last=string_end(text,pos);local key=json.parse(text:sub(pos,last-1))
  pos=skip_space(text,last);check(text:sub(pos,pos)==':','插件操作不可用');pos=skip_space(text,pos+1)
  last=value_end(text,pos)
  if key==name then found=text:sub(pos,last-1) end
  pos=skip_space(text,last)
  if text:sub(pos,pos)=='}' then break end
  check(text:sub(pos,pos)==',','插件操作不可用');pos=skip_space(text,pos+1)
 end
 check(skip_space(text,pos+1)>#text,'插件操作不可用')
 return found
end
local function parameters(raw)
 check(type(raw)=='string' and #raw<=4096,'插件操作不可用')
 local outer=member(raw,'params');check(outer,'插件操作不可用')
 local value=member(outer,'params') or '{}'
 check(value:sub(1,1)=='{','插件操作不可用')
 local parts,pos={},1
 while pos<=#value do
  local c=value:sub(pos,pos)
  if c=='"' then local last=string_end(value,pos);parts[#parts+1]=value:sub(pos,last-1);pos=last
  else if not c:match('[ \t\r\n]') then parts[#parts+1]=c end;pos=pos+1 end
 end
 local compact=table.concat(parts);check(#compact<=3000,'插件操作不可用')
 return compact
end
function M.request(req,raw)
 local list,rejected=index();local p=req.params or {}
 if req.method=='toolbox.list' then
  local maintenance=dofile('/usr/share/39wrt-fwa-webui/maintenance.lua')
  local c=maintenance.capabilities()
  return {schema_version=1,plugins=list,rejected=rejected,luci=c.luci,luci_protocol=c.luci_protocol}
 end
 check(id(p.id),'插件不可用')
 local entry
 for _,v in ipairs(list) do if v.id==p.id then entry=v;break end end
 check(entry,'插件不可用')
 if req.method=='toolbox.view' then
  local html=fs.readfile(assets..'/'..entry.id..'/index.html')
  check(type(html)=='string' and #html<=1048576 and not html:find('%z'),'插件页面不可用')
  return {plugin=entry,html=html}
 end
 check(req.method=='toolbox.call','未知插件接口')
 local allowed=false
 for _,method in ipairs(entry.methods) do if p.method==method then allowed=true end end
 check(allowed,'插件操作不可用')
 local params=parameters(raw)
 check(not fs.access('/tmp/system-led-upgrade') and not fs.access('/tmp/system-led-reset'),'系统维护正在进行，请稍后重试')
 if not fs.lstat(locks) then check(fs.mkdir(locks,'700'),'插件服务不可用') end
 check(trusted(locks,'dir'),'插件服务不可用')
 local path=locks..'/'..entry.id..'.lock'
 check(not fs.lstat(path) or trusted(path,'reg',0),'插件服务不可用')
 lock=check(n.open(path,'w','600'),'插件服务不可用')
 check(lock:lock('tlock'),'插件正在处理，请稍后重试')
 -- No method, filename, or parameter is ever evaluated as shell code.
 local ok,text=auth.command(15,'{"method":'..json.stringify(p.method)..',"params":'..params..'}\n',executables..'/'..entry.id..'/rpc')
 M.close()
 check(ok,'插件操作失败或超时')
 local result=json.parse(text or '')
 check(type(result)=='table' and (result.result~=nil or type(result.error)=='table'),'插件返回了无效数据')
 local valid,payload=pcall(member,text,'result')
 check(valid,'插件返回了无效数据')
 local error_valid,error_payload=pcall(member,text,'error')
 check(error_valid and (payload~=nil)~=(error_payload~=nil),'插件返回了无效数据')
 if result.error then check(false,label(result.error.message) and result.error.message or '插件操作失败') end
 check(payload and payload~='null','插件返回了无效数据')
 return {data=result.result},'{"data":'..payload..'}'
end
M.index=index
return M
