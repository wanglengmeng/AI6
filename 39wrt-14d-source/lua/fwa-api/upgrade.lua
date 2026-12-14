#!/usr/bin/lua
local auth=dofile('/usr/share/39wrt-fwa-webui/auth.lua')
local upgrade=dofile('/usr/share/39wrt-fwa-webui/upgrade.lua')
local id
local ok,result=pcall(function()
    -- Keep authentication here too: direct CGI entry must never bypass it.
    auth.init();auth.same_origin();auth.require_session(true)
    if os.getenv('CONTENT_TYPE')=='application/octet-stream' then return upgrade.upload() end
    local req=auth.request();id=req.id;return upgrade.request(req)
end)
upgrade.close();auth.respond(ok,result,id)
