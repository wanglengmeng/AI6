-- SPDX-License-Identifier: MIT
-- Shared, authenticated firmware staging. No board allowlist or forced upgrades.
local n, fs, json = require('nixio'), require('nixio.fs'), require('luci.jsonc')
local notes=dofile('/usr/share/39wrt-fwa-webui/release-notes.lua')
local maintenance=dofile('/usr/share/39wrt-fwa-webui/maintenance-lock.lua')
local M, lock = {}, nil
local root='/tmp/39wrt-fwa-upgrade'
local image, prepared, statefile = root..'/upload.bin', root..'/prepared.bin', root..'/state.json'
-- Amortize authenticated CGI startup without buffering the whole firmware.
-- One upload holds the staging lock, so at most one 4 MiB body is resident.
local chunk_size, ceiling = 4194304, 268435456
local function fail(message, code) error({code=code or -32000,message=message},0) end
local function check(ok,message) if not ok then fail(message) end;return ok end
local function now() return tonumber((fs.readfile('/proc/uptime') or ''):match('^[%d.]+')) or 0 end
local function read() return json.parse(fs.readfile(statefile) or '') or {phase='idle'} end
local function save(s)
    local f=check(n.open(statefile..'.new','w','600'),'无法保存升级状态')
    local ok=f:writeall(json.stringify(s));f:close()
    check(ok and fs.rename(statefile..'.new',statefile),'无法保存升级状态')
end
local function acquire()
    local st=fs.lstat(root)
    check(not st or st.type=='dir' and st.uid==0,'暂存区不可用')
    if not st then check(fs.mkdir(root,'700'),'无法创建暂存区') end
    fs.chmod(root,'700')
    lock=check(n.open(root..'/lock','w','600'),'暂存区不可用')
    check(lock:lock('tlock'),'另一个升级操作正在进行，请稍后重试')
end
function M.close() if lock then lock:close();lock=nil end end
local function busy(s) return s.phase=='validating' or s.phase=='starting' or s.phase=='upgrading' end
local function remove()
    for _,p in ipairs({image,prepared,root..'/check.log',root..'/archive.log',root..'/vendor_info',root..'/notes.tmp',statefile}) do fs.unlink(p) end
end
local function max_size(reclaim)
    local st=fs.statvfs(root);local mem=fs.readfile('/proc/meminfo') or ''
    local available=(tonumber(mem:match('MemAvailable:%s+(%d+)')) or 0)*1024
    local swap=(tonumber(mem:match('SwapFree:%s+(%d+)')) or 0)*1024
    local disk=st and st.bavail*(st.frsize or st.bsize) or 0
    if reclaim then
        for _,path in ipairs({image,prepared}) do local size=fs.stat(path,'size') or 0;disk=disk+size;available=available+size end
    end
    -- Upload, optional ZIP expansion and flashing scratch space, plus headroom.
    return math.max(0,math.min(ceiling,math.floor((math.min(disk,available+swap)-64*1024*1024)/2)))
end
local function public(s)
    local boot=dofile('/usr/share/39wrt-fwa-webui/sha256.lua')(fs.readfile('/proc/sys/kernel/random/boot_id') or '')
    return {phase=s.phase,id=s.id,name=s.name,size=s.size,received=s.received,sha256=s.sha256,boot_token=boot,
        error=s.error,notes=s.notes,keep_config=s.keep_config~=false,max_size=max_size(s.phase=='error'),chunk_size=chunk_size,started=s.started}
