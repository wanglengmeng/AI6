-- SPDX-License-Identifier: MIT
-- Air6 authenticated two-file staging; native worker owns all partition policy.
local n,fs,json=require('nixio'),require('nixio.fs'),require('luci.jsonc')
local maintenance=dofile('/usr/share/39wrt-fwa-webui/maintenance-lock.lua')
local M,lock={},nil
local root='/tmp/39wrt-fwa-modem-upgrade'
local statefile=root..'/state.json'
local native='/usr/libexec/39wrt-fwa-modem-native'
local health=dofile('/usr/share/39wrt-fwa-webui/modem-upgrade-health.lua')
local pending='/data/39wrt-modem-upgrade/pending'
local kinds={'md1img','md1dsp'}
local limits={md1img=80*1048576,md1dsp=10*1048576}
local chunk=1048576
local errors={
    invalid_image='基带文件格式无效',unreadable_file='无法读取基带文件',invalid_size='基带文件大小无效',
    read_failed='基带文件读取失败',unsigned_image='该基带文件尚未签名，请使用适配本机的 SDK 签名文件',
    untrusted_signature='基带签名不受当前固件信任',invalid_signature='基带签名校验失败',
    image_hash_mismatch='基带文件内容与签名不一致',wrong_platform='基带文件与 Air6 不兼容',
    trailing_data='基带文件包含无法识别的附加数据',unregistered_pair='这组基带文件尚未通过配套验证，请使用已登记的配套文件',
    wrong_board='此设备不支持独立基带升级',partition_layout='设备分区布局与 Air6 不匹配',
    slot_state='当前启动状态尚未稳定，请重启后重试',slot_changed='启动分区状态已改变，请重新校验',
    slots_differ='设备的启动组件不一致，暂时无法安全更新基带，请先修复系统副本',
    backup_space='持久存储空间不足或不可用，无法备份当前系统和基带',backup_failed='系统和基带备份失败，尚未切换启动分区',
    write_readback_failed='基带写入或读回校验失败，已保留原启动分区',staged_image_changed='暂存基带文件已改变，请重新上传',
    journal_failed='无法保存基带升级记录',switch_failed='启动切换失败，已恢复原启动设置',
    switch_recovery_required='启动设置写入异常，请保留设备供电并联系维护人员',
    switch_record_failed='基带已写入，但完成记录未能保存，请重启后检查',busy='系统维护正在进行，请稍后重试',
    filesystems_active='系统尚未安全停止，已取消本次基带更新',rootfs_format='当前系统镜像格式无法安全识别',
    source_changed='系统状态在准备过程中发生变化，更新已停止，请检查恢复记录',context_readback_failed='系统和设置复制校验失败，已保留原启动副本',
    staging_persist_failed='无法保存待更新基带文件',handoff_failed='无法进入安全更新环境',
    invalid_job='基带升级任务已失效',persistent_storage='持久存储尚未就绪，暂时无法执行系统维护',
    boot_guard_unavailable='当前系统缺少基带启动保护，请先升级完整系统',
    pending_transaction='基带更新尚待启动确认，请先完成恢复或重启后的校验',health_unconfirmed='基带尚未通过启动确认',
}
local function fail(message) error({code=-32000,message=message},0) end
local function check(ok,message) if not ok then fail(message) end;return ok end
local function now() return tonumber((fs.readfile('/proc/uptime') or ''):match('^[%d.]+')) or 0 end
local function air6() check((fs.readfile('/tmp/sysinfo/board_name') or ''):match('^softbank,air6%-a775%s*$'),'此设备不支持独立基带升级') end
local function read() return json.parse(fs.readfile(statefile) or '') or {phase='idle'} end
local function save(s)
    local f=check(n.open(statefile..'.new','w','600'),'无法保存基带升级状态')
    local ok=f:writeall(json.stringify(s));f:close()
    check(ok and fs.rename(statefile..'.new',statefile),'无法保存基带升级状态')
