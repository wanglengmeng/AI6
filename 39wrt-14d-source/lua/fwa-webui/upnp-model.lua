-- SPDX-License-Identifier: MIT
-- UCI-facing validation and firewall parsers, independent of board identity.
local M = {}
local function check(ok, message) if not ok then error(message, 0) end; return ok end
M.flags = {enabled=true, enable_upnp=true, enable_natpmp=true, secure_mode=true,
    igdv1=false, log_output=false, system_uptime=true, use_stun=false, ipv6_disable=false}
M.defaults = {download='', upload='', port='5000', uuid='', serial_number='', model_number='',
    notify_interval='', clean_ruleset_threshold='', clean_ruleset_interval='', presentation_url='',
    upnp_lease_file='', stun_host='', stun_port='', external_iface='', external_iface6='',
    external_zone='', external_ip='', internal_iface='lan'}
local numbers = {download={0,524287}, upload={0,524287}, port={0,65535}, notify_interval={1,86400},
    clean_ruleset_threshold={0,65535}, clean_ruleset_interval={0,86400}, stun_port={1,65535}}
function M.boolean(v, default)
    if v == nil then return default end
    return v == '1' or v == 'yes' or v == 'on' or v == 'true'
end
function M.ipv4(v)
    if type(v) ~= 'string' then return false end
    local a,b,c,d = v:match('^(%d+)%.(%d+)%.(%d+)%.(%d+)$')
    if not a then return false end
    for _, part in ipairs({a,b,c,d}) do if #part > 3 or tonumber(part) > 255 then return false end end
    return true
end
function M.private_ipv4(v)
    if not M.ipv4(v) then return false end
    local a,b=v:match('^(%d+)%.(%d+)'); a,b=tonumber(a),tonumber(b)
    return a==0 or a==10 or a==127 or a==169 and b==254 or a==172 and b>=16 and b<=31 or
        a==192 and b==168 or a==100 and b>=64 and b<=127
