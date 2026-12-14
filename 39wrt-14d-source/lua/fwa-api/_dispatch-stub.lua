#!/usr/bin/lua
-- Every network-visible backend enters here before any request data is read.
local auth=dofile('/usr/share/39wrt-fwa-webui/auth.lua')
local allowed={toolbox=true,qos=true,led=true,["cellular-advanced"]=true,system=true,traffic=true,callaudio=true,about=true,overview=true,history=true,cellular=true,device=true,usb=true,terminal=true,auxiliary=true,wifi=true,access=true,messages=true,calls=true,upnp=true,upgrade=true,speedtest=true}
local ok,result=pcall(function()
    auth.init();auth.same_origin();local session,token=auth.require_session(true)
    local n=require('nixio')
    n.setenv('FWA_SESSION_FILE','/var/run/39wrt-fwa-auth/session-'..token)
    n.setenv('FWA_SESSION_EXPIRES',tostring(math.min(session.expires,session.started+28800)))
    local name=(os.getenv('SCRIPT_NAME') or ''):match('^/api/([a-z%-]+)$')
    if not allowed[name] then error({code=-32601,message='未知接口',status=400},0) end
    require('nixio').exec('/usr/libexec/39wrt-fwa-api/'..name)
    error({code=-32000,message='服务暂不可用'},0)
end)
if not ok then auth.respond(false,result,nil) end
