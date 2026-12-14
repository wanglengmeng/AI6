-- SPDX-License-Identifier: MIT
-- A fresh, successful native revision query proves the modem responds after
-- reboot. Network registration is independent (SIM/coverage/operator policy).
local n,fs,json=require('nixio'),require('nixio.fs'),require('luci.jsonc')
local M={}
local function now() return tonumber((fs.readfile('/proc/uptime') or ''):match('^[%d.]+')) or 0 end
function M.check(history)
    if history.phase~='booted' then return history end
    history.phase='waiting_modem';history.modem_ready=false
    local socket=n.socket('unix','stream');if not socket then return history end
    local ok,version=pcall(function()
        socket:setblocking(false)
        if not socket:connect('/var/run/quectel-rg620-singal/rpc.sock') then return end
        local request='{"jsonrpc":"2.0","id":"modem-upgrade-health","method":"telemetry.get","params":{"topics":["cellular.device.baseband"]}}\n'
        if socket:send(request)~=#request then return end
        local deadline,data=now()+.7,''
        for _=1,64 do
            local remain=math.floor((deadline-now())*1000);if remain<=0 then return end
            local ready=n.poll({{fd=socket,events=n.poll_flags('in')}},remain);if not ready or ready<1 then return end
            local chunk=socket:recv(16385-#data);if not chunk or chunk=='' then return end
            data=data..chunk;if #data>16384 then return end
            local line=data:match('^([^\n]*)\n')
            if line then
                local r=json.parse(line)
                local topics=type(r)=='table' and r.id=='modem-upgrade-health' and type(r.result)=='table' and r.result.topics
                local topic=type(topics)=='table' and topics['cellular.device.baseband']
                if type(topic)~='table' or (topic.status~='ok' and topic.status~='partial') or
                    type(topic.expires_in_ms)~='number' or topic.expires_in_ms<=0 then return end
                local field=type(topic.data)=='table' and topic.data.version
                local value=type(field)=='table' and field.status=='valid' and field.value
                if type(value)=='string' and #value>0 and #value<=256 and not value:find('[%c]') then return value end
                return
            end
        end
    end)
    socket:close()
    if ok and version then
        history.modem_ready=true;history.running_version=version
        history.phase=(history.expected_version=='raw' or version==history.expected_version) and 'verified' or 'version_mismatch'
    end
    return history
end
return M
