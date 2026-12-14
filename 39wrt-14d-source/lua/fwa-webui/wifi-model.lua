-- SPDX-License-Identifier: MIT
-- Pure configuration policy. No model names, commands, or implicit AP creation.
local M = {}
local labels = {['2g']='2.4 GHz', ['5g']='5 GHz', ['6g']='6 GHz'}
local primary = {['2g']='ra0', ['5g']='rai0', ['6g']='rax0'}
local all = {none=true, owe=true, psk2=true, ['psk-mixed']=true, sae=true, ['sae-mixed']=true}
local secure = {owe=true, sae=true}
local united = {owe=true, sae=true}
local encodings = {none='none', owe='owe', psk2='psk2+ccmp', ['psk-mixed']='psk-mixed+tkip+ccmp', sae='sae+ccmp', ['sae-mixed']='sae-mixed'}
function M.band(name)
    if type(name) ~= 'string' then return end
    if name:match('^ra%d+$') then return '2g' end
    if name:match('^rai%d+$') then return '5g' end
    if name:match('^rax%d+$') then return '6g' end
end
function M.encryption(value) return (value or ''):match('^([^+]+)') end
local function words(s) local t={}; for v in (type(s)=='table' and table.concat(s,' ') or s or ''):gmatch('%S+') do t[#t+1]=v end; return t end
local function check(v, message) if not v then error(message,0) end; return v end
local function bool(v) return v ~= '1' end
function M.discover(sections, interfaces, eht)
    local out={bands={}, aps={}, radios={}, groups={}, all_groups={}, mode='independent', primary={}, sections=sections}
    local byband={}
    for _,name in ipairs(interfaces) do
        local band=M.band(name)
        if band then
            local b=byband[band] or {id=band,label=labels[band],interfaces={},primary=nil}
            byband[band]=b; b.interfaces[#b.interfaces+1]=name
            local iface=sections[name]
            if not iface then
                for _,s in pairs(sections) do if s['.type']=='wifi-iface' and s.ifname==name then iface=s; break end end
            end
            local dev=iface and sections[iface.device]
            if iface and iface.mode=='ap' and dev and dev['.type']=='wifi-device' and dev.type=='mtkwifi' then
                out.aps[name]={name=name,band=band,section=iface['.name'],device=iface.device,iface=iface,radio=dev}
                out.radios[iface.device]=dev
                if name==primary[band] then b.primary=name; out.primary[#out.primary+1]=name end
            end
        end
    end
    for _,band in ipairs({'2g','5g','6g'}) do
        local b=byband[band]
        if b then
            table.sort(b.interfaces,function(a,b) return tonumber(a:match('%d+$'))<tonumber(b:match('%d+$')) end)
            b.configurable=false; for _,name in ipairs(b.interfaces) do if out.aps[name] then b.configurable=true end end
            out.bands[#out.bands+1]=b
        end
    end
    table.sort(out.primary)
    out.unified_supported=#out.primary>=2
    out.mlo_eligible={}
    for _,name in ipairs(out.primary) do
        local a=out.aps[name]
        if eht[name] and (a.radio.htmode or ''):match('^EHT') then out.mlo_eligible[#out.mlo_eligible+1]=name end
    end
    out.mlo_supported=#out.mlo_eligible>=2
    for _,s in pairs(sections) do
        if s['.type']=='wifi-mld' and s.mode=='ap' then
            local g={section=s['.name'],members=words(s.iface),config=s,managed=true,overlap=false}
            for _,name in ipairs(g.members) do
                if name==primary[M.band(name)] and out.aps[name] then g.overlap=true else g.managed=false end
            end
            out.all_groups[#out.all_groups+1]=g
            if g.overlap then
                out.groups[#out.groups+1]=g
                if s.disabled~='1' then out.mode='mlo'; out.active=g end
                if not g.managed then out.conflict=true end
            end
        end
    end
    if out.mode~='mlo' and sections.fwa_wifi and sections.fwa_wifi.mode=='unified' then out.mode='unified' end
    out.members=out.mode=='mlo' and out.active.members or out.mode=='unified' and out.primary or {}
    out.available=#out.bands>0
    return out
end
function M.linked(d,name)
    if d.mode=='unified' then return true end
    local a=d.aps[name]
    for _,member in ipairs(d.members or {}) do
        if a and d.aps[member] and a.device==d.aps[member].device then return true end
    end
    return false
end
function M.effective(d, name)
    local a=check(d.aps[name], '该接口暂不支持配置')
    local s={}; for k,v in pairs(a.iface) do s[k]=v end
    for _,g in ipairs(d.all_groups) do
        if g.config.disabled~='1' then
            for _,n in ipairs(g.members) do if n==name then
                -- Credentials belong to the active group as a pair: a group
                -- key must not inherit an obsolete member SAE password.
                if g.config.key~=nil or g.config.sae_password~=nil then
                    s.key=g.config.key; s.sae_password=g.config.sae_password
                end
                for _,k in ipairs({'ssid','encryption','ieee80211w','hidden','isolate'}) do
                    if g.config[k]~=nil then s[k]=g.config[k] end
                end
            end end
        end
    end
    return s
end
local function saved_password(s)
    local e=M.encryption(s.encryption)
    if e=='none' or e=='owe' then return '' end
    local key=(e=='sae' or e=='sae-mixed') and s.sae_password or nil
    if type(key)~='string' or #key==0 then key=s.key end
    return type(key)=='string' and key or ''
end
-- Called only by the authenticated, on-demand password endpoint. Ordinary
-- configuration responses contain presence information, never the secret.
function M.password(d,name) return saved_password(M.effective(d,name)) end
function M.config(d,name)
    local a=check(d.aps[name],'该接口暂不支持配置'); local s=M.effective(d,name)
    return {interface=name,band=a.band,enabled=bool(a.radio.disabled),ap_enabled=bool(a.iface.disabled),
        broadcast=bool(s.hidden),ssid=s.ssid or '',encryption=M.encryption(s.encryption),
        has_password=#saved_password(s)>0,txpower=tonumber(a.radio.txpower),
        isolation=s.isolate=='1',channel=a.radio.channel or 'auto',country=a.radio.country or '',
        linked=M.linked(d,name)}
end
local function text(v, min, max)
    return type(v)=='string' and #v>=min and #v<=max and not v:find('[%z\1-\31\127]')
end
function M.plan(d,p,channels,countries)
    check(type(p)=='table','无效请求')
    local updates={}
    local function set(s,k,v) updates[#updates+1]={section=s,option=k,value=v} end
    local function radio(a, values)
        if values.enabled~=nil then check(type(values.enabled)=='boolean','无效的 Wi-Fi 开关'); set(a.device,'disabled',values.enabled and '0' or '1') end
        if values.txpower~=nil then
            check(values.txpower==25 or values.txpower==50 or values.txpower==75 or values.txpower==100,'无效的发射功率')
            set(a.device,'txpower',tostring(values.txpower)); set(a.device,'percentag_enable','1')
        end
        if values.channel~=nil then
            local valid=values.channel=='auto'
            for _,v in ipairs(channels[a.name] or {}) do if tostring(v.channel)==values.channel then valid=true end end
            check(valid,'信道已不可用，请刷新后重选'); set(a.device,'channel',values.channel)
        end
    end
    local function security(section,values,allowed,old,force)
        local e=force or values.encryption
        check(allowed[e], '此频段或模式不支持所选加密方式')
        check(text(values.ssid,1,32),'SSID 必须为 1–32 字节，且不能含控制字符')
        check(type(values.broadcast)=='boolean' and type(values.isolation)=='boolean','无效的开关设置')
        local key=values.password
        if key==nil then key=saved_password(old) end
        if e~='none' and e~='owe' then
            check(text(key,8,63) or (e=='psk2' or e=='psk-mixed') and type(key)=='string' and #key==64 and key:match('^%x+$'),'密码需为 8–63 字节；WPA2 也支持 64 位十六进制密钥')
        else key=nil end
        set(section,'ssid',values.ssid); set(section,'encryption',e=='sae' and d.sae_encoding or encodings[e]); set(section,'key',key)
        set(section,'sae_password',nil); set(section,'hidden',values.broadcast and '0' or '1')
        set(section,'isolate',values.isolation and '1' or '0')
        set(section,'ieee80211w',(e=='owe' or e=='sae') and '2' or e=='sae-mixed' and '1' or '0')
        set(section,'pmf_sha256','0'); set(section,'wps_state','0'); set(section,'owetrante',nil)
    end
    if p.kind=='radio' then
        check(type(p.enabled)=='boolean','无效的 Wi-Fi 开关')
        if p.interface=='all' then
            for name in pairs(d.radios) do set(name,'disabled',p.enabled and '0' or '1') end
        else
            check(not M.linked(d,p.interface),'多频合一或 MLO 模式不允许单独开关频段')
            local a=check(d.aps[p.interface],'无线接口不存在')
            radio(a,{enabled=p.enabled})
            if p.enabled then set(a.section,'disabled','0') end
        end
    elseif p.kind=='band' then
        local a=check(d.aps[p.interface],'接口已不存在，请刷新')
        check(not M.linked(d,p.interface),'网络正在联动，请使用统一配置页')
        for _,g in ipairs(d.all_groups) do
            if g.config.disabled~='1' then for _,name in ipairs(g.members) do
                check(name~=p.interface,'该 AP 属于 MLO 组，请先解除联动')
            end end
        end
        local values=check(p.values,'缺少配置')
        security(a.section,values,a.band=='6g' and secure or all,M.effective(d,a.name))
        radio(a,values)
        -- Turning a radio back on also re-enables the selected AP only.
        if values.enabled then set(a.section,'disabled','0') end
    elseif p.kind=='mode' then
        check(p.mode=='independent' or p.mode=='unified' or p.mode=='mlo','无效的工作模式')
        check(not d.conflict,'现有 MLO 组包含其他 AP，请先在原配置中解除这些成员')
        if p.mode~='independent' then
            check(d.unified_supported,'至少需要两个实际存在的 0 号 AP 接口')
            check(p.mode~='mlo' or d.mlo_supported,'当前无线驱动或射频模式不支持 MLO')
        end
        local members=d.primary
        if p.mode=='mlo' then
            members=p.members or d.mlo_eligible
            check(type(members)=='table' and #members>=2 and #members<=#d.mlo_eligible,'请选择至少两个支持 MLO 的频段')
            local eligible,seen={},{}
            for _,name in ipairs(d.mlo_eligible) do eligible[name]=true end
            for k,name in pairs(members) do
                check(type(k)=='number' and k%1==0 and k>=1 and k<=#members and eligible[name] and not seen[name],'MLO 频段组合无效')
                seen[name]=true
            end
            local ordered={};for _,name in ipairs(d.mlo_eligible) do if seen[name] then ordered[#ordered+1]=name end end;members=ordered
        end
        -- Copy the effective MLO settings before disabling its overlay.
        if d.active then
            for _,name in ipairs(d.active.members) do
                local a=d.aps[name]; local s=M.effective(d,name)
                for _,k in ipairs({'ssid','encryption','key','sae_password','ieee80211w','hidden','isolate'}) do set(a.section,k,s[k]) end
            end
        end
        for _,g in ipairs(d.groups) do set(g.section,'disabled','1') end
        if p.mode~='independent' then
            check(p.radios==nil,'联动模式不支持独立射频设置')
            local values=check(p.values,'缺少统一网络设置')
            local source=p.source_interface or d.primary[1]
            check(d.aps[source] and source==primary[d.aps[source].band],'统一网络来源无效')
            local old=M.effective(d,source)
            local allowed=p.mode=='mlo' and secure or united
            check(allowed[values.encryption],'此模式不支持所选加密方式')
            local shared={ssid=values.ssid,encryption=values.encryption,password=values.password,
                broadcast=old.hidden~='1',isolation=old.isolate=='1'}
            check(values.broadcast==nil and values.isolation==nil and values.channel==nil and values.enabled==nil,'联动模式仅支持 SSID、加密、密码和统一功率')
            for _,name in ipairs(members) do
                local a=d.aps[name]
                local e=values.encryption
                security(a.section,shared,allowed,old,e)
                radio(a,{enabled=true,txpower=check(p.txpower,'缺少统一发射功率'),channel='auto'})
                set(a.section,'disabled','0')
            end
            if p.mode=='mlo' then
                local section=d.active and d.active.section or d.groups[1] and d.groups[1].section or 'fwa_mld'
                check(not d.sections[section] or d.sections[section]['.type']=='wifi-mld','MLO 配置名称冲突')
                set(section,nil,'wifi-mld'); set(section,'mode','ap'); set(section,'disabled','0')
                set(section,'iface',table.concat(members,' ')); set(section,'eml_mode','emlsr')
                security(section,shared,secure,old)
            end
        end
        check(not d.sections.fwa_wifi or d.sections.fwa_wifi['.type']=='wifi-settings','Wi-Fi 配置名称冲突')
        set('fwa_wifi',nil,'wifi-settings'); set('fwa_wifi','mode',p.mode)
    else error('未知配置操作',0) end
    check(#updates>0,'没有可配置的无线接口')
    return updates
end
return M
