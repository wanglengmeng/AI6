#!/usr/bin/lua
local auth=dofile('/usr/share/39wrt-fwa-webui/auth.lua')
local system=dofile('/usr/share/39wrt-fwa-webui/maintenance.lua')
local id
local ok,result=pcall(function()
 auth.init();auth.same_origin();auth.require_session(true)
 if os.getenv('CONTENT_TYPE')=='application/octet-stream' then return system.upload() end
 local req=auth.request();id=req.id;return system.request(req)
end)
system.close();auth.close();auth.respond(ok,result,id)
