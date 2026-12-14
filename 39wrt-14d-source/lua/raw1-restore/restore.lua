-- SPDX-License-Identifier: MIT
-- Optional pre-login recovery. Paths and target come only from this package
-- and the kernel partition name; no request can select a device or command.
local n,fs,json=require('nixio'),require('nixio.fs'),require('luci.jsonc')
local factory=dofile('/usr/share/39wrt-fwa-deviceinfo/air6-factory.lua')
local backup=dofile('/usr/share/39wrt-air6-raw1-restore/backup.lua')
local M={size=2097152}
local runtime='/var/run/39wrt-air6-raw1-restore'
local durable='/etc/39wrt-raw1-restore'
local rawlock
function M.close() if rawlock then rawlock:close();rawlock=nil end end
local function check(ok,message)
    if not ok then error({code=-32040,message=message,status=400},0) end
    return ok
end
local function now() return tonumber((fs.readfile('/proc/uptime') or ''):match('^[%d.]+')) or 0 end
local function directory(path)
    local st=fs.lstat(path)
    check(not st or st.type=='dir' and st.uid==0,'恢复目录不可用')
    if not st then check(fs.mkdir(path,'700'),'无法保存恢复数据') end
    check(fs.chmod(path,'700'),'无法保存恢复数据')
end
local function syncdir(path)
    local f=check(n.open(path,'r'),'无法保存恢复数据');local ok=f:sync();f:close()
    check(ok,'无法保存恢复数据')
