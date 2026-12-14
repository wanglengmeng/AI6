-- SPDX-License-Identifier: MIT
-- Recovery accepts complete redundant images, not the single-copy fallback
-- used by the read-only factory reader during normal boot.
local M={size=2097152,block=0x40000,magic='HEAD-5AA5-5BB5'}
function M.validate(data,factory)
    if type(data)~='string' or #data~=M.size then return nil end
    local value=factory.decode(function(o,len)return data:sub(o+1,o+len) end,#data)
    if not value or value.model~='A775' then return nil end
    local found
    for slot=0,2 do
        local text=data:sub(slot*M.block+1,slot*M.block+4096):match('^(.-)%z')
        if text and text:sub(1,#M.magic+1)==M.magic..'\n' then
            local entries={}
            for line in (text:sub(#M.magic+2)..'\n'):gmatch('([^\n]+)\n') do
                local key,v=line:match('^([%w_%.]+)=(.*)$')
                if not key or entries[key] and key~='000NULL000' then return nil end
                entries[key]=v
            end
            local start=tonumber(entries.start_block)
            if not start or start%1~=0 or start<0 or start>1 or slot~=start and slot~=start+1 then return nil end
            if found and found~=text then return nil end
            found=text
            local other=slot==start and start+1 or start
            if data:sub(other*M.block+1,other*M.block+4096):match('^(.-)%z')~=text then return nil end
            if not entries['system.info'] then return nil end
            local used={[start]=true,[start+1]=true}
            for key,entry in pairs(entries) do
                if key~='start_block' and key~='000NULL000' then
                    local index,length=entry:match('^(%d+),(%d+)$')
                    index,length=tonumber(index),tonumber(length)
                    if not index or not length or length<1 or length>M.block or index<start+2
                        or (index+1)*M.block+length>#data or used[index] or used[index+1] then return nil end
                    used[index],used[index+1]=true,true
                    local a=data:sub(index*M.block+1,index*M.block+length)
                    local b=data:sub((index+1)*M.block+1,(index+1)*M.block+length)
                    if a~=b then return nil end
                end
            end
        end
    end
    return found and value or nil
end
-- Invalidate every possible directory first. Write and sync the complete
-- payload with directory magic withheld, then commit the magic last. A reset
-- that removes overlay metadata cannot accept a half-written new payload.
function M.write(n,path,data)
    local f=n.open(path,'r+')
    if not f then return false end
    local zero=string.rep('\0',#M.magic);local masked=data;local headers={}
    for slot=0,2 do
        local offset=slot*M.block
        if data:sub(offset+1,offset+#M.magic)==M.magic then
            headers[#headers+1]=offset
            masked=masked:sub(1,offset)..zero..masked:sub(offset+#M.magic+1)
        end
        if not f:seek(offset,'set') or not f:writeall(zero) then f:close();return false end
    end
    local ok=f:sync() and f:seek(0,'set') and f:writeall(masked) and f:sync()
    if ok then
        ok=f:seek(0,'set') and f:readall(M.size)==masked
        -- Commit the backup directory first and the primary directory last.
        for i=#headers,1,-1 do
            if ok then ok=f:seek(headers[i],'set') and f:writeall(M.magic) and f:sync() end
        end
    end
    f:close()
    if not ok then return false end
    local r=n.open(path,'r');if not r then return false end
    local actual=r:readall(M.size);r:close();return actual==data
end
return M
