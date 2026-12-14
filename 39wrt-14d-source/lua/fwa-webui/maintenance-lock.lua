-- SPDX-License-Identifier: MIT
-- Reserve before detaching; hold the OS lock for the entire destructive job.
local n,fs,json=require('nixio'),require('nixio.fs'),require('luci.jsonc')
local M={};local fd
local path='/var/run/39wrt-fwa-maintenance.json'
local function now() return tonumber((fs.readfile('/proc/uptime') or ''):match('^[%d.]+')) or 0 end
local function acquire()
    if fd then return end
    fd=n.open('/var/run/39wrt-fwa-maintenance.lock','w','600')
    if not fd or not fd:lock('tlock') then
        if fd then fd:close();fd=nil end
        error({code=-32000,message='系统维护正在进行，请稍后重试'},0)
    end
end
function M.close() if fd then fd:close();fd=nil end end
local function read() return json.parse(fs.readfile(path) or '') or {} end
local function modem_pending()
    if not (fs.readfile('/tmp/sysinfo/board_name') or ''):match('^softbank,air6%-a775%s*$') then return end
    -- A missing /data mount can conceal a pending transaction. Never interpret
    -- this as "no pending upgrade". Other boards retain their existing policy.
    local mounted=false
    for line in (fs.readfile('/proc/mounts') or ''):gmatch('[^\n]+') do
        local _,target,kind,options=line:match('^(%S+)%s+(%S+)%s+(%S+)%s+(%S+)')
        if target=='/data' and kind=='ext4' and (','..options..','):find(',rw,',1,true) then mounted=true end
    end
    if not mounted then M.close();error({code=-32000,message='持久存储尚未就绪，暂时无法执行系统维护'},0) end
    -- Existence alone blocks new maintenance, including malformed or truncated
    -- markers. Only the native transaction resolver removes this marker.
    local unresolved=fs.lstat('/data/39wrt-modem-upgrade/pending')
    if not unresolved and fs.lstat('/data/39wrt-modem-upgrade/last-job') then
        -- Also recognize a missing pending marker next to an unfinished or
        -- corrupt journal. Only native exit 10 proves a terminal transaction.
        local child=n.fork()
        if child==0 then
            local output=n.open('/dev/null','w');if output then n.dup(output,n.stdout);n.dup(output,n.stderr);output:close() end
            n.exec('/usr/libexec/39wrt-fwa-modem-native','pending-check');os.exit(127)
        end
        local pid,why,rc
        if child then pid,why,rc=n.waitpid(child) end
        unresolved=not child or not pid or why~='exited' or rc~=10
    end
    if unresolved then
        M.close();error({code=-32000,message='基带更新尚待启动确认，请先完成恢复或重启后的校验'},0)
    end
end
function M.reserve(kind,id)
    acquire();modem_pending();local s=read()
    -- A claimed worker always holds the OS lock. Only an unclaimed reservation
    -- needs a short lease, so a crashed CGI cannot wedge future maintenance.
    if s.id and not s.claimed and now()-(s.at or 0)<15 then
        M.close();error({code=-32000,message='系统维护正在进行，请稍后重试'},0)
    end
    local f=n.open(path..'.new','w','600')
    local ok=f and f:writeall(json.stringify({kind=kind,id=id,at=now()}))
    if f then f:close() end
    if not ok or not fs.rename(path..'.new',path) then M.close();error({code=-32000,message='无法保存维护状态'},0) end
    M.close()
end
function M.claim(kind,id)
    acquire();modem_pending();local s=read()
    if s.id~=id or s.kind~=kind or s.claimed then M.close();error({code=-32000,message='维护任务已失效，请重试'},0) end
    s.claimed=true
    fs.writefile(path,json.stringify(s))
end
function M.finish(kind,id)
    if fd then
        local s=read();if s.id==id and s.kind==kind then fs.unlink(path) end
        M.close()
    end
end
return M
