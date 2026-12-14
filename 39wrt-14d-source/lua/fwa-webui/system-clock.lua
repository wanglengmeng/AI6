-- SPDX-License-Identifier: MIT
-- A restored lower bound is useful for boot/logging, but is never evidence of
-- a fresh time synchronisation. Only the current-boot anchor grants that trust.
local n,fs,json=require('nixio'),require('nixio.fs'),require('luci.jsonc')
local M={}
local directory='/etc/39wrt-clock'
local checkpoint=directory..'/checkpoint.json'
local anchor='/var/run/39wrt-fwa-clock.json'
local function read(path)
    local f=io.open(path,'r');if not f then return nil end
    local text=f:read(2049);f:close()
    return text and #text<=2048 and json.parse(text) or nil
end
local function epoch(v) return type(v)=='number' and v%1==0 and v>=1577836800 and v<4102444800 end
local function mono() return tonumber((fs.readfile('/proc/uptime') or ''):match('^[%d.]+')) or 0 end
local function boot() return (fs.readfile('/proc/sys/kernel/random/boot_id') or ''):match('^(%S+)') end
local function atomic(path,value,durable)
    local tmp=path..'.'..n.getpid();fs.unlink(tmp)
    local f=n.open(tmp,'w','600');if not f then return false end
    local data=json.stringify(value);local ok=f:writeall(data)==#data
    if durable then ok=f:sync() and ok end
    f:close()
    if not ok or not fs.rename(tmp,path) then fs.unlink(tmp);return false end
    if durable then
        local fd=n.open(directory,'r');ok=fd and fd:sync();if fd then fd:close() end
    end
    return ok==true
end
local function run(...)
    local args={...};local pid=n.fork();if not pid then return false end
    if pid==0 then
        local out=n.open('/dev/null','r+');if out then n.dup(out,n.stdout);n.dup(out,n.stderr);out:close() end
        n.exec(unpack(args));os.exit(127)
    end
    local _,why,rc=n.waitpid(pid);return why=='exited' and rc==0
end
function M.status()
    local a=read(anchor);local w=os.time();local t=mono()
    local trusted=type(a)=='table' and a.boot==boot() and epoch(a.wall) and type(a.mono)=='number'
        and t>=a.mono and math.abs(w-a.wall-(t-a.mono))<5
    return {trusted=trusted==true,epoch=w,source=trusted and a.source or 'restored'}
end
function M.restore()
    local c=read(checkpoint)
    if type(c)~='table' or c.version~=1 or not epoch(c.epoch) then return false end
    if os.time()<c.epoch then return run('/bin/date','-s','@'..string.format('%.0f',c.epoch)) end
    return true
end
function M.persist(force)
    if not M.status().trusted then return false end
    local w=os.time();local c=read(checkpoint)
    if not force and type(c)=='table' and epoch(c.epoch) and w>=c.epoch and w-c.epoch<300 then return true end
    local st=fs.lstat(directory)
    if st and (st.type~='dir' or st.uid~=0) then return false end
    if not st and not fs.mkdir(directory,'700') then return false end
    fs.chmod(directory,'700')
    if not atomic(checkpoint,{version=1,epoch=w},true) then return false end
    -- RTC support varies. A missing or unwritable RTC must not discard the
    -- durable checkpoint or suppress the software accounting trust anchor.
    if fs.access('/dev/rtc0') and fs.access('/sbin/hwclock') then run('/sbin/hwclock','-w','-u','-f','/dev/rtc0') end
    return true
end
function M.synchronised(source)
    if source~='ntp' and source~='nitz' and source~='administrator' then return false end
    if not epoch(os.time()) or not boot() then return false end
    if not atomic(anchor,{boot=boot(),wall=os.time(),mono=mono(),source=source},false) then return false end
    return M.persist(false)
end
if arg and arg[0] and arg[0]:match('system%-clock%.lua$') then
    if arg[1]=='daemon' then while true do M.persist(false);n.nanosleep(60,0) end
    elseif arg[1]=='restore' then M.restore()
    elseif arg[1]=='ntp' then M.synchronised('ntp')
    elseif arg[1]=='save' then M.persist(true) end
end
return M
