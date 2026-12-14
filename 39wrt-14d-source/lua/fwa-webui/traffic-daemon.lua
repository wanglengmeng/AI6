-- SPDX-License-Identifier: MIT
local n,fs,json=require('nixio'),require('nixio.fs'),require('luci.jsonc')
local model=dofile('/usr/share/39wrt-fwa-webui/traffic-model.lua')
local clock=dofile('/usr/share/39wrt-fwa-webui/traffic-clock.lua')
local system_clock=dofile('/usr/share/39wrt-fwa-webui/system-clock.lua')
local state_dir='/data/traffic'
local socket_path='/var/run/39wrt-fwa-traffic.sock'
local public_path='/var/run/39wrt-fwa-traffic-public.json'
n.umask(77)
local function read(path,limit)
    local f=io.open(path,'r');if not f then return nil end
    local s=f:read(limit+1);f:close();return s and #s<=limit and s or nil
end
local function mono() return tonumber((read('/proc/uptime',128) or ''):match('^[%d.]+')) or 0 end
local boot=(read('/proc/sys/kernel/random/boot_id',128) or ''):gsub('%s','')
local function atomic(path,value,durable)
    local dir=path:match('^(.*)/[^/]+$');local tmp=path..'.tmp'
    local st=fs.lstat(tmp);if st then fs.unlink(tmp) end
    local f=n.open(tmp,'w','600');if not f then return false end
    local ok=f:writeall(value)==#value
    if durable then ok=f:sync() and ok end
    f:close()
    if not ok or not fs.rename(tmp,path) then fs.unlink(tmp);return false end
    if durable then local fd=n.open(dir,'r');ok=fd and fd:sync();if fd then fd:close() end end
    return ok==true
