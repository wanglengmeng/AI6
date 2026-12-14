-- LG6151M setup depends only on factory credentials and the administrator.
-- No activation code, modem identity, SIM or radio state is consulted.
local fs,json=require('nixio.fs'),require('luci.jsonc')
local factory=dofile('/usr/share/39wrt-fwa-deviceinfo/lg6151m-factory.lua')
local M={button_auth_location='rear'}
local function read(path)
    local st=fs.lstat(path)
    if not st or st.type~='reg' or st.size>16384 then return '' end
    return fs.readfile(path) or ''
end
function M.air6() return false end
function M.factory_board() return factory.lg6151m() end
function M.receipt_path() return '/etc/39wrt-auth/lg6151m.json' end
function M.factory_marker_path() return '/etc/39wrt-auth/lg6151m-factory.json' end
function M.preserved() return factory.identity() end
function M.receipt()
    local s=json.parse(read(M.receipt_path()))
    if type(s)~='table' or s.version~=1 then s={version=1} end
    local v=M.preserved();s.sn=v and v.sn or nil;s.mac=v and v.mac or nil
    return s
end
function M.password_complete(credential)
    local s=json.parse(read('/etc/39wrt-auth/state.json'))
    return type(s)=='table' and s.version==1 and s.completed==true and s.credential==credential
end
function M.phase(credential)
    if M.password_complete(credential) then return 'complete' end
    if not M.preserved() or not factory.calibration() or fs.access(factory.runtime..'/error') then return 'factory' end
    return 'password'
end
return M
