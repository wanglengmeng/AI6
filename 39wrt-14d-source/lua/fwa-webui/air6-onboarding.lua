-- Air6 factory identity, password setup and optional modem activation.
local fs,json=require('nixio.fs'),require('luci.jsonc')
local activation=dofile('/usr/share/39wrt-fwa-webui/air6-activation.lua')
local M={button_auth_location='front'}
local function read(path)
    local st=fs.lstat(path)
    if not st or st.type~='reg' or st.size>16384 then return '' end
    return fs.readfile(path) or ''
end
function M.air6() return read('/tmp/sysinfo/board_name'):match('^softbank,air6%-a775%s*$')~=nil end
function M.preserved()
    if not M.air6() then return nil end
    local ok,factory=pcall(dofile,'/usr/share/39wrt-fwa-deviceinfo/air6-factory.lua')
    return ok and factory.identity() or nil
end
function M.receipt()
    if not M.air6() then return nil end
    local s=json.parse(read('/etc/39wrt-auth/air6.json'))
    if type(s)~='table' or (s.version~=1 and s.version~=2) then s={version=2} end
    -- Credential completion is independently checked against the live shadow.
    s.version=2
    local v=M.preserved()
    s.sn=v and v.sn or nil;s.mac=v and v.mac or nil
    return s
end
function M.password_complete(credential)
    local s=json.parse(read('/etc/39wrt-auth/state.json'))
    return type(s)=='table' and s.version==1 and s.completed==true and s.credential==credential
end
function M.phase(credential)
    if not M.air6() then return nil end
    local receipt=M.receipt()
    if M.password_complete(credential) then
        -- An initialized administrator can still recover bad factory data.
        -- Modem licensing never closes already-enabled management.
        if receipt.entered==true or receipt.deferred==true or activation.permitted() then return 'complete' end
        return 'activation'
    end
    if not M.preserved() or fs.access('/var/run/39wrt-air6-factory/error') then return 'factory' end
    return 'password'
end
return M
