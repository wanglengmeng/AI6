-- SPDX-License-Identifier: MIT
-- Air6 raw1 is factory data, never executable configuration. No writes to raw1.
local M={block=0x40000, limit=4096, runtime='/var/run/39wrt-air6-factory'}
function M.air6()
    local f=io.open('/tmp/sysinfo/board_name','r')
    if not f then return false end
    local s=f:read('*l');f:close();return s=='softbank,air6-a775'
end
local function fields(text, deleted_records)
    if type(text)~='string' or #text==0 or #text>M.limit or text:sub(-1)~='\n' or text:find('[%z\1-\9\11-\31\127]') then return nil end
    local out={}
    for line in text:gmatch('([^\n]+)\n') do
        local key,value=line:match('^([%w_%.]+)=(.*)$')
        -- Vendor directory entries can contain several deleted-file records.
        if not key or out[key]~=nil and not (deleted_records and key=='000NULL000') then return nil end
        out[key]=value
    end
    return out
end
function M.mac(value)
    if type(value)~='string' or not value:match('^%x%x:%x%x:%x%x:%x%x:%x%x:%x%x$') then return nil end
    local v=value:gsub(':',''):upper()
    if v=='000000000000' or tonumber(v:sub(1,2),16)%2~=0 then return nil end
    return v
end
function M.parse(text)
    local v=fields(text)
    if not v or not v.sn_customer or not v.sn_customer:match('^%d%d%d%d%d%d%d%d%d%d%d%d%d%d$') or v.sn_customer==string.rep('0',14) or not M.mac(v.mac0) then return nil end
    for _,key in ipairs({'ssid_2G','ssid_5G','ssid_6G'}) do
        local s=v[key]
        -- SSIDn and WPAPSKn are scalar DAT fields. UCI escapes their values;
        -- punctuation must not be mistaken for corrupt factory data.
        if not s or #s<1 or #s>32 then return nil end
    end
    for _,key in ipairs({'wlan_pwd','web_pwd'}) do
        local s=v[key]
        local min,max=key=='wlan_pwd' and 8 or 1,key=='wlan_pwd' and 63 or 256
        if not s or #s<min or #s>max then return nil end
    end
    return v
end
local function header(text)
    if not text then return nil end
    text=text:match('^(.-)%z') or text
    local magic,body=text:match('^([^\n]+)\n(.*)$')
    if magic~='HEAD-5AA5-5BB5' then return nil end
    -- Vendor headers end at NUL without a final LF; system.info has a final LF.
    local v=fields(body:sub(-1)=='\n' and body or body..'\n',true)
    if not v or not (v.start_block or ''):match('^%d+$') then return nil end
    local start=tonumber(v.start_block)
    local index,size=(v['system.info'] or ''):match('^(%d+),(%d+)$')
    index,size=tonumber(index),tonumber(size)
    if not start or not index or not size or size<1 or size>M.limit then return nil end
    return {start=start,index=index,size=size}
