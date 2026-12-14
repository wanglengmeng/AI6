-- SPDX-License-Identifier: MIT
local n,fs,json=require('nixio'),require('nixio.fs'),require('luci.jsonc')
local auth=dofile('/usr/share/39wrt-fwa-webui/auth.lua')
local mutex=dofile('/usr/share/39wrt-fwa-webui/maintenance-lock.lua')
local clock=dofile('/usr/share/39wrt-fwa-webui/system-clock.lua')
local backup=dofile('/usr/share/39wrt-fwa-webui/config-backup.lua')
local sha=dofile('/usr/share/39wrt-fwa-webui/sha256.lua')
local M={};local root='/tmp/39wrt-fwa-maintenance';local lock
local function check(ok,message) if not ok then error({code=-32000,message=message},0) end;return ok end
local function now() return tonumber((fs.readfile('/proc/uptime') or ''):match('^[%d.]+')) or 0 end
local function token() return sha(fs.readfile('/proc/sys/kernel/random/boot_id') or '') end
local function acquire()
 local st=fs.lstat(root);check(not st or st.type=='dir' and st.uid==0,'维护暂存区不可用')
 if not st then check(fs.mkdir(root,'700'),'维护暂存区不可用') end
 lock=check(n.open(root..'/lock','w','600'),'维护暂存区不可用');check(lock:lock('tlock'),'系统维护正在进行，请稍后重试')
end
function M.close() if lock then lock:close();lock=nil end end
local function read() return json.parse(fs.readfile(root..'/state.json') or '') or {phase='idle'} end
local function save(s)
 local f=check(n.open(root..'/state.new','w','600'),'无法保存维护状态');local ok=f:writeall(json.stringify(s));f:close()
 check(ok and fs.rename(root..'/state.new',root..'/state.json'),'无法保存维护状态')
end
local function public(s)
 return {phase=s.phase,id=s.id,kind=s.kind,name=s.name,size=s.size,received=s.received,package=s.package,error=s.error,
  sha256=s.sha256,boot_token=token(),previous_boot_token=s.boot_token,chunk_size=262144}