end
local function read(path,size)
    local f=check(n.open(path,'r'),'无法读取恢复数据')
    local data=f:readall(size);f:close()
    check(data and #data==size,'无法读取完整分区');return data
end
local function save(path,data)
    local st=fs.lstat(path)
    check(not st or st.type=='reg' and st.uid==0,'恢复目录不可用')
    local tmp=path..'.new-'..n.getpid();fs.unlink(tmp)
    local f=check(n.open(tmp,'w','600'),'无法保存恢复数据')
    local ok=f:writeall(data) and f:sync();f:close()
    local saved=ok and fs.rename(tmp,path)
    if not saved then fs.unlink(tmp) end
    check(saved,'无法保存恢复数据')
    syncdir(path:match('^(.+)/'))
end
local function jread(path)
    local st=fs.lstat(path)
    return st and st.type=='reg' and st.uid==0 and st.size<=4096 and json.parse(fs.readfile(path) or '') or nil
end
local function digest(auth,path)
    local ok,out=auth.command(8,nil,'/bin/busybox','sha256sum',path)
    local value=ok and out:match('^(%x+)%s')
    return check(value and #value==64 and value:lower(),'无法校验恢复数据')
end
local function partition()
    local part=factory.partition()
    check(part and part.size==M.size,'找不到有效的 raw1 分区')
    -- Refuse symlinks, including a replaced node after sysfs discovery.
    local st=fs.lstat(part.device)
    check(st and st.type=='blk','找不到有效的 raw1 分区')
    return part
end
local function decode(data)
    check(#data==M.size,'请选择完整的 2 MiB raw1 分区备份')
    local value=backup.validate(data,factory)
    check(value,'备份不完整或原厂数据副本不一致')
    return value
end
local function locked_root()
    local user=n.getsp('root')
    return user and (user.pwdp=='!' or user.pwdp=='')
end
function M.public(phase)
    if not factory.air6() or phase~='factory' or not locked_root() then return nil end
    local part=factory.partition()
    if not part or part.size~=M.size then return nil end
    if fs.access(runtime..'/rebooting') then return {size=M.size,state='rebooting'} end
    local pending=fs.access(durable..'/pending.json')
    if not pending and factory.read() then return nil end
    return {size=M.size,state='required'}
end
local function eligible(auth)
    check(M.public(auth.onboarding_phase()),'当前设备不需要原厂数据恢复')
    check(not fs.access(runtime..'/rebooting'),'设备正在重新启动')
    return partition()
end
local function random()
    local f=check(n.open('/dev/urandom','r'),'无法创建恢复会话')
    local bytes=f:read(32);f:close();check(bytes and #bytes==32,'无法创建恢复会话')
    return n.bin.hexlify(bytes)
end
local function owner() return os.getenv('REMOTE_ADDR') or '' end
function M.read_upload(auth,length)
    eligible(auth)
    check(length==M.size,'请选择完整的 2 MiB raw1 分区备份')
    local data=io.read(length) or '';local value=decode(data)
    return {data=data,value=value}
end
function M.upload(auth,prepared)
    -- Recheck after the network read, under the shared authentication lock.
    local part=eligible(auth)
    local data,value=prepared.data,prepared.value
    directory(runtime)
    -- One bounded upload per device; a new selection invalidates the old token.
    save(runtime..'/upload.bin',data)
    local token=random()
    local meta={token=token,owner=owner(),expires=now()+600,device=part.device,
        before=digest(auth,part.device),after=digest(auth,runtime..'/upload.bin')}
    save(runtime..'/stage.json',json.stringify(meta))
    return {token=token,sn_suffix=value.sn_customer:sub(-4),mac=value.mac0:upper(),size=M.size,sha256=meta.after}
end
local function stage(params)
    local meta=jread(runtime..'/stage.json')
    check(type(params)=='table' and type(params.token)=='string' and #params.token==64
        and meta and meta.token==params.token and meta.owner==owner()
        and type(meta.expires)=='number' and meta.expires>now(),'备份确认已过期，请重新选择文件')
    return meta
end
local function write_partition(path,data)
    return backup.write(n,path,data)
end
local function reboot(auth)
    local pid=check(n.fork(),'无法重新启动设备，请手动重启')
    if pid==0 then
        n.setsid();auth.close();M.close()
        local null=n.open('/dev/null','r+');n.dup(null,n.stdin);n.dup(null,n.stdout);n.dup(null,n.stderr);null:close()
        n.nanosleep(3,0);n.exec('/sbin/reboot');os.exit(1)
    end
end
function M.commit(auth,params)
    directory(factory.runtime)
    rawlock=check(n.open(factory.runtime..'/lock','w','600'),'无法锁定原厂数据')
    check(rawlock:lock('tlock'),'原厂数据正在处理中，请稍后重试')
    local part=eligible(auth);local meta=stage(params)
    check(part.device==meta.device and digest(auth,part.device)==meta.before,'分区状态已变化，请重新选择备份')
    local data=read(runtime..'/upload.bin',M.size);local value=decode(data)
    check(digest(auth,runtime..'/upload.bin')==meta.after,'备份已变化，请重新选择文件')
    check(params.confirm_sn==value.sn_customer and params.own_backup==true,'请核对并输入本机标签上的 SN')
    directory(durable)
    local space=fs.statvfs(durable)
    local needed=(fs.access(durable..'/before.bin') and 0 or M.size)+2*M.size
    check(space and space.bavail*space.frsize>=needed,'设备存储空间不足，请释放空间后重试')
    -- Keep the first pre-recovery image across failed retries. Never expose
    -- this file, the upload, or any factory passwords through a public URL.
    local before=read(part.device,M.size)
    if not fs.access(durable..'/before.bin') then save(durable..'/before.bin',before) end
    save(durable..'/pending.json',json.stringify({version=1,sha256=meta.after}))
    local success=write_partition(part.device,data)
    if not success then
        -- Best effort rollback is also fully read back. The pending marker
        -- remains on rollback failure, blocking factory consumers after boot.
        if write_partition(part.device,before) then fs.unlink(durable..'/pending.json');syncdir(durable) end
        check(false,'写入校验失败，恢复未完成，请重新上传备份')
    end
    check(digest(auth,part.device)==meta.after,'写入校验失败，恢复未完成，请重新上传备份')
    -- Keep pending until the next boot verifies the complete image with a
    -- fresh kernel cache. Runtime readback alone cannot prove a cold restart.
    save(runtime..'/rebooting','1\n')
    fs.unlink(runtime..'/stage.json');fs.unlink(runtime..'/upload.bin')
    n.syslog('notice','Air6 raw1 recovery verified; restarting for factory initialization')
    M.close()
    reboot(auth)
    return {restored=true,rebooting=true}
end
-- S05 only completes an interrupted verification; never writes a partition.
function M.finish(auth)
    if not factory.air6() or not fs.access(durable..'/pending.json') then return end
    local pending=jread(durable..'/pending.json');local part=partition()
    check(pending and pending.version==1 and digest(auth,part.device)==pending.sha256,'原厂数据恢复尚未完成')
    check(fs.unlink(durable..'/pending.json'),'无法保存恢复数据');syncdir(durable)
end
return M