end
-- The stock reader locates system.info through the directory, not a fixed
-- block number. Directory copies can start at block 0 or 1; the vendor also
-- probes block 2 when earlier directory blocks cannot be read.
-- Keep all reads inside the named raw1 partition and limit each record size.
function M.decode(read, partition_size)
    partition_size=partition_size or 8*M.block
    if type(partition_size)~='number' or partition_size<3*M.block or partition_size%1~=0 then
        return nil,'invalid_partition_size'
    end
    local function bounded(offset,size)
        if offset<0 or size<1 or offset+size>partition_size then return nil end
        local text=read(offset,size)
        return type(text)=='string' and #text==size and text or nil
    end
    local directories={}
    for slot=0,2 do
        local entry=header(bounded(slot*M.block,M.limit))
        if entry and (slot==entry.start or slot==entry.start+1)
            and entry.index>=entry.start+2
            and entry.index*M.block+entry.size<=partition_size then
            directories[#directories+1]=entry
        end
    end
    if #directories==0 then return nil,'invalid_factory_header' end
    local found,raw,copy,location
    local seen={}
    for _,entry in ipairs(directories) do
        for replica=0,1 do
            local block=entry.index+replica
            local key=block..':'..entry.size
            if not seen[key] then
                seen[key]=true
                local text=bounded(block*M.block,entry.size)
                local value=text and M.parse(text)
                if value then
                    if raw and raw~=text then return nil,'conflicting_copies' end
                    if not found then
                        found,raw,copy=value,text,replica
                        location={header_start=entry.start,system_info_block=entry.index,read_block=block,size=entry.size}
                    end
                end
            end
        end
    end
    if not found then return nil,'invalid_factory_data' end
    return found,nil,copy,location
end
function M.partition()
    if not M.air6() then return nil,'unsupported_board' end
    local fs=require('nixio.fs')
    local device,partition_size
    for name in fs.dir('/sys/class/block') do
        if name:match('^mmcblk%d+p%d+$') then
            local text=fs.readfile('/sys/class/block/'..name..'/uevent') or ''
            if ('\n'..text):find('\nPARTNAME=raw1\n',1,true) then
                if device then return nil,'ambiguous_partition' end
                device='/dev/'..name
                local sectors=tonumber(fs.readfile('/sys/class/block/'..name..'/size') or '')
                partition_size=sectors and sectors*512
            end
        end
    end
    local st=device and fs.stat(device)
    if not st or st.type~='blk' then return nil,'missing_partition' end
    if not partition_size or partition_size<3*M.block or partition_size%512~=0 then return nil,'invalid_partition_size' end
    return {device=device,size=partition_size}
end
function M.read()
    local part,err=M.partition()
    if not part then return nil,err end
    local fs=require('nixio.fs')
    -- An interrupted optional restore must pass a full-partition check before
    -- any factory consumer can use partially written identity or credentials.
    if fs.access('/etc/39wrt-raw1-restore/pending.json') then
        return nil,'restore_pending'
    end
    local f=io.open(part.device,'rb')
    if not f then return nil,'unreadable_partition' end
    local value,err,_,location=M.decode(function(offset,size)
        if not f:seek('set',offset) then return nil end
        return f:read(size)
    end,part.size)
    f:close();return value,err,location
end
function M.identity()
    local fs=require('nixio.fs')
    local path=M.runtime..'/DeviceInfo'
    local st=fs.lstat(path)
    if not st or st.type~='reg' or st.uid~=0 or st.size>1024 then return nil end
    local v=fields(fs.readfile(path))
    if not v or v.Manufacturer~='SoftBank' or v.Model~='A775' or not v.SN or #v.SN~=14 or not v.SN:match('^%d+$') or not v.MAC or #v.MAC~=12 or not v.MAC:match('^%x+$') then return nil end
    return {sn=v.SN,mac=v.MAC}
end
-- A stale receipt cannot turn an uninitialized shadow into a valid login.
-- Preserve every existing hash (including !<hash> from passwd -l).
function M.seed_action(current,rom,completed,marker,password_matches)
    if (rom=='!' or rom=='') and (current=='!' or current=='') then return 'seed' end
    if marker then return 'preserve' end
    if completed then return 'preserve' end
    if password_matches then return 'record' end
    return 'preserve'
end
-- Fixed roles, independent of interface enumeration/hotplug order. Linux
-- bridge and its Ethernet parent intentionally share the label MAC; separate
-- endpoint roles use stable locally-administered unicast addresses.
function M.mac_plan(identity, sha, reserved)
    local base=identity.mac:upper()
    assert(#base==12 and base:match('^%x+$'))
    local used={};for _,v in ipairs(reserved or {}) do local m=M.mac(v);if m then used[m]=true end end
    used[base]=true
    local function colon(s) return (s:gsub('(..)','%1:'):sub(1,-2)) end
    local plan={}
    -- lan1/lan2 are VLAN children of eth0 on Air6, not separate controllers.
    for _,name in ipairs({'eth0','br-lan','lan1','lan2'}) do plan[#plan+1]={name=name,address=colon(base)} end
    for _,name in ipairs({'eth1','rndis0','ncm0','ecm0','rndis0-host','ncm0-host','ecm0-host'}) do
        local address
        for attempt=0,255 do
            local h=sha('39wrt-air6-mac-v1\0'..identity.sn..'\0'..base..'\0'..name..'\0'..attempt):upper()
            local first=tonumber(h:sub(1,2),16)
            local candidate=string.format('%02X',first-first%4+2)..h:sub(3,12)
            if not used[candidate] then address=candidate;used[candidate]=true;break end
        end
        assert(address,'MAC allocation exhausted')
        plan[#plan+1]={name=name,address=colon(address)}
    end
    return plan
end
return M
