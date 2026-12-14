#!/usr/bin/lua
-- SPDX-License-Identifier: MIT
local n,fs,json,uci=require('nixio'),require('nixio.fs'),require('luci.jsonc'),require('uci')
local model=dofile('/usr/share/39wrt-fwa-webui/upnp-model.lua')
local auth=dofile('/usr/share/39wrt-fwa-webui/auth.lua')
local root,config='/var/run/39wrt-fwa-upnp','/etc/config/upnpd'
local lock,rpcid,error_code=nil,nil,-32000
local function check(ok,message,code)
    if not ok then error_code=code or -32000; error(message,0) end
    return ok
end
local function read(path) return fs.readfile(path) or '' end
local function now() return tonumber(read('/proc/uptime'):match('^[%d.]+')) or 0 end
local function pause() n.nanosleep(0, 100000000) end
local function regular(path)
    local st = fs.lstat(path)
    check(not st or st.type == 'reg', '配置路径不可写')
end
local function save(path, data)
    regular(path)
    local tmp = path .. '.fwa-' .. n.getpid()
    fs.unlink(tmp)
    local f = check(n.open(tmp, 'w', '600'), '无法保存配置')
    local ok = f:writeall(data) and f:sync(); f:close()
    if not ok or not fs.rename(tmp, path) then fs.unlink(tmp); check(false, '无法保存配置') end
end
-- Fixed argv, bounded execution, and stdin for all sensitive values. Never
-- interpolate a password, key or interface name into a shell command.
local function run(limit, input, ...)
    local args = {...}
    local r, w = n.pipe(); local ir, iw = n.pipe()
    check(r and w and ir and iw, '无法启动配置工具')
    local pid = check(n.fork(), '无法启动配置工具')
    if pid == 0 then
        n.setsid(); r:close(); iw:close()
        n.dup(ir, n.stdin); n.dup(w, n.stdout); ir:close()
        -- Only public version information is captured from stderr.
        if args[1] == '/usr/sbin/miniupnpd' and args[2] == '--version' then n.dup(w, n.stderr)
        else local null = n.open('/dev/null', 'w'); n.dup(null, n.stderr); null:close() end
        w:close()
        if lock then lock:close() end
        n.exec(unpack(args)); os.exit(127)
    end
    ir:close(); w:close(); iw:setblocking(false); r:setblocking(false)
    local data, offset, size, chunks, done, ok = input or '', 1, 0, {}, false, false
    local deadline = now() + limit
    while not done do
        if iw then
            if offset <= #data then local count = iw:write(data:sub(offset, offset + 4095)); if count then offset = offset + count end end
            if offset > #data then iw:close(); iw = nil end
        end
        local s = r:read(8192)
        if s and #s > 0 then size = size + #s; if size <= 262144 then chunks[#chunks + 1] = s end end
        local p, why, code = n.waitpid(pid, 'nohang')
        if p and p > 0 then done = true; ok = why == 'exited' and code == 0 end
        if not done and (now() >= deadline or size > 262144) then n.kill(-pid, 9); n.waitpid(pid); done = true end
        if not done then n.nanosleep(0, 10000000) end
    end
    if iw then iw:close() end
    while size <= 262144 do local s = r:read(8192); if not s or #s == 0 then break end; size = size + #s; chunks[#chunks + 1] = s end
    r:close(); return ok and size <= 262144, table.concat(chunks)
end
local function digest(value)
    local ok, output = run(2, value, '/usr/bin/sha256sum')
    return check(ok and output:match('^(%x+)'), '无法校验配置')
end
local function cursor(path) return uci.cursor(path or '/etc/config',root..'/delta') end
local function bounded_read(path)
    local st=fs.stat(path)
    check(not st or st.type=='reg' and st.size<=1048576,'UPnP 数据文件不可用或过大')
    return read(path)