end
local function text(v, limit)
    check(type(v) == 'string' and #v <= limit and not v:find('[%z\1-\31\127]'), '设置包含无效字符或内容过长')
    return v
end
function M.lease_path(v)
    -- miniupnpd creates and replaces this file as root. Keep leases in runtime
    -- storage, with an explicit extension, never an arbitrary system file.
    return type(v)=='string' and (v:match('^/var/run/[%w_./%-]+%.leases$') or v:match('^/tmp/[%w_./%-]+%.leases$'))
        and #v <= 120 and not v:find('..',1,true) and not v:find('//',1,true)
end
function M.load(s)
    local out = {}
    for k,v in pairs(M.flags) do out[k] = M.boolean(s[k],v) end
    for k,v in pairs(M.defaults) do
        out[k] = type(s[k])=='table' and table.concat(s[k],' ') or tostring(s[k] or v)
    end
    return out
end
function M.validate(input, rows, current, interfaces, zones)
    check(type(input)=='table' and type(rows)=='table' and #rows<=128, '无效的 UPnP 配置')
    local out, result, ids = {}, {}, {}
    for k in pairs(M.flags) do check(type(input[k])=='boolean','无效的服务开关'); out[k]=input[k] end
    for k in pairs(M.defaults) do out[k]=text(input[k], k=='presentation_url' and 512 or 128) end
    for k,range in pairs(numbers) do
        local v=out[k]
        check(v=='' or v:match('^%d+$') and tonumber(v)>=range[1] and tonumber(v)<=range[2], '数值超出允许范围：'..k)
    end
    check(out.port~='', '请填写服务端口，0 表示自动分配')
    check((out.download=='')==(out.upload==''), '请同时填写上行和下行速率，或同时留空')
    check(out.uuid=='' or out.uuid=='nocli' or out.uuid:match('^%x%x%x%x%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%x%x%x%x%x%x%x%x$'), 'UUID 格式不正确')
    check(out.presentation_url=='' or out.presentation_url:match('^https?://[^%s]+$'), '展示地址须为 HTTP 或 HTTPS 地址')
    local host=out.stun_host
    check(host=='' or host:match('^[%w%.%-]+$') or host:match('^[%x:]+$'), 'STUN 服务器地址不正确')
    check(not out.use_stun or host~='', '请填写 STUN 服务器')
    check(out.external_ip=='' or M.ipv4(out.external_ip), '外部 IPv4 地址不正确')
    for _,k in ipairs({'external_iface','external_iface6'}) do
        check(out[k]=='' or interfaces[out[k]] or current[k]==out[k], '网络接口不存在：'..out[k])
    end
    check(out.external_zone=='' or zones[out.external_zone] or current.external_zone==out.external_zone, '防火墙区域不存在')
    check(out.internal_iface:match('%S'), '至少选择一个内部接口')
    local seen={}
    for iface in out.internal_iface:gmatch('%S+') do
        check(iface:match('^[%w_%-]+$') and not seen[iface] and (interfaces[iface] or current.internal_iface==out.internal_iface), '内部接口不存在或重复')
        seen[iface]=true
    end
    check(out.upnp_lease_file=='' or M.lease_path(out.upnp_lease_file) or out.upnp_lease_file==current.upnp_lease_file, '租约文件须位于 /var/run 或 /tmp，并以 .leases 结尾')
    local function ports(v)
        text(v,11)
        local a,b=v:match('^(%d+)[%-:](%d+)$'); a=a or v:match('^(%d+)$'); b=b or a
        check(a and tonumber(a)<=65535 and tonumber(b)<=65535 and tonumber(a)<=tonumber(b), '端口须为 0–65535，范围示例：1024-65535')
        return v:gsub(':','-')
    end
    for _,r in ipairs(rows) do
        check(type(r)=='table','无效的访问规则')
        local id=text(r.id,64)
        check(id:match('^[%w_%-]+$') and not ids[id], '访问规则标识重复或无效'); ids[id]=true
        local address=text(r.int_addr,32)
        local ip,bits=address:match('^([^/]+)/(%d+)$')
        check(M.ipv4(ip or address) and (not bits or tonumber(bits)<=32), '内部地址须为 IPv4 地址或 CIDR 网段')
        check(r.action=='allow' or r.action=='deny', '访问规则动作无效')
        result[#result+1]={id=id,comment=text(r.comment,128),ext_ports=ports(r.ext_ports),int_addr=address,int_ports=ports(r.int_ports),action=r.action}
    end
    return out,result
end
function M.key(r) return table.concat({r.proto,r.extport,r.intaddr,r.intport},'|') end
function M.leases(raw)
    local out={}
    for line in raw:gmatch('[^\r\n]+') do
        local proto,ep,addr,ip,expires,desc=line:match('^(%u+):(%d+):([^:]+):(%d+):(%d+):(.*)$')
        if (proto=='TCP' or proto=='UDP') and M.ipv4(addr) then
            local r={proto=proto,extport=tonumber(ep),intaddr=addr,intport=tonumber(ip),expires=tonumber(expires),description=desc,raw=line}
            out[M.key(r)]=r
        end
    end
    return out
end
function M.nft(raw)
    local out={}
    for line in raw:gmatch('[^\n]+') do
        local proto=line:match('%s(tcp)%s+dport') or line:match('%s(udp)%s+dport')
        if not proto then local n=line:match('@nh,72,8%s+(0x%x+)'); proto=n=='0x6' and 'tcp' or n=='0x11' and 'udp' or nil end
        local ep=line:match('dport%s+(%d+)')
        local addr,ip=line:match('dnat%s+ip%s+to%s+([%d.]+):(%d+)')
        if not addr then addr,ip=line:match('dnat%s+to%s+([%d.]+):(%d+)') end
        if proto and ep and addr and M.ipv4(addr) then out[#out+1]={proto=proto:upper(),extport=tonumber(ep),intaddr=addr,intport=tonumber(ip),handle=line:match('# handle (%d+)') or ''} end
    end
    return out
end
function M.iptables(raw)
    local out={}
    for line in raw:gmatch('[^\n]+') do
        local proto=line:match('%sDNAT%s+(%w+)%s')
        local ep=line:match('dpt:(%d+)'); local addr,ip=line:match('to:([%d.]+):(%d+)')
        if (proto=='tcp' or proto=='udp') and ep and addr and M.ipv4(addr) then out[#out+1]={proto=proto:upper(),extport=tonumber(ep),intaddr=addr,intport=tonumber(ip),handle=''} end
    end
    return out
end
return M
