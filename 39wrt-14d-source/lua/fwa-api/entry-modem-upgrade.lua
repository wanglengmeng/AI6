#!/usr/bin/lua
local auth=dofile('/usr/share/39wrt-fwa-webui/auth.lua')
local modem=dofile('/usr/share/39wrt-fwa-webui/modem-upgrade.lua')
local id
local ok,result=pcall(function()
    auth.init();auth.same_origin();auth.require_session(true)
    if os.getenv('CONTENT_TYPE')=='application/octet-stream' then return modem.upload() end
    local req=auth.request();id=req.id;return modem.request(req)
end)
modem.close();auth.respond(ok,result,id)
