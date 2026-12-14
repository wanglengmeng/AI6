-- SPDX-License-Identifier: MIT
-- A bounded data envelope, never an executable tar extraction into the root.
local n,fs,json=require('nixio'),require('nixio.fs'),require('luci.jsonc')
local sha=dofile('/usr/share/39wrt-fwa-webui/sha256.lua')
local M={limit=4194304}
local pending='/etc/39wrt-maintenance/pending.json'
local paths={'/etc/config/network','/etc/config/wireless','/etc/config/firewall','/etc/config/dhcp',
    '/etc/config/system','/etc/config/dropbear','/etc/config/uhttpd','/etc/config/upnpd',
    '/etc/config/fwa_traffic','/etc/39wrt-fwa-webui/qos.json','/etc/39wrt-fwa-webui/led.json','/etc/39wrt-fwa-webui/cellular.json',
    '/etc/39wrt-fwa-webui/actions.json','/etc/39wrt-auth/state.json','/etc/39wrt-auth/air6.json',
    '/etc/39wrt-clock/checkpoint.json','/etc/39wrt-clock/ntp-migrated','/etc/39wrt/imei',
    '/etc/shadow','/etc/quectel-rg620-singal/controls.json','/data/traffic/state.json',
    '/etc/dropbear/authorized_keys','/etc/dropbear/dropbear_ed25519_host_key','/etc/dropbear/dropbear_rsa_host_key',
    '/etc/uhttpd.crt','/etc/uhttpd.key'}
local allowed={};for _,path in ipairs(paths) do allowed[path]=true end
local function check(ok) if not ok then error({code=-32602,message='配置备份无效或与设备不兼容'},0) end;return ok end
local function board()
    return (fs.readfile('/tmp/sysinfo/board_name') or ''):match('^(%S+)')
        or (fs.readfile('/sys/firmware/devicetree/base/compatible') or ''):match('^([^%z]+)')
