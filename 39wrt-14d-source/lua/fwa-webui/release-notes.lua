-- SPDX-License-Identifier: MIT
-- Uploaded notes are inert UTF-8 text. Never execute Markdown or archive names.
local fs,json=require('nixio.fs'),require('luci.jsonc')
local M={}
M.limit=65536
local allowed={['update.md']='default',['update.zh-CN.md']='zh-CN',['update.en.md']='en',['update.ja.md']='ja'}
function M.entries(listing)
    local files,bytes,count={},0,0
    for line in listing:gmatch('[^\r\n]+') do
        local size,name=line:match('^%s*(%d+)%s+%d%d%d%d%-%d%d%-%d%d%s+%d%d:%d%d%s+(.+)$')
        if not size then size,name=line:match('^%s*(%d+)%s+%d%d%-%d%d%-%d%d%d%d%s+%d%d:%d%d%s+(.+)$') end
        if size then
            size=tonumber(size)
            assert((name=='sysupgrade.bin' or name=='manifest.json' or allowed[name]) and not files[name],'archive_entry')
            assert(size>0 and (name=='sysupgrade.bin' and size<=268435456 or name~='sysupgrade.bin' and size<=M.limit),'archive_size')
            files[name]=size;bytes=bytes+size;count=count+1
        end
    end
    assert(files['sysupgrade.bin'] and count<=6,'archive_firmware')
    return files,bytes
end
function M.locale(name) return allowed[name] end
function M.text(value)
    return type(value)=='string' and #value>0 and #value<=M.limit and not value:find('[%z\1-\8\11\12\14-\31]')
end
local function load(path)
    local st=fs.lstat(path)
    if not st or st.type~='reg' or st.size>1048576 then return nil end
    local data=json.parse(fs.readfile(path) or '')
    if type(data)~='table' or data.version~=1 or type(data.notes)~='table' then return nil end
    local notes={};for _,locale in ipairs({'zh-CN','en','ja','default'}) do
        if M.text(data.notes[locale]) then notes[locale]=data.notes[locale] end
    end
    return next(notes) and notes or nil,data
end
function M.current()
    local target=(fs.readfile('/etc/vendor_info') or ''):match('SUBTARGET=([^%s]+)')
    local notes,data=load('/39wrt_info/release-notes.json')
    if notes and data.target==target then return notes end
    return load('/usr/share/39wrt-release-notes/current.json')
end
return M
