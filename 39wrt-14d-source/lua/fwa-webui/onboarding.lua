-- Select setup policy by exact board; keep Air6 activation isolated.
local f=io.open('/tmp/sysinfo/board_name','r')
local board=f and f:read('*l');if f then f:close() end
if board=='fiberhome,lg6151m' then
    return dofile('/usr/share/39wrt-fwa-webui/lg6151m-onboarding.lua')
end
local M=dofile('/usr/share/39wrt-fwa-webui/air6-onboarding.lua')
M.factory_board=M.air6
function M.receipt_path() return '/etc/39wrt-auth/air6.json' end
function M.factory_marker_path() return '/etc/39wrt-auth/air6-factory.json' end
return M