end
local function acquire(wait)
    air6();local st=fs.lstat(root)
    check(not st or st.type=='dir' and st.uid==0,'基带暂存区不可用')
    if not st then check(fs.mkdir(root,'700'),'无法创建基带暂存区') end
    fs.chmod(root,'700');lock=check(n.open(root..'/lock','w','600'),'基带暂存区不可用')
    for _=1,wait and 50 or 1 do if lock:lock('tlock') then return end;n.nanosleep(0,20000000) end
    M.close();fail('另一个基带操作正在进行，请稍后重试')
end
function M.close() if lock then lock:close();lock=nil end end
local function native_busy()
    local f=n.open('/var/run/39wrt-modem-native.lock','w','600');if not f then return true end
    local ok=f:lock('tlock');f:close();return not ok
end
local function handoff_pending()
    local v=json.parse(fs.readfile('/var/run/39wrt-fwa-maintenance.json') or '')
    return type(v)=='table' and v.kind=='modem-upgrade' and not v.claimed and now()-(v.at or 0)<15
end
local function busy(s) return s.phase=='validating' or s.phase=='starting' or s.phase=='upgrading' or s.phase=='reboot_required' or s.phase=='recovery_required' end
local function remove()
    for _,file in ipairs({'md1img.bin','md1dsp.bin','state.json','result.json','native.log'}) do fs.unlink(root..'/'..file) end
end
local function available()
    local st=fs.statvfs(root);local mem=fs.readfile('/proc/meminfo') or ''
    local ram=(tonumber(mem:match('MemAvailable:%s+(%d+)')) or 0)*1024
    local swap=(tonumber(mem:match('SwapFree:%s+(%d+)')) or 0)*1024
    local disk=st and st.bavail*(st.frsize or st.bsize) or 0
    return math.max(0,math.min(disk,ram+swap)-64*1048576)
end
local function public(s)
    local value={phase=s.phase=='idle' and fs.lstat(pending) and 'verifying_boot' or s.phase,id=s.id,files=s.files,error=s.error,error_code=s.error_code,partition=s.partition,
        source_slot=s.source_slot,target_slot=s.target_slot,reboot_needed=s.reboot_needed,pair_registered=s.pair_registered,boot_components_equal=s.boot_components_equal,context_copy=s.context_copy,
        chunk_size=chunk,limits=limits,max_total=available(),boot_token=dofile('/usr/share/39wrt-fwa-webui/sha256.lua')(fs.readfile('/proc/sys/kernel/random/boot_id') or '')}
    return value