end
local function persistent_directory()
    local mounts=read('/proc/self/mountinfo',65536) or ''
    local longest,kind,options=0,'',''
    for line in mounts:gmatch('[^\n]+') do
        local point,opt=line:match('^%d+ %d+ %S+ %S+ (%S+) (%S+)')
        if point and (point=='/' or state_dir==point or state_dir:sub(1,#point+1)==point..'/') and #point>longest then
            longest=#point;kind=line:match(' %- (%S+)') or '';options=opt
        end
    end
    if longest<5 or kind=='overlay' or kind=='squashfs' or kind=='tmpfs' or kind=='ramfs' or kind=='rootfs' or not (','..options..','):find(',rw,',1,true) then return false end
    for _,p in ipairs({'/data',state_dir}) do
        local st=fs.lstat(p)
        if st and st.type~='dir' then return false end
        if not st and not fs.mkdir(p,'700') then return false end
    end
    fs.chmod(state_dir,'700');return true
end
local function rpc(which,method,params)
    local path=which=='sms' and '/var/run/39wrt-fwa-sms.sock' or '/var/run/quectel-rg620-singal/rpc.sock'
    local st=fs.lstat(path);if not st or st.type~='sock' or st.uid~=0 then return nil end
    local sock=n.socket('unix','stream');if not sock then return nil end
    sock:setblocking(false)
    local ok,r=pcall(function()
        if not sock:connect(path) then return nil end
        local data=json.stringify({jsonrpc='2.0',id=1,method=method,params=params})..'\n'
        if sock:send(data)~=#data then return nil end
        if which=='sms' then sock:shutdown('wr') end
        local buffer,deadline='',mono()+.6
        while mono()<deadline do
            if (n.poll({{fd=sock,events=n.poll_flags('in')}},math.max(1,math.floor((deadline-mono())*1000))) or 0)<1 then return nil end
            local chunk=sock:recv(65536)
            if chunk=='' then break end
            if not chunk then return nil end
            buffer=buffer..chunk;if #buffer>2097152 then return nil end
            if which~='sms' and buffer:find('\n',1,true) then buffer=buffer:match('^([^\n]*)');break end
        end
        local v=json.parse(buffer);return type(v)=='table' and v.id==1 and not v.error and v.result or nil
    end)
    sock:close();return ok and r or nil
end
local function random()
    local f=n.open('/dev/urandom','r');if not f then error('random unavailable') end
    local b=f:read(16);f:close();if not b or #b~=16 then error('random unavailable') end
    return (b:gsub('.',function(c) return string.format('%02x',c:byte()) end))
end
local function identity()
    -- DeviceInfo is data. No source/eval and no board whitelist, even for names.
    local air6=(read('/tmp/sysinfo/board_name',128) or ''):match('^softbank,air6%-a775%s*$')
    local lg6151m=(read('/tmp/sysinfo/board_name',128) or ''):match('^fiberhome,lg6151m%s*$')
    local info
    if lg6151m then info=read('/var/run/39wrt-lg6151m-factory/DeviceInfo',16384) or ''
    elseif air6 then info=read('/var/run/39wrt-air6-factory/DeviceInfo',16384) or ''
    else info=read('/39wrt_info/DeviceInfo',16384) or read('/etc/DeviceInfo',16384) or '' end
    local fields={}
    for line in info:gmatch('[^\r\n]+') do
        local key,v=line:match('^%s*([%w_]+)%s*=%s*(.-)%s*$')
        if key and v then
            if (v:sub(1,1)=='"' and v:sub(-1)=='"') or (v:sub(1,1)=="'" and v:sub(-1)=="'") then v=v:sub(2,-2) end
            fields[key:upper()]=v
        end
    end
    return model.device_name(fields.MANUFACTURER or fields.VENDOR or '',fields.MODEL or (read('/tmp/sysinfo/model',256) or ''):gsub('%s+$',''))
end
local function config_read()
    local u=require('uci').cursor();local row=u:get_all('fwa_traffic','main');u:close()
    if not row then return model.defaults() end
    return {enabled=row.enabled=='1',plan_type=row.plan_type,limit_bytes=tonumber(row.limit_bytes),warn_bytes=tonumber(row.warn_bytes),alert_phone=row.alert_phone or '',sms_lang=row.sms_lang or 'zh-CN'}
end
local function project(c,revision)
    -- State/config are one durable transaction. UCI is its configuration view;
    -- reconstruct it on boot if power failed between the two atomic renames.
    local text="config quota 'main'\n"
    for _,key in ipairs({'enabled','plan_type','limit_bytes','warn_bytes','alert_phone','sms_lang'}) do
        local v=c[key];if type(v)=='boolean' then v=v and '1' or '0' elseif type(v)=='number' then v=string.format('%.0f',v) end
        text=text.."\toption "..key.." '"..v.."'\n"
    end
    text=text.."\toption revision '"..string.format('%.0f',revision).."'\n"
    return atomic('/etc/config/fwa_traffic',text,true)
end
local nitz_anchor
local function trusted(topic)
    if clock.agrees(topic,os.time()) then
        nitz_anchor={boot=boot,wall=os.time(),mono=mono()}
        system_clock.synchronised('nitz')
    end
    local t=json.parse(read('/var/run/39wrt-fwa-clock.json',1024) or '')
    local function agrees(a)
        return type(a)=='table' and a.boot==boot and type(a.wall)=='number' and type(a.mono)=='number' and
            os.time()>1577836800 and mono()>=a.mono and math.abs(os.time()-a.wall-(mono()-a.mono))<5
    end
    return agrees(t) or agrees(nitz_anchor)
end
local lock=n.open('/var/run/39wrt-fwa-traffic.lock','w','600')
if not lock or not lock:lock('tlock') then return end
local deps={mono=mono,wall=os.time,random=random,boot=function() return boot end,cycle_key=function(t) return os.date('%Y-%m',t) end,
    device_name=identity,rpc=rpc,project=project,save=function(s) return persistent_directory() and atomic(state_dir..'/state.json',json.stringify(s),true) end}
local engine,load_error
local function load_engine()
    local ready=persistent_directory()
    local raw=ready and read(state_dir..'/state.json',65536)
    local saved=raw and json.parse(raw)
    if ready and (not fs.lstat(state_dir..'/state.json') or type(saved)=='table') then engine,load_error=model.new(deps,saved,config_read()) end
    if not engine then load_error=load_error or (ready and '流量记录损坏' or '流量存储不可用') end
    if engine then engine.save();project(engine.s.config,engine.s.revision) end
end
load_engine()
local server=assert(n.socket('unix','stream'))
fs.unlink(socket_path);assert(server:bind(socket_path));fs.chmod(socket_path,'600');assert(server:listen(8));server:setblocking(false)
local clients={};local next_tick=0
local function close(c) c.fd:close();clients[c]=nil end
local function dispatch(c)
    local q=json.parse(c.buffer);local result,message,code
    if type(q)~='table' or q.jsonrpc~='2.0' or type(q.id)~='number' or q.id~=math.floor(q.id) or type(q.method)~='string' or type(q.params)~='table' then message='请求无效';code=-32600
    elseif not engine then message=load_error;code=-32000
    else result,message,code=engine.request(q.method,q.params) end
    local response={jsonrpc='2.0',id=type(q)=='table' and q.id or json.null}
    if message then response.error={code=code or -32602,message=message} else response.result=result end
    c.output=json.stringify(response);c.offset=1
end
while not traffic_stopping() do
    local now=mono()
    if now>=next_tick then
        next_tick=now+1
        if not engine and load_error=='流量存储不可用' then load_error=nil;load_engine() end
        if engine then
            local telemetry=rpc('signal','telemetry.get',{topics={'cellular.data.counter','cellular.configuration.controls','cellular.network.time'}})
            local topics=telemetry and telemetry.topics or {}
            local counter=topics['cellular.data.counter'];counter=counter and counter.data
            local controls=topics['cellular.configuration.controls'];controls=controls and controls.data
            local a=controls and controls.controls and controls.controls.airplane
            if a then a.operation_failed=controls.operation and controls.operation.request_id==a.request_id and controls.operation.status=='failed' end
            engine.tick(counter,a,trusted(topics['cellular.network.time']))
            local summary=engine.snapshot(true)
            atomic(public_path,json.stringify({monotonic_ms=math.floor(mono()*1000),quota=summary}),false)
        else fs.unlink(public_path) end
    end
    local polls={{fd=server,events=n.poll_flags('in')}}
    for c in pairs(clients) do
        if mono()-c.started>3 then close(c) else polls[#polls+1]={fd=c.fd,events=n.poll_flags(c.output and 'out' or 'in'),client=c} end
    end
    n.poll(polls,100)
    if polls[1].revents and polls[1].revents~=0 then
        local fd=server:accept()
        if fd then
            local count=0;for _ in pairs(clients) do count=count+1 end
            if count>=8 then fd:close() else fd:setblocking(false);local c={fd=fd,started=mono(),buffer=''};clients[c]=true end
        end
    end
    for i=2,#polls do
        local p=polls[i];local c=p.client
        if clients[c] and p.revents and p.revents~=0 then
            if c.output then
                local sent=c.fd:send(c.output:sub(c.offset))
                if sent and sent>0 then c.offset=c.offset+sent;if c.offset>#c.output then close(c) end else close(c) end
            else
                local chunk=c.fd:recv(4097-#c.buffer)
                if chunk=='' then dispatch(c)
                elseif not chunk then close(c)
                else c.buffer=c.buffer..chunk;if #c.buffer>4096 then close(c) elseif c.buffer:find('\n',1,true) then dispatch(c) end end
            end
        end
    end
end
-- Capture a final counter delta before the signal service is shut down.
if engine then
    local t=rpc('signal','telemetry.get',{topics={'cellular.data.counter'}})
    local c=t and t.topics and t.topics['cellular.data.counter']
    engine.tick(c and c.data,nil,false,true);engine.save()
end
for c in pairs(clients) do close(c) end
server:close();fs.unlink(socket_path);fs.unlink(public_path);lock:close()
