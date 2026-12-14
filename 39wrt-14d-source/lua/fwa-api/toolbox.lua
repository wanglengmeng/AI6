#!/usr/bin/lua
local auth=dofile('/usr/share/39wrt-fwa-webui/auth.lua')
local toolbox=dofile('/usr/share/39wrt-fwa-webui/toolbox.lua')
local id
local ok,result,raw=pcall(function()
 auth.init();auth.same_origin();auth.require_session(true)
 local request,body=auth.request(true);id=request.id;return toolbox.request(request,body)
end)
toolbox.close();auth.close();auth.respond(ok,result,id,raw)
