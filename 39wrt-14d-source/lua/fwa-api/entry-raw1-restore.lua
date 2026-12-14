#!/usr/bin/lua
local auth=dofile('/usr/share/39wrt-fwa-webui/auth.lua')
local restore=dofile('/usr/share/39wrt-air6-raw1-restore/restore.lua')
local id
local ok,result=pcall(function()
    auth.same_origin()
    local content=((os.getenv('CONTENT_TYPE') or ''):match('^%s*([^;]+)') or ''):lower():gsub('%s+$','')
    local prepared
    if os.getenv('REQUEST_METHOD')=='POST' and content=='application/octet-stream' then
        prepared=restore.read_upload(auth,tonumber(os.getenv('CONTENT_LENGTH')))
    end
    -- A focus/status request can arrive as the native file picker closes.
    -- Retry only lock contention, retaining serialization with authentication.
    for attempt=1,51 do
        local locked,err=pcall(auth.acquire)
        if locked then break end
        auth.close()
        if type(err)~='table' or err.code~=-32010 or attempt==51 then error(err,0) end
        require('nixio').nanosleep(0,50000000)
    end
    if prepared then return restore.upload(auth,prepared) end
    local req=auth.request();id=req.id
    if req.method=='restore.commit' then return restore.commit(auth,req.params) end
    error({code=-32601,message='未知恢复操作',status=400},0)
end)
restore.close();auth.close();auth.respond(ok,result,id)