end
local function random()
    local f=check(n.open('/dev/urandom','r'),'无法创建基带升级任务');local b=f:read(32);f:close()
    return n.bin.hexlify(check(b and #b==32 and b,'无法创建基带升级任务'))
end
local function known(s,p) check(type(p.id)=='string' and p.id==s.id,'基带升级任务已改变，请重新上传') end
local function run(action,id,hash1,hash2)
    local output=root..'/result.json';fs.unlink(output)
    local pid=check(n.fork(),'无法启动基带校验工具')
    if pid==0 then
        n.setsid();local out=n.open(output,'w','600');n.dup(out,n.stdout);out:close()
        local err=n.open(root..'/native.log','w','600');n.dup(err,n.stderr);err:close()
        if action=='prepare' then n.exec(native,action,id,hash1,hash2)
        elseif action=='finalize' then n.exec(native,action,id,hash1)
        elseif id then n.exec(native,action,id) else n.exec(native,action) end;os.exit(127)
    end
    local deadline=now()+(action=='status' and 120 or 900)
    while true do
        local p,why,rc=n.waitpid(pid,'nohang')
        if p and p>0 then
            local value=json.parse(fs.readfile(output) or '')
            if why=='exited' and rc==0 and type(value)=='table' and not value.error then return value end
            return nil,type(value)=='table' and value or {error='native_failed'}
        end
        if now()>deadline or (fs.stat(output,'size') or 0)>16384 or (fs.stat(root..'/native.log','size') or 0)>65536 then
            n.kill(-pid,9);n.waitpid(pid);return nil,{error='native_interrupted'}
        end
        n.nanosleep(0,50000000)
    end
end
local function observe_history()
    local h,cause=run('status');if not h then return nil,cause end
    h=health.check(h)
    if h.pending and h.phase=='verified' then
        local finished,finish_error=run('finalize',h.id,h.running_version)
        if finished and finished.boot_finalized and not finished.pending then
            h.pending=false;h.boot_finalized=true
        elseif finish_error and (finish_error.error=='busy' or finish_error.error=='invalid_job' and not fs.lstat(pending)) then
            -- The boot worker may be checking/finalizing the same transaction.
            -- Keep polling its durable result instead of inventing a failure.
            h.phase='waiting_modem'
        else h.phase='recovery_required' end
    elseif h.pending and (h.phase=='interrupted' or h.phase=='rolled_back') then
        local finished,resolve_error=run('resolve',h.id)
        if finished and not finished.pending then h.pending=false
        elseif not (resolve_error and (resolve_error.error=='busy' or resolve_error.error=='invalid_job' and not fs.lstat(pending))) then
            h.phase='recovery_required'
        end
    end
    return h
end
local function launch(s,action)
    maintenance.reserve('modem-upgrade',s.id)
    s.updated=now();save(s)
    local pid=check(n.fork(),'无法启动基带升级任务')
    if pid==0 then
        n.setsid();M.close();local d=n.open('/dev/null','r+');n.dup(d,n.stdin);n.dup(d,n.stdout);n.dup(d,n.stderr);d:close()
        n.exec('/usr/bin/lua','/usr/share/39wrt-fwa-webui/modem-upgrade.lua',action,s.id);os.exit(127)
    end
    s.worker=pid;save(s)
end
function M.request(req)
    acquire();local s=read();local p=req.params or {};local action=req.method
    if busy(s) and s.worker and now()-(s.updated or 0)>3 and not n.kill(s.worker,0) and not native_busy() and not handoff_pending() then
        local h=fs.lstat(pending) and observe_history()
        if h and h.phase=='reboot_required' then
            s.phase='reboot_required';s.reboot_needed=true
        elseif fs.lstat(pending) then
            s.phase='recovery_required';s.error='基带更新尚待启动确认，请先完成恢复或重启后的校验'
        else s.phase='error';s.error='基带升级任务中断，请重新校验后重试' end
        s.worker=nil;save(s)
    end
    if action=='modem.status' then
        local value=public(s)
        if (s.phase=='idle' or s.phase=='error' or s.phase=='recovery_required') and (fs.lstat(pending) or fs.access('/data/39wrt-modem-upgrade/last-job')) and not native_busy() then
            local history,cause=observe_history();value.last_result=history
            if value.phase=='verifying_boot' then
                if history and history.pending and (history.phase=='recovery_required' or history.phase=='version_mismatch') then
                    value.phase='recovery_required';value.error='基带更新尚待启动确认，请先完成恢复或重启后的校验'
                elseif not history and cause and cause.error~='busy' then
                    value.phase='recovery_required';value.error=errors[cause.error] or '基带处理失败，请检查升级记录后重试'
                end
            end
            if s.phase=='idle' and value.last_result and not value.last_result.pending then value.phase='idle' end
            if s.phase=='recovery_required' and value.last_result and value.last_result.pending==false and value.last_result.phase~='recovery_required' then
                local history=value.last_result
                s.phase=s.files and 'error' or 'idle';s.error=s.files and '基带升级任务中断，请重新校验后重试' or nil;s.worker=nil;save(s)
                value=public(s);value.last_result=history
            end
        end
        return value
    end
    if action=='modem.reboot' then
        known(s,p);check(not native_busy(),'设备正在处理基带文件，请稍候')
        local h=run('status');check(h and h.id==s.id and h.phase=='reboot_required' and h.pending,'基带升级任务已失效')
        local child=check(n.fork(),'无法启动重启')
        if child==0 then n.setsid();M.close();local f=n.open('/dev/null','r+');n.dup(f,n.stdin);n.dup(f,n.stdout);n.dup(f,n.stderr);f:close();n.nanosleep(2,0);n.exec('/sbin/reboot');os.exit(127) end
        s.reboot_needed=false;save(s);return public(s)
    end
    if action=='modem.start' and (s.phase=='starting' or s.phase=='upgrading' or s.phase=='reboot_required') then known(s,p);return public(s) end
    check(not native_busy() and not fs.lstat(pending),'基带更新尚待启动确认，请先完成恢复或重启后的校验')
    if action=='modem.begin' then
        check(not busy(s),'设备正在处理基带文件，请稍候')
        check(s.phase=='idle' or s.phase=='error','已有暂存基带，请先移除')
        local files,total={},0
        for _,kind in ipairs(kinds) do
            local file=p[kind]
            if file~=nil then
            check(type(file)=='table' and type(file.name)=='string' and #file.name>0 and #file.name<=240 and not file.name:find('[%z\1-\31\127/\\]'),'基带文件名无效')
            check(type(file.size)=='number' and file.size%1==0 and file.size>=1024 and file.size<=limits[kind],'基带文件大小无效')
            files[kind]={name=file.name,size=file.size,received=0};total=total+file.size
            end
        end
        check(total>0,'请选择至少一个基带文件')
        local required=total
        for _,kind in ipairs(kinds) do if not files[kind] then required=required+limits[kind] end end
        remove();check(required<=available(),'基带暂存空间不足')
        for kind in pairs(files) do local f=check(n.open(root..'/'..kind..'.bin','w','600'),'无法暂存基带文件');f:close() end
        s={phase='uploading',id=random(),files=files,updated=now()};save(s);return public(s)
    end
    known(s,p)
    if action=='modem.remove' then check(not busy(s),'设备正在处理基带文件，请稍候');remove();return public({phase='idle'}) end
    if action=='modem.validate' then
        check(s.phase=='uploading','基带文件尚未上传完整')
        for _,file in pairs(s.files) do check(file.received==file.size,'基带文件尚未上传完整') end
        s.phase='validating';launch(s,'validate');return public(s)
    end
    if action=='modem.start' then
        check(p.confirm==true,'请确认立即升级基带')
        if s.phase=='starting' or s.phase=='upgrading' or s.phase=='reboot_required' then return public(s) end
        check(s.phase=='ready','基带文件尚未通过校验');s.phase='starting';launch(s,'start');return public(s)
    end
    fail('未知基带升级操作')
end
function M.upload()
    acquire();local s=read()
    check(not native_busy() and not fs.lstat(pending),'基带更新尚待启动确认，请先完成恢复或重启后的校验')
    local id,kind,offset=(os.getenv('QUERY_STRING') or ''):match('^id=(%x+)&kind=(md1[%a]+)&offset=(%d+)$')
    offset=tonumber(offset);known(s,{id=id});check(limits[kind] and s.files and s.files[kind],'基带文件类型无效')
    local file=s.files[kind]
    check(s.phase=='uploading' and offset==file.received,'基带上传进度已改变，请重新上传')
    local length=tonumber(os.getenv('CONTENT_LENGTH'))
    check(os.getenv('REQUEST_METHOD')=='POST' and length and length%1==0 and length>0 and length<=chunk and offset+length<=file.size,'基带上传数据无效')
    local body=io.read(length);check(body and #body==length,'基带上传中断，请重新上传')
    local path=root..'/'..kind..'.bin';local st=fs.lstat(path);check(st and st.type=='reg' and st.size==offset,'暂存基带文件不完整')
    local f=check(n.open(path,'a','600'),'无法暂存基带文件');local ok=f:writeall(body);f:close()
    if not ok then s.phase='error';s.error='基带暂存空间不足';save(s);fail(s.error) end
    file.received=offset+length;s.updated=now();save(s);return public(s)
end
function M.worker(action,id)
    n.nanosleep(0,200000000);local s
    local ok,err=pcall(function()
        maintenance.claim('modem-upgrade',id);acquire(true);s=read();known(s,{id=id})
        check((action=='validate' and s.phase=='validating') or (action=='start' and s.phase=='starting'),'基带升级任务已失效')
        if action=='start' then s.phase='upgrading';s.updated=now();save(s) end
        M.close()
        -- Re-reserve while still owning the claim, then release. The 15-second
        -- unclaimed lease covers the handoff until native takes the same lock.
        maintenance.reserve('modem-upgrade',id)
        local result,cause=run(action=='start' and 'prepare' or 'inspect',id,
            s.files.md1img and s.files.md1img.sha256,s.files.md1dsp and s.files.md1dsp.sha256)
        acquire(true)
        if not result then
            s.error_code=cause.error;s.partition=cause.partition
            local h=fs.lstat(pending) and run('status')
            if h and h.phase=='reboot_required' then
                result={md1img=s.files.md1img,md1dsp=s.files.md1dsp,source_slot=h.source_slot,target_slot=h.target_slot,pair_registered=true,boot_components_equal=true,context_copy=true}
            else
                if fs.lstat(pending) then s.phase='recovery_required' end
                fail(errors[cause.error] or '基带处理失败，请检查升级记录后重试')
            end
        end
        for _,kind in ipairs(kinds) do
            local details=result[kind];check(type(details)=='table' and (not s.files[kind] or details.size==s.files[kind].size),'暂存基带文件已改变，请重新上传')
            details.retained=not s.files[kind] or s.files[kind].retained
            details.name=s.files[kind] and s.files[kind].name or '保留当前文件';details.received=details.size;s.files[kind]=details
        end
        s.source_slot=result.source_slot;s.target_slot=result.target_slot;s.pair_registered=result.pair_registered;s.boot_components_equal=result.boot_components_equal;s.context_copy=result.context_copy
        s.phase=action=='start' and 'upgrading' or 'ready';s.updated=now();save(s);M.close()
        if action=='start' then
            dofile('/usr/share/39wrt-fwa-webui/system-clock.lua').persist(true)
            local child=n.fork();check(child,'无法进入安全更新环境')
            if child==0 then n.exec('/usr/libexec/39wrt-fwa-modem-handoff');os.exit(127) end
            local _,why,rc=n.waitpid(child)
            -- procd normally replaces itself and terminates this worker. An
            -- explicit ubus rejection is safe to resolve before shutdown; an
            -- ambiguous disconnect remains protected by the durable journal.
            if why=='exited' and ({[1]=true,[2]=true,[3]=true,[4]=true,[5]=true,[6]=true,[8]=true,[9]=true,[11]=true,[12]=true,[13]=true,[127]=true})[rc] then
                run('resolve',id);fail('无法进入安全更新环境')
            end
            -- Retain the worker identity through handoff so status cannot
            -- mistake a prepared transaction for a dead worker before PID 1
            -- stops the web service. No mutation takes place in this process.
            for _=1,120 do n.nanosleep(1,0) end
        end
    end)
    if not ok and s then
        if not lock then pcall(acquire,true) end
        if s.phase~='reboot_required' and s.phase~='recovery_required' then s.phase='error' end
        s.error=type(err)=='table' and err.message or '基带处理失败，请检查升级记录后重试';s.worker=nil;s.updated=now();pcall(save,s)
    end
    M.close();maintenance.finish('modem-upgrade',id)
end
if arg and (arg[1]=='validate' or arg[1]=='start') then M.worker(arg[1],arg[2]) end
return M