end
local function random()
    local f=check(n.open('/dev/urandom','r'),'无法创建上传任务');local b=f:read(32);f:close()
    return n.bin.hexlify(check(b and #b==32 and b,'无法创建上传任务'))
end
local function known(s,p)
    check(type(p.id)=='string' and p.id==s.id,'暂存固件已改变，请重新上传')
end
local function launch(s,action)
    maintenance.reserve('upgrade',s.id)
    local pid=check(n.fork(),'无法启动升级任务')
    if pid==0 then
        n.setsid();M.close()
        local d=n.open('/dev/null','r+');n.dup(d,n.stdin);n.dup(d,n.stdout);n.dup(d,n.stderr);d:close()
        n.exec('/usr/bin/lua','/usr/share/39wrt-fwa-webui/upgrade.lua',action,s.id);os.exit(127)
    end
    s.worker=pid;s.updated=now();save(s)
end
local function stale(s)
    if (s.phase=='validating' or s.phase=='starting') and s.worker and now()-(s.updated or 0)>2 and not n.kill(s.worker,0) then
        s.phase='error';s.error='升级任务中断，请重新上传';save(s)
    elseif not busy(s) and s.phase~='idle' and now()-(s.updated or 0)>3600 then
        remove();s={phase='idle'}
    end
    return s
end
function M.request(req)
    acquire();local s=stale(read());local p=req.params or {};local action=req.method
    if action=='upgrade.status' then local result=public(s);result.current_notes=notes.current();return result end
    if action=='upgrade.begin' then
        check(not busy(s),'设备正在处理固件，请稍候')
        check(s.phase=='idle' or s.phase=='error','已有暂存固件，请先移除')
        check(type(p.name)=='string' and #p.name>0 and #p.name<=240 and not p.name:find('[%z\1-\31\127/\\]'),'文件名无效')
        check(p.keep_config==nil or type(p.keep_config)=='boolean','升级选项无效')
        remove()
        check(type(p.size)=='number' and p.size%1==0 and p.size>=1024,'固件文件无效')
        check(p.size<=max_size(),'暂存空间不足，请选择较小的升级文件')
        local f=check(n.open(image,'w','600'),'无法暂存固件');f:close()
        s={phase='uploading',id=random(),name=p.name,size=p.size,received=0,keep_config=p.keep_config~=false,updated=now()};save(s);return public(s)
    end
    known(s,p)
    if action=='upgrade.remove' then check(not busy(s),'设备正在处理固件，请稍候');remove();return public({phase='idle'}) end
    if action=='upgrade.validate' then
        check(s.phase=='uploading' and s.received==s.size,'固件尚未上传完整')
        s.phase='validating';launch(s,'validate');return public(s)
    end
    if action=='upgrade.start' then
        check(p.confirm==true,'请确认立即升级')
        if s.phase=='starting' or s.phase=='upgrading' then return public(s) end -- Idempotent retry.
        check(s.phase=='ready','固件尚未通过校验')
        s.phase='starting';launch(s,'start');return public(s)
    end
    fail('未知升级操作',-32601)
end
function M.upload()
    acquire();local s=stale(read())
    local id,offset=(os.getenv('QUERY_STRING') or ''):match('^id=(%x+)&offset=(%d+)$')
    offset=tonumber(offset);known(s,{id=id})
    check(s.phase=='uploading' and offset==s.received,'上传进度已改变，请重新上传')
    local length=tonumber(os.getenv('CONTENT_LENGTH'))
    check(os.getenv('REQUEST_METHOD')=='POST' and length and length%1==0 and length>0 and length<=chunk_size and offset+length<=s.size,'上传数据无效')
    local body=io.read(length);check(body and #body==length,'上传中断，请重新上传')
    local st=fs.lstat(image);check(st and st.type=='reg' and st.size==offset,'暂存固件不完整，请重新上传')
    local f=check(n.open(image,'a','600'),'无法暂存固件');local ok=f:writeall(body);f:close()
    if not ok then s.phase='error';s.error='暂存空间不足，请重新上传';save(s);fail(s.error) end
    s.received=offset+length;s.updated=now();save(s);return public(s)
end
-- Execute only fixed programs/argv; all filenames stay in the root-owned folder.
-- Validation is detached from HTTP so the web server's CGI timeout cannot kill it.
local function run(timeout,output,limit,...)
    local args={...};fs.unlink(output)
    local pid=check(n.fork(),'无法运行校验工具')
    if pid==0 then
        n.setsid();n.chdir(root)
        local out=n.open(output,'w','600');n.dup(out,n.stdout);out:close()
        local err=n.open(root..'/check.log','a','600');n.dup(err,n.stderr);err:close()
        -- Only this digest child bypasses optional OpenSSL configuration.
        -- Native signature verification retains its original environment.
        if args[1]=='/usr/bin/openssl' then n.setenv('OPENSSL_CONF','/dev/null') end
        n.exec(unpack(args));os.exit(127)
    end
    local until_time=now()+timeout
    while true do
        local p,why,rc=n.waitpid(pid,'nohang')
        if p and p>0 then return why=='exited' and rc==0 end
        local st=fs.stat(output)
        if now()>until_time or st and st.size>limit then n.kill(-pid,9);n.waitpid(pid);return false end
        n.nanosleep(0,50000000)
    end
end
local function digest(path)
    check(run(30,root..'/archive.log',1024,'/usr/bin/openssl','dgst','-sha256','-r',path),'固件完整性校验失败')
    local hash=(fs.readfile(root..'/archive.log') or ''):match('^(%x+)%s')
    return check(hash and #hash==64 and hash:lower(),'固件完整性校验失败')
end
local function tar_check(path)
    -- One bounded streaming pass checks all entries and gzip integrity while
    -- reading vendor_info. Native sysupgrade still verifies the original image.
    check(run(180,root..'/archive.log',524288,'/usr/libexec/39wrt-fwa-upgrade-scan',path),'固件文件无效或不完整')
    local scan=json.parse(fs.readfile(root..'/archive.log') or '')
    check(type(scan)=='table' and type(scan.files)=='table' and type(scan.largest)=='number' and
        type(scan.vendor_info)=='string','固件内容无效')
    local seen=scan.files
    local space=fs.statvfs(root)
    check(space and scan.largest+32*1024*1024<space.bavail*(space.frsize or space.bsize),'固件解包空间不足')
    check(seen.vendor_info and seen['root.squashfs'] and (seen['boot.img'] or seen['boot-verified.img']),'请选择完整的系统升级文件')
    local current=(fs.readfile('/etc/vendor_info') or ''):match('SUBTARGET=([^%s]+)')
    local target=scan.vendor_info:match('SUBTARGET=([^%s]+)')
    check(current and target==current,'固件与当前设备不匹配')
end
local function prepare(s)
    local st=fs.lstat(image);check(st and st.type=='reg' and st.size==s.size,'固件上传不完整')
    local f=io.open(image,'rb');local magic=f:read(4);f:close()
    local verify=require('uci').cursor():get('system','@system[0]','ql_sec_fota')=='1'
    local path=image
    if magic=='PK\3\4' then
        check(run(10,root..'/archive.log',8192,'/usr/bin/unzip','-l',image),'升级压缩包无效')
        local ok,files,total=pcall(notes.entries,fs.readfile(root..'/archive.log') or '')
        check(ok,'升级压缩包内容无效')
        local bytes=files['sysupgrade.bin']
        s.notes={}
        for name,size in pairs(files) do
            if notes.locale(name) or name=='manifest.json' then
                check(run(15,root..'/notes.tmp',size+1024,'/usr/bin/unzip','-p',image,name),'更新日志读取失败')
                local content=fs.readfile(root..'/notes.tmp') or ''
                check(#content==size,'更新日志读取失败')
                if name=='manifest.json' then s.manifest=json.parse(content)
                else check(notes.text(content),'更新日志内容无效');s.notes[notes.locale(name)]=content end
            end
        end
        fs.unlink(root..'/notes.tmp')
        local free=fs.statvfs(root);check(free and bytes*2+32*1024*1024<free.bavail*(free.frsize or free.bsize),'暂存空间不足')
        check(run(180,prepared,bytes+1024,'/usr/bin/unzip','-p',image,'sysupgrade.bin'),'升级压缩包不完整')
        check(fs.stat(prepared,'size')==bytes,'升级压缩包不完整')
        tar_check(prepared)
        s.firmware_sha256=digest(prepared)
        s.target=(fs.readfile('/etc/vendor_info') or ''):match('SUBTARGET=([^%s]+)')
        if files['manifest.json'] then
            local m=s.manifest
            local board=(fs.readfile('/tmp/sysinfo/board_name') or ''):match('^(%S+)')
            check(type(m)=='table' and m.format=='39wrt-update' and m.version==1 and m.target==s.target and
                (not m.board or m.board==board) and type(m.firmware)=='table' and m.firmware.file=='sysupgrade.bin' and
                m.firmware.sha256==s.firmware_sha256 and type(m.release_notes)=='table','升级包信息与固件不匹配')
            for _,locale in ipairs({'zh-CN','en','ja'}) do
                check(m.release_notes[locale]=='update.'..locale..'.md' and s.notes[locale],'升级包缺少更新日志')
            end
        end
        s.manifest=nil
        -- A signed-FOTA system must keep the original ZIP for native verification.
        path=verify and image or prepared
        if verify then fs.unlink(prepared) else fs.unlink(image) end
    else
        tar_check(image)
        s.firmware_sha256=digest(image)
        s.target=(fs.readfile('/etc/vendor_info') or ''):match('SUBTARGET=([^%s]+)')
    end
    return path
end
local function checked(path,keep)
    fs.unlink(root..'/check.log')
    local args={'/sbin/sysupgrade','-T'};if not keep then args[#args+1]='-n' end;args[#args+1]=path
    check(run(240,root..'/check.log',262144,unpack(args)),'固件未通过系统校验，请使用适配此设备的升级文件')
end
function M.worker(action,id)
    n.nanosleep(0,200000000)
    local s=read();if s.id~=id or not busy(s) then return end
    local ok,err=pcall(function()
        maintenance.claim('upgrade',s.id)
        if action=='validate' then
            local path=prepare(s);local hash=digest(path);checked(path,s.keep_config~=false)
            check(digest(path)==hash,'校验时固件发生变化，请重新上传')
            s.path=path;s.sha256=hash;s.phase='ready';s.worker=nil;s.updated=now();save(s)
        elseif action=='start' then
            check(s.path==image or s.path==prepared,'暂存固件不可用')
            check(digest(s.path)==s.sha256,'暂存固件发生变化，请重新上传')
            checked(s.path,s.keep_config~=false)
            check(digest(s.path)==s.sha256,'暂存固件发生变化，请重新上传')
            -- Commit notes only after native flashing succeeds. Bind this
            -- handoff to the inner image, including signed ZIP normalization.
            local handoff='/tmp/39wrt-upgrade-notes.json'
            fs.unlink(handoff);fs.unlink(handoff..'.new')
            if s.notes and next(s.notes) then
                local f=check(n.open(handoff..'.new','w','600'),'更新日志保存失败')
                local written=f:writeall(json.stringify({version=1,target=s.target,firmware_sha256=s.firmware_sha256,notes=s.notes})) and f:sync();f:close()
                check(written and fs.rename(handoff..'.new',handoff),'更新日志保存失败')
            end
            run(10,root..'/traffic.log',1048576,'/etc/init.d/39wrt-fwa-traffic','stop')
            dofile('/usr/share/39wrt-fwa-webui/system-clock.lua').persist(true)
            s.phase='upgrading';s.started=now();save(s)
            n.nanosleep(2,0) -- Let the response reach the browser before network shutdown.
            local args={'/sbin/sysupgrade'};if s.keep_config==false then args[#args+1]='-n' end;args[#args+1]=s.path
            check(run(600,root..'/check.log',1048576,unpack(args)),'系统升级未能启动，请重试')
        end
    end)
    maintenance.finish('upgrade',s.id)
    if not ok then
        if action=='start' then run(10,root..'/traffic.log',1048576,'/etc/init.d/39wrt-fwa-traffic','start') end
        fs.unlink('/tmp/39wrt-upgrade-notes.json');fs.unlink('/tmp/39wrt-upgrade-notes.json.new')
        s.phase='error';s.error=type(err)=='table' and err.message or '升级处理失败，请重新上传';s.worker=nil;s.updated=now();save(s)
    end
end
if arg and (arg[1]=='validate' or arg[1]=='start') then M.worker(arg[1],arg[2]) end
return M