end
local function busy(s) return s.phase=='validating' or s.phase=='running' or s.phase=='rebooting' end
local function random() local f=check(n.open('/dev/urandom','r'),'无法创建维护任务');local b=f:read(32);f:close();return n.bin.hexlify(check(b and #b==32 and b,'无法创建维护任务')) end
local function clean()
 for _,name in ipairs({'upload.bin','local.ipk','local-opkg.conf','state.json','state.new','package-scan.json','opkg.log'}) do fs.unlink(root..'/'..name) end
end
local function known(s,p) check(type(p.id)=='string' and s.id==p.id,'维护任务已改变，请重新选择文件') end
local function launch(s,action)
 mutex.reserve('system',s.id)
 local pid=check(n.fork(),'无法启动维护任务')
 if pid==0 then
  n.setsid();M.close();local d=n.open('/dev/null','r+');n.dup(d,n.stdin);n.dup(d,n.stdout);n.dup(d,n.stderr);d:close()
  n.exec('/usr/bin/lua','/usr/share/39wrt-fwa-webui/maintenance.lua',action,s.id);os.exit(127)
 end
 s.worker=pid;s.updated=now();save(s)
end
local function digest(path)
 local ok,text=auth.command(30,nil,'/usr/bin/openssl','dgst','-sha256','-r',path)
 local hash=text and text:match('^(%x+)%s');return check(ok and hash and #hash==64 and hash:lower(),'文件完整性校验失败')
end
local function capabilities()
 local u=require('uci').cursor();local port,protocol
 local preferred=os.getenv('HTTPS')=='on' and {'https','http'} or {'http','https'}
 for _,scheme in ipairs(preferred) do
  local values=u:get('uhttpd','main','listen_'..scheme);if type(values)=='string' then values={values} end
  for _,v in ipairs(values or {}) do
   local p=tonumber(v:match(':(%d+)$'))
   if p and p>=1 and p<=65535 then
    local sock=n.socket('inet','stream');if sock then sock:setsockopt('socket','sndtimeo',1);local ok=sock:connect('127.0.0.1',p);sock:close();if ok then port=p;protocol=scheme;break end end
   end
  end
  if port then break end
 end
 u:close()
 return {luci=fs.access('/www/cgi-bin/luci') and port or false,luci_protocol=protocol,ipk=fs.access('/bin/opkg') or fs.access('/usr/bin/opkg'),clock=clock.status()}
end
M.capabilities=capabilities
function M.request(req)
 acquire();local s=read();local p=req.params or {};local method=req.method
 if busy(s) and s.worker and now()-(s.updated or 0)>3 and not n.kill(s.worker,0) then s.phase='error';s.error='维护任务中断，请重试';save(s) end
 if method=='system.status' then local result=public(s);result.capabilities=capabilities();return result end
 if method=='backup.create' then
  check(not busy(s),'系统维护正在进行，请稍后重试')
  auth.acquire();auth.verify_password(p);auth.close()
  local id=random();mutex.reserve('backup',id);mutex.claim('backup',id)
  auth.command(10,nil,'/etc/init.d/39wrt-fwa-traffic','stop');clock.persist(true)
  local ok,result=pcall(backup.export);auth.command(5,nil,'/etc/init.d/39wrt-fwa-traffic','start');mutex.finish('backup',id);if not ok then error(result,0) end
  return {backup=result}
 end
 if method=='system.clock.set' then
  check(type(p.epoch)=='number' and p.epoch%1==0 and p.epoch>=1577836800 and p.epoch<4102444800 and p.confirm==true,'时间参数无效')
  local id=random();mutex.reserve('clock',id);mutex.claim('clock',id)
  local ok=auth.command(5,nil,'/bin/date','-s','@'..string.format('%.0f',p.epoch))
  local saved=ok and clock.synchronised('administrator');mutex.finish('clock',id)
  check(saved,'时间保存失败');return {clock=clock.status()}
 end
 if method=='system.reboot' then
  check(p.confirm==true and not busy(s),'请确认重启并等待当前操作完成')
  s={kind='reboot',id=random(),phase='running',boot_token=token()};launch(s,'reboot');return public(s)
 end
 if method=='file.begin' then
  check(not busy(s),'系统维护正在进行，请稍后重试')
  check(p.kind=='restore' or p.kind=='package','文件用途无效')
  check(type(p.name)=='string' and #p.name>0 and #p.name<=240 and not p.name:find('[%z\1-\31\127/\\]'),'文件名无效')
  local max=p.kind=='restore' and backup.limit or 67108864
  check(type(p.size)=='number' and p.size%1==0 and p.size>0 and p.size<=max,'文件大小无效')
  local space=fs.statvfs(root);check(space and p.size*3+33554432<space.bavail*(space.frsize or space.bsize),'暂存空间不足')
  clean();local f=check(n.open(root..'/upload.bin','w','600'),'无法暂存文件');f:close()
  s={id=random(),kind=p.kind,name=p.name,size=p.size,received=0,phase='uploading'};save(s);return public(s)
 end
 known(s,p)
 if method=='file.remove' then check(not busy(s),'系统维护正在进行，请稍后重试');clean();return public({phase='idle'}) end
 if method=='file.validate' then
  check(s.phase=='uploading' and s.received==s.size,'文件尚未上传完整');s.phase='validating';launch(s,'validate');return public(s)
 end
 if method=='file.apply' then
  check(p.confirm==true,'请确认维护操作')
  if s.phase=='running' or s.phase=='rebooting' then return public(s) end
  check(s.phase=='ready','文件尚未通过校验')
  s.phase='running';s.boot_token=token();launch(s,'apply');return public(s)
 end
 error({code=-32601,message='未知维护操作'},0)
end
function M.upload()
 acquire();local s=read();local id,offset=(os.getenv('QUERY_STRING') or ''):match('^id=(%x+)&offset=(%d+)$');offset=tonumber(offset);known(s,{id=id})
 local length=tonumber(os.getenv('CONTENT_LENGTH'))
 check(os.getenv('REQUEST_METHOD')=='POST' and s.phase=='uploading' and offset==s.received and length and length%1==0 and length>0 and length<=262144 and offset+length<=s.size,'上传进度无效')
 local body=io.read(length);check(body and #body==length,'上传中断，请重试')
 local st=fs.lstat(root..'/upload.bin');check(st and st.type=='reg' and st.size==offset,'暂存文件不完整')
 local f=check(n.open(root..'/upload.bin','a','600'),'无法暂存文件');local ok=f:writeall(body);f:close();check(ok,'暂存空间不足')
 s.received=offset+length;save(s);return public(s)
end
local function package_info()
 local ok,text=auth.command(120,nil,'/usr/libexec/39wrt-fwa-package-scan',root..'/upload.bin',root)
 local v=ok and json.parse(text);check(type(v)=='table' and type(v.control)=='string' and not v.control:find('%z'),'插件文件无效')
 local fields={};for key,value in v.control:gmatch('([%w%-]+):[ \t]*([^\r\n]*)') do check(not fields[key],'插件信息无效');fields[key]=value end
 check(fields.Package and fields.Package:match('^[%w][%w%+%.%-_]*$') and fields.Version and #fields.Version<=128 and fields.Architecture,'插件信息无效')
 local archok,architectures=auth.command(5,nil,'/bin/opkg','print-architecture');local compatible=false
 for arch in (architectures or ''):gmatch('arch%s+(%S+)%s+%d+') do if arch==fields.Architecture then compatible=true end end
 check(archok and compatible,'插件架构与设备不兼容')
 local installed=0;if fields['Installed-Size']~=nil then installed=tonumber(fields['Installed-Size']) end
 check(type(v.unpacked_bytes)=='number' and installed and installed>=0 and installed<268435456,'插件空间信息无效')
 local required=math.max(v.unpacked_bytes,installed)*1.5+4194304
 local st=fs.statvfs('/overlay');check(st and st.bavail*(st.frsize or st.bsize)>=required,'设备存储空间不足')
 return {name=fields.Package,version=fields.Version,architecture=fields.Architecture,unpacked_bytes=v.unpacked_bytes}
end
local function reboot(s,restored)
 if not restored then auth.command(10,nil,'/etc/init.d/39wrt-fwa-traffic','stop');clock.persist(true) end
 s.phase='rebooting';save(s);n.nanosleep(2,0)
 check(auth.command(10,nil,'/sbin/reboot'),'重启请求失败')
 n.nanosleep(60,0);error({code=-32000,message='系统未完成重启，请重试'},0)
end
function M.worker(action,id)
 n.nanosleep(0,200000000)
 local s=read();if s.id~=id or not busy(s) then return end
 local ok,err=pcall(function()
  mutex.claim('system',id)
  if action=='reboot' then reboot(s);return end
  local hash=digest(root..'/upload.bin')
  if action=='validate' then
   if s.kind=='restore' then backup.preflight(json.parse(fs.readfile(root..'/upload.bin') or ''))
   else s.package=package_info() end
   s.sha256=hash;s.phase='ready';s.worker=nil;save(s);return
  end
  check(action=='apply' and hash==s.sha256,'暂存文件发生变化，请重新上传')
  if s.kind=='restore' then
   auth.command(10,nil,'/etc/init.d/39wrt-fwa-traffic','stop');clock.persist(true)
   auth.command(10,nil,'/etc/init.d/39wrt-fwa-clock','stop')
   backup.stage(json.parse(fs.readfile(root..'/upload.bin') or ''))
   auth.command(10,nil,'/etc/init.d/quectel-rg620-singal','stop')
   check(backup.recover(),'配置恢复失败，已还原原配置')
   fs.unlink('/var/run/39wrt-fwa-clock.json');reboot(s,true)
  else
   package_info()
   -- Local package only; native opkg dependency/version/space checks stay on.
   -- No force flags and no invented --no-network option.
   check(fs.rename(root..'/upload.bin',root..'/local.ipk'),'插件暂存文件不可用')
   -- An isolated empty feed set cannot fetch dependencies behind the user's
   -- back. Native opkg still enforces architecture and dependency constraints.
   fs.mkdir(root..'/lists','700');fs.mkdir(root..'/empty-conf','700')
   -- -f alone still loads /etc/opkg/*.conf in this SDK. Limit the secondary
   -- config search as well; the setting belongs only to this detached worker.
   n.setenv('OPKG_CONF_DIR',root..'/empty-conf')
   local archok,architectures=auth.command(5,nil,'/bin/opkg','print-architecture');check(archok,'插件架构不兼容')
   local archlines='';for name,priority in architectures:gmatch('arch ([%w_%-]+) (%d+)') do archlines=archlines..'arch '..name..' '..priority..'\n' end
   check(#archlines>0,'插件架构不兼容')
   check(fs.writefile(root..'/local-opkg.conf','dest root /\ndest ram /tmp\nlists_dir ext '..root..'/lists\noption overlay_root /overlay\noption lock_file /var/lock/opkg.lock\n'..archlines),'插件安装失败，请检查依赖和系统日志')
   local installed,log=auth.command(300,nil,'/bin/opkg','-f',root..'/local-opkg.conf','install',root..'/local.ipk')
   fs.unlink(root..'/local.ipk')
   fs.writefile(root..'/opkg.log',(log or ''):sub(1,262144));fs.chmod(root..'/opkg.log','600')
   check(installed,'插件安装失败，请检查依赖和系统日志')
   s.phase='done';s.worker=nil;save(s)
  end
 end)
 mutex.finish('system',id)
 if not ok then
  s.phase='error';s.error=type(err)=='table' and err.message or '系统维护失败，请重试';s.worker=nil;save(s)
  if s.kind=='restore' and action=='apply' then
   auth.command(5,nil,'/etc/init.d/39wrt-fwa-clock','start');auth.command(5,nil,'/etc/init.d/39wrt-fwa-traffic','start')
   auth.command(10,nil,'/etc/init.d/quectel-rg620-singal','start')
  end
 end
end
if arg and (arg[1]=='validate' or arg[1]=='apply' or arg[1]=='reboot') then M.worker(arg[1],arg[2]) end
return M
