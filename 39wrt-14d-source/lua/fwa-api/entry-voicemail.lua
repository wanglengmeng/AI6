#!/usr/bin/lua
local auth=dofile('/usr/share/39wrt-fwa-webui/auth.lua')
local ok,result=pcall(function()
 auth.init()
 local method=os.getenv('REQUEST_METHOD')
 if method~='GET' and method~='HEAD' then error({code=-32600,message='请求无效',status=400},0) end
 local site=os.getenv('HTTP_SEC_FETCH_SITE')
 if site and site~='same-origin' and site~='none' then error({code=-32003,message='需要同源请求',status=403},0) end
 if os.getenv('HTTP_ORIGIN') then auth.same_origin() end
 local session,token=auth.require_session(true)
 local n=require('nixio')
 n.setenv('FWA_SESSION_FILE','/var/run/39wrt-fwa-auth/session-'..token)
 n.setenv('FWA_SESSION_EXPIRES',tostring(math.min(session.expires,session.started+28800)))
 n.exec('/usr/libexec/39wrt-fwa-voicemail-api')
 error({code=-32000,message='服务暂不可用'},0)
end)
if not ok then auth.respond(false,result,nil) end
