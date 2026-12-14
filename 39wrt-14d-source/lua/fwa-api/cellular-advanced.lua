#!/usr/bin/lua
local auth=dofile('/usr/share/39wrt-fwa-webui/auth.lua')
local api=dofile('/usr/share/39wrt-fwa-webui/cellular-advanced.lua')
local id
local ok,result=pcall(function()
 auth.init();auth.same_origin();auth.require_session(true)
 local req=auth.request();id=req.id;return api.request(req)
end)
api.close();auth.close();auth.respond(ok,result,id)