end
local function load()
    local c=cursor(); local raw=c:get_all('upnpd','config') or {}
    local rows,interfaces,zones={},{},{}
    c:foreach('upnpd','perm_rule',function(s)
        rows[#rows+1]={id=s['.name'],comment=s.comment or '',action=s.action or 'deny',ext_ports=s.ext_ports or '0-65535',int_addr=s.int_addr or '0.0.0.0/0',int_ports=s.int_ports or '0-65535'}
    end)
    c:foreach('network','interface',function(s) if s['.name']~='loopback' then interfaces[#interfaces+1]=s['.name'] end end)
    c:foreach('firewall','zone',function(s) if s.name then zones[#zones+1]=s.name end end)
    c:close(); table.sort(interfaces); table.sort(zones)
    return model.load(raw),rows,interfaces,zones,raw.config_file or ''
end
local function service()
    local ok,out=run(2,nil,'/bin/ubus','call','service','list','{"name":"miniupnpd"}')
    local data=ok and json.parse(out) or {}
    for _,instance in pairs(data and data.miniupnpd and data.miniupnpd.instances or {}) do
        if instance.running and tonumber(instance.pid) then return true,instance.pid end
    end
    return false
end
local function wait_service(wanted)
    local deadline,consecutive=now()+4,0
    repeat
        if service()==wanted then consecutive=consecutive+1 else consecutive=0 end
        if consecutive>=3 then return true end
        pause()
    until now()>deadline
    return false
end
local function network()
    local ok,out=run(2,nil,'/bin/ubus','call','network.interface','dump','{}')
    local data=ok and json.parse(out) or {}
    return data and data.interface or {}
end
local function pcp_probe(address)
    -- An ANNOUNCE request reads protocol support without creating a mapping.
    if not model.ipv4(address) then return 'unknown' end
    local sock=n.socket('inet','dgram')
    if not sock then return 'unknown' end
    sock:setblocking(false)
    if not sock:bind(address,0) or not sock:connect(address,5351) then sock:close(); return 'unknown' end
    local bytes={}
    for part in address:gmatch('%d+') do bytes[#bytes+1]=string.char(tonumber(part)) end
    sock:send(string.char(2,0)..string.rep('\0',16)..string.char(255,255)..table.concat(bytes))
    local result='unknown'
    for _=1,12 do
        local reply=sock:recv(128)
        if reply and #reply>=4 then
            if reply:byte(1)==2 and reply:byte(2)==128 then result=reply:byte(4)==1 and 'unsupported' or 'supported' end
            break
        end
        n.nanosleep(0,10000000)
    end
    sock:close(); return result
end
local function effective(settings,custom)
    local out={}
    local path=custom~='' and custom or '/var/etc/miniupnpd.conf'
    for line in bounded_read(path):gmatch('[^\r\n]+') do
        local k,v=line:match('^([%w_]+)%s*=%s*(.-)%s*$'); if k then out[k]=v end
    end
    return out
end
local function mappings(settings,backend)
    local path=settings.upnp_lease_file
    local raw=model.lease_path(path) and bounded_read(path) or ''
    local leases=model.leases(raw)
    local ok,out,rows
    if backend=='nftables' then
        ok,out=run(2,nil,'/usr/sbin/nft','--handle','--numeric','list','chain','inet','fw4','upnp_prerouting')
        rows=model.nft(out)
    else
        ok,out=run(2,nil,'/usr/sbin/iptables','-t','nat','-n','-v','-x','-L','MINIUPNPD')
        rows=model.iptables(out)
    end
    local names={}
    for line in read('/tmp/dhcp.leases'):gmatch('[^\n]+') do
        local ip,name=line:match('^%d+%s+%S+%s+(%S+)%s+(%S+)')
        if ip and name and name~='*' then names[ip]=name end
    end
    local c=cursor()
    c:foreach('dhcp','host',function(s) if s.ip and s.name then names[s.ip]=s.name end end); c:close()
    local covered=model.lease_path(path) and fs.stat(path) and true or false
    for _,r in ipairs(rows) do if not leases[model.key(r)] then covered=false end end
    for _,r in ipairs(rows) do
        local l=leases[model.key(r)]
        r.description=l and l.description or ''; r.expires=l and l.expires or 0
        r.host=names[r.intaddr] or ''; r.deletable=covered
        r.id=digest(model.key(r)..'|'..r.handle..'|'..(l and l.raw or ''))
    end
    table.sort(rows,function(a,b) return a.extport==b.extport and a.proto<b.proto or a.extport<b.extport end)
    return rows,ok,raw
end
local function backend()
    local _,version=run(2,nil,'/usr/sbin/miniupnpd','--version')
    if version:find('nftables',1,true) then return 'nftables' end
    if version:find('iptables',1,true) or version:find('netfilter',1,true) then return 'iptables' end
    return fs.access('/usr/sbin/nft','x') and 'nftables' or 'iptables'
end
local function get(runtime_only)
    local settings,rows,interfaces,zones,custom=load()
    local installed=fs.access('/usr/sbin/miniupnpd','x') and fs.access('/etc/init.d/miniupnpd','x') and true or false
    local running,pid=service(); local engine=backend()
    local options=running and effective(settings,custom) or {}
    local rules,readable=mappings({upnp_lease_file=running and (options.lease_file or '') or settings.upnp_lease_file},engine)
    local state={available=installed,running=running,pid=pid,backend=engine,mappings=rules,mappings_readable=readable,
        upnp=running and options.enable_upnp=='yes',natpmp=running and options.enable_natpmp=='yes',pcp='stopped',custom_config=custom,warning=''}
    local networks=running and network() or {}
    if running and not options.ext_ip and options.ext_perform_stun~='yes' then
        for _,iface in ipairs(networks) do
            if iface.l3_device==options.ext_ifname then
                for _,a in ipairs(iface['ipv4-address'] or {}) do
                    if model.private_ipv4(a.address) then state.warning='上行 IPv4 为内网地址；当前配置下无法建立公网映射。' end
                end
            end
        end
    end
    if state.natpmp then
        state.pcp='unknown'
        local internal={}; for name in settings.internal_iface:gmatch('%S+') do internal[name]=true end
        for _,iface in ipairs(networks) do
            if internal[iface.interface] then
                for _,a in ipairs(iface['ipv4-address'] or {}) do
                    local result=pcp_probe(a.address)
                    if result~='unknown' then state.pcp=result; break end
                end
            end
            if state.pcp~='unknown' then break end
        end
    end
    if runtime_only then return state end
    return {settings=settings,rules=rows,interfaces=interfaces,zones=zones,revision=digest(bounded_read(config)),runtime=state}
end
local function revision(expected)
    check(type(expected)=='string' and expected==digest(bounded_read(config)),'配置已在其他页面修改，请重新读取后再保存',-32009)
    check(read('/tmp/.uci/upnpd')=='','LuCI 中有未提交的 UPnP 设置，请先处理后刷新',-32009)
end
local function apply(params)
    check(fs.access('/etc/init.d/miniupnpd','x'),'设备未安装 MiniUPnP 服务')
    regular(config); revision(params.revision)
    local current,oldrows,interfaces,zones,custom=load()
    check(custom=='','当前使用独立配置文件，请先在 OpenWrt 中切回常规配置')
    local imap,zmap={},{}; for _,v in ipairs(interfaces) do imap[v]=true end; for _,v in ipairs(zones) do zmap[v]=true end
    local values,rows=model.validate(params.settings,params.rules,current,imap,zmap)
    local before=bounded_read(config); local was_running=service(); local was_enabled=run(2,nil,'/etc/init.d/miniupnpd','enabled')
    local stage=root..'/stage-'..n.getpid(); check(fs.mkdir(stage,'700'),'无法准备配置')
    save(stage..'/upnpd',before)
    local c=cursor(stage)
    local good,failure=pcall(function()
        if not c:get('upnpd','config') then check(c:set('upnpd','config','upnpd'),'无法创建服务配置') end
        for k,v in pairs(values) do
            if type(v)=='boolean' then v=v and '1' or '0' end
            if v=='' then c:delete('upnpd','config',k) else check(c:set('upnpd','config',k,v),'无法保存服务设置') end
        end
        -- Generate before starting: the init script otherwise changes the UCI
        -- revision during startup, obscuring concurrent changes and rollback.
        if values.uuid=='' then check(c:set('upnpd','config','uuid',(read('/proc/sys/kernel/random/uuid'):gsub('%s+$',''))),'无法生成 UUID') end
        local known,keep={},{}
        for _,r in ipairs(oldrows) do known[r.id]=true end
        for _,r in ipairs(rows) do
            local id=r.id
            if id:match('^new%-') then id=check(c:add('upnpd','perm_rule'),'无法添加访问规则')
            else check(known[id],'访问规则已改变，请刷新',-32009) end
            keep[id]=true; r.id=id
            for k,v in pairs(r) do if k~='id' then check(c:set('upnpd',id,k,v),'无法保存访问规则') end end
        end
        for id in pairs(known) do if not keep[id] then check(c:delete('upnpd',id),'无法删除访问规则') end end
        local other=0; c:foreach('upnpd',nil,function(s) if s['.type']~='perm_rule' then other=other+1 end end)
        for i,r in ipairs(rows) do check(c:reorder('upnpd',r.id,other+i-1),'无法调整访问规则顺序') end
        check(c:commit('upnpd'),'无法准备服务配置')
    end)
    c:close(); local candidate=bounded_read(stage..'/upnpd'); fs.unlink(stage..'/upnpd'); fs.rmdir(stage)
    check(good,failure or '无法准备服务配置'); revision(params.revision)
    save(root..'/upnpd.backup',before); save(config,candidate)
    local applied=true
    if values.enabled then applied=run(3,nil,'/etc/init.d/miniupnpd','enable') end
    if applied then applied=run(10,nil,'/etc/init.d/miniupnpd',values.enabled and 'restart' or 'stop') end
    applied=applied and wait_service(values.enabled)
    if not applied then
        check(bounded_read(config)==candidate,'配置已被其他程序修改，请刷新检查实际状态',-32009)
        save(config,before)
        if not was_enabled then run(3,nil,'/etc/init.d/miniupnpd','disable') end
        local restored=run(10,nil,'/etc/init.d/miniupnpd',was_running and 'restart' or 'stop') and wait_service(was_running)
        check(false,restored and '服务未能按设置启动，已恢复原配置；请检查端口、接口和 STUN 设置' or '原配置已恢复，但服务恢复失败，请检查设备')
    end
    fs.unlink(root..'/upnpd.backup')
    return get(false)
end
local function remove(params)
    revision(params.revision)
    check(type(params.id)=='string' and #params.id==64,'无效的映射标识')
    local settings,_,_,_,custom=load()
    check(custom=='','独立配置文件下请通过原服务管理映射')
    check(service(),'映射服务未运行')
    check((effective(settings,custom).lease_file or '')==settings.upnp_lease_file,'租约设置尚未生效，请先保存并应用',-32009)
    local engine=backend(); local rows,readable=mappings(settings,engine)
    check(readable,'无法读取活动映射')
    local target
    for _,r in ipairs(rows) do if r.id==params.id then target=r end end
    check(target,'映射已过期或改变，请刷新列表',-32009)
    check(target.deletable,'当前映射没有完整租约记录，请先配置租约文件后由客户端重新申请')
    local path=settings.upnp_lease_file; regular(path)
    local stopped=run(8,nil,'/etc/init.d/miniupnpd','stop') and wait_service(false)
    if not stopped then
        if not service() then run(10,nil,'/etc/init.d/miniupnpd','start') end
        check(false,'无法暂停映射服务')
    end
    -- Read after stopping: keep leases created immediately before the stop,
    -- remove only this exact mapping, and never address a changing row index.
    local before
    local ok,result=pcall(function()
        before=bounded_read(path); local leases=model.leases(before); local item=leases[model.key(target)]
        check(item and item.expires==target.expires and item.description==target.description,'映射已改变，请刷新列表',-32009)
        revision(params.revision)
        local lines={}
        for line in before:gmatch('[^\r\n]+') do if line~=item.raw then lines[#lines+1]=line end end
        save(path,#lines>0 and table.concat(lines,'\n')..'\n' or '')
        check(run(10,nil,'/etc/init.d/miniupnpd','start') and wait_service(true),'映射服务重启失败')
        local after,read_ok=mappings(settings,engine); check(read_ok,'无法确认映射删除结果')
        for _,r in ipairs(after) do check(model.key(r)~=model.key(target),'客户端已重新申请该映射，请检查客户端设置') end
        return get(false)
    end)
    if not ok then
        -- Preserve a newly re-created mapping. Restore the lease snapshot only
        -- when startup failed, with no running daemon writing to the file.
        if not service() then
            if before then save(path,before) end
            check(run(10,nil,'/etc/init.d/miniupnpd','start') and wait_service(true),'映射操作失败，服务未能恢复，请检查设备')
        end
        check(false,result)
    end
    return result
end
local ok,result=pcall(function()
    auth.init(); auth.same_origin(); auth.require_session(true)
    local length=tonumber(os.getenv('CONTENT_LENGTH')) or 0
    check(os.getenv('REQUEST_METHOD')=='POST' and (os.getenv('CONTENT_TYPE') or ''):match('^application/json') and length>0 and length<=65536 and length%1==0,'无效请求',-32600)
    local body=io.read(length) or ''; check(#body==length and not body:find('%z'),'无效请求',-32600)
    for slashes in body:gmatch('(\\+)u0000') do check(#slashes%2==0,'设置包含无效字符',-32600) end
    local req=json.parse(body)
    check(type(req)=='table' and req.jsonrpc=='2.0' and type(req.id)=='number' and type(req.method)=='string' and (req.params==nil or type(req.params)=='table'),'无效请求',-32600)
    rpcid=req.id
    local st=fs.lstat(root); check(not st or st.type=='dir' and st.uid==0,'服务目录不可用')
    if not st then check(fs.mkdir(root,'700'),'无法创建服务目录') end
    fs.mkdir(root..'/delta','700')
    lock=check(n.open(root..'/lock','w','600'),'无法锁定 UPnP 配置')
    check(lock:lock('tlock'),'UPnP 正在应用设置，请稍后重试',-32010)
    if req.method=='upnp.get' then return get(false)
    elseif req.method=='upnp.status' then return get(true)
    elseif req.method=='upnp.apply' then return apply(req.params or {})
    elseif req.method=='upnp.delete' then return remove(req.params or {})
    else check(false,'未知 UPnP 操作',-32601) end
end)
auth.close(); if lock then lock:close() end
local response={jsonrpc='2.0',id=rpcid}
if ok then response.result=result else
    response.error=type(result)=='table' and {code=result.code,message=result.message} or
        {code=error_code,message=type(result)=='string' and not result:match(':%d+:') and result or 'UPnP 操作失败，请刷新后重试'}
end
io.write('Content-Type: application/json\r\nCache-Control: no-store\r\nX-Content-Type-Options: nosniff\r\n')
local cookie=auth.cookie(); if cookie then io.write('Set-Cookie: '..cookie..'\r\n') end
io.write('\r\n'..json.stringify(response))