end
local function fingerprint()
    -- The eMMC CID exists before S03 recovery and cannot be changed by a
    -- configuration import, unlike the editable SN/MAC/IMEI settings.
    local cid=(fs.readfile('/sys/class/block/mmcblk0/device/cid') or ''):match('^(%x+)')
    check(cid and #cid==32 and cid:find('[1-9a-fA-F]') and board())
    return sha('39wrt-device-v1\0'..board()..'\0'..cid:lower())
end
local function read(path,limit)
    local st=fs.lstat(path);if not st then return nil end
    check(st.type=='reg' and st.size<=limit)
    local data=fs.readfile(path);check(data and #data==st.size);return data
end
local function data_ready()
 local mounts=fs.readfile('/proc/self/mountinfo') or ''
 for line in mounts:gmatch('[^\n]+') do
  local point,opt=line:match('^%d+ %d+ %S+ %S+ (%S+) (%S+)');local kind=line:match(' %- (%S+)')
  if point=='/data' and (','..opt..','):find(',rw,',1,true) and kind~='tmpfs' and kind~='ramfs' and kind~='overlay' and kind~='rootfs' then return true end
 end
 return false
end
local function safe_parent(path,create)
    if path:sub(1,6)=='/data/' then check(data_ready()) end
    local part=''
    for name in path:match('^(.*)/[^/]+$'):gmatch('[^/]+') do
        part=part..'/'..name;local st=fs.lstat(part)
        if not st and create then check(fs.mkdir(part,'700'));st=fs.lstat(part) end
        if not st and not create then return false end
        check(st and st.type=='dir' and st.uid==0)
    end
    local st=fs.lstat(path);check(not st or st.type=='reg');return true
end
local function atomic(path,data)
    safe_parent(path,true);fs.unlink(path..'.fwa-new')
    local f=check(n.open(path..'.fwa-new','w','600'))
    local ok=f:writeall(data)==#data and f:sync();f:close();check(ok and fs.rename(path..'.fwa-new',path))
    local dir=check(n.open(path:match('^(.*)/[^/]+$'),'r'));ok=dir:sync();dir:close();check(ok)
end
local function entry(path)
    safe_parent(path,false);local data=read(path,262144)
    if data==nil then return {path=path,absent=true} end
    return {path=path,data=n.bin.hexlify(data),sha256=sha(data)}
end
function M.export()
    local list,total={},0
    for _,path in ipairs(paths) do
        local item=entry(path);list[#list+1]=item;total=total+#(item.data or '')
    end
    check(total<M.limit-65536)
    return {format='39wrt-config',version=1,board=check(board()),device_fingerprint=fingerprint(),created=os.time(),files=list}
end
function M.validate(value)
    check(type(value)=='table' and value.format=='39wrt-config' and value.version==1 and value.board==board())
    check(value.device_fingerprint==fingerprint())
    check(type(value.files)=='table' and #value.files>0 and #value.files<=#paths)
    local seen,total={},0
    for _,item in ipairs(value.files) do
        check(type(item)=='table' and allowed[item.path] and not seen[item.path]);seen[item.path]=true
        if item.absent==true then
            check(item.data==nil and item.sha256==nil)
            check(item.path~='/etc/shadow' and not ({network=true,wireless=true,system=true,firewall=true,dhcp=true,uhttpd=true,dropbear=true})[item.path:match('^/etc/config/(.*)$') or ''])
        else
            check(type(item.data)=='string' and #item.data<=524288 and #item.data%2==0 and not item.data:find('[^%da-f]'))
            local data=n.bin.unhexlify(item.data);check(data and sha(data)==item.sha256)
            total=total+#item.data;check(total<M.limit-65536)
            if item.path=='/etc/shadow' then
                local count=0;for line in data:gmatch('[^\n]+') do if line:match('^root:') then count=count+1;check(line:match('^root:[^:]+:') and select(2,line:gsub(':',''))==8) end end;check(count==1)
            end
            if item.path:match('%.json$') then
                local v=json.parse(data);check(type(v)=='table')
                if item.path=='/etc/39wrt-fwa-webui/qos.json' then
                    check(dofile('/usr/share/39wrt-fwa-webui/qos-model.lua').validate(v))
                elseif item.path=='/etc/39wrt-fwa-webui/led.json' then
                    check(type(v.brightness)=='number' and v.brightness%1==0 and v.brightness>=1 and v.brightness<=100 and dofile('/usr/share/39wrt-fwa-webui/schedule.lua').valid(v.schedule))
                elseif item.path=='/etc/39wrt-clock/checkpoint.json' then
                    check(v.version==1 and type(v.epoch)=='number' and v.epoch%1==0 and v.epoch>=1577836800 and v.epoch<4102444800)
                elseif item.path=='/etc/quectel-rg620-singal/controls.json' then
                    check(v.schema_version==1 and type(v.values)=='table')
                elseif item.path=='/etc/39wrt-fwa-webui/cellular.json' then
                    check(v.version==1)
                    if v.cell then
                        local c=v.cell;check(type(c)=='table' and type(c.enabled)=='boolean')
                        if c.enabled then
                            check(c.rat=='lte' or c.rat=='nr')
                            for key,max in pairs({pci=c.rat=='nr' and 1007 or 503,arfcn=c.rat=='nr' and 3279165 or 262143}) do
                                check(type(c[key])=='number' and c[key]%1==0 and c[key]>=0 and c[key]<=max)
                            end
                        end
                    end
                    if v.operator then
                        local o=v.operator;check(type(o)=='table' and (o.mode=='auto' or o.mode=='manual'))
                        check(o.mode=='auto' or type(o.plmn)=='string' and (#o.plmn==5 or #o.plmn==6) and o.plmn:match('^%d+$'))
                    end
                elseif item.path=='/etc/39wrt-auth/state.json' then
                    check(v.version==1 and type(v.completed)=='boolean' and type(v.credential)=='string' and #v.credential==64 and v.credential:match('^%x+$'))
                end
            end
            if item.path=='/etc/39wrt/imei' then check(data:match('^%d%d%d%d%d%d%d%d%d%d%d%d%d%d%d\n?$')) end
            if item.path=='/data/traffic/state.json' then
                local model=dofile('/usr/share/39wrt-fwa-webui/traffic-model.lua')
                local state=json.parse(data);check(type(state)=='table' and model.new({},state)~=nil)
            end
        end
    end
    -- Authentication and the quota's config/state must always travel together.
    for _,path in ipairs(paths) do check(seen[path]) end
    return value
end
function M.preflight(value)
    M.validate(value)
    -- Validate UCI syntax in an isolated directory before touching any live file.
    local directory='/tmp/39wrt-config-check'
    fs.mkdir(directory,'700')
    for _,item in ipairs(value.files) do
        local name=item.path:match('^/etc/config/([%w_]+)$')
        if name and not item.absent then
            atomic(directory..'/'..name,n.bin.unhexlify(item.data))
            local u=require('uci').cursor(directory);local ok=u:load(name);u:close();check(ok)
            fs.unlink(directory..'/'..name)
        end
    end
    return value
end
function M.stage(value)
    M.preflight(value)
    local previous=M.export()
    atomic(pending,json.stringify({version=1,next=value,previous=previous}))
end
local function remove(path)
    if not fs.lstat(path) then return end
    check(fs.unlink(path));local d=check(n.open(path:match('^(.*)/[^/]+$'),'r'));local ok=d:sync();d:close();check(ok)
end
local function apply(value)
    M.validate(value)
    for _,item in ipairs(value.files) do
        if item.absent then if safe_parent(item.path,false) then remove(item.path) end
        else atomic(item.path,n.bin.unhexlify(item.data)) end
    end
end
function M.recover()
    local text=read(pending,M.limit*2);if not text then return true end
    local job=json.parse(text);check(type(job)=='table' and job.version==1)
    M.validate(job.next);M.validate(job.previous)
    local ok=pcall(apply,job.next)
    if not ok then
        -- Keep the recovery journal if rollback also fails; early boot retries
        -- before network services start, instead of accepting a partial import.
        check(pcall(apply,job.previous));remove(pending);return false
    end
    remove(pending)
    for name in fs.dir('/var/run/39wrt-fwa-auth') or function() end do
        if name:match('^session%-%x+$') then fs.unlink('/var/run/39wrt-fwa-auth/'..name) end
    end
    return true
end
return M
