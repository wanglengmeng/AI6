-- SPDX-License-Identifier: MIT
-- Readback policy; dependencies are injected for deterministic driver fixtures.
local M={}
function M.hostapd_status(name, env)
    if type(name)~='string' or not name:match('^[%w_%-]+$') then return false,'' end
    local base='/var/run/hostapd'
    local sockets=env.sockets and env.sockets() or {}
    local seen,candidates={},{}
    local function add(v)
        if v==name or v:match('^'..name:gsub('([%-])','%%%1')..'_link%d+$') then
            if not seen[v] then candidates[#candidates+1]=v;seen[v]=true end
        end
    end
    for _,v in ipairs(sockets) do add(v) end
    table.sort(candidates,function(a,b) if a==b then return false elseif a==name then return true elseif b==name then return false end; return a<b end)
    local function status(...)
        local ok,s=env.run(3,'/usr/sbin/hostapd_cli','-p',base,...)
        return ok and ('\n'..s..'\n'):match('\nstate=[A-Z_]+[\r\n]')~=nil,s
    end
    for _,v in ipairs(candidates) do
        local ok,s=status('-i',v,'status');if ok then return true,s end
    end
    local global=false;for _,v in ipairs(sockets) do if v=='global' then global=true end end
    if global then
        local ok,s=status('-i','global','raw','IFNAME='..name,'STATUS')
        if ok then return true,s end
        local listed,list=env.run(3,'/usr/sbin/hostapd_cli','-p',base,'-i','global','raw','INTERFACES')
        if listed then
            for v in list:gmatch('[^\r\n]+') do add(v) end
            for _,v in ipairs(candidates) do
                if v~=name then
                    ok,s=status('-i','global','raw','IFNAME='..v,'STATUS')
                    if ok then return true,s end
                end
            end
        end
    end
    -- Interface UP and historical packet counters are not proof of a live BSS.
    return false,''
end
function M.verify(d, env, air6)
    local read,run,runtime_countries=env.read,env.run,env.runtime_countries
    local model=env.model
    -- Check the driver-consumed configuration and the running AP, not merely UCI.
    if read('/etc/config/wireless_applied')~=read('/etc/config/wireless') then return false,'applied_snapshot_mismatch' end
    local profiles=env.profiles
    if not profiles then return false,'profiles_unavailable' end
    local actual_countries=runtime_countries(d)
    local pending, cac_remaining
    for name,r in pairs(d.radios) do
        if r.country and r.country~='' and actual_countries[name]~=r.country then return false,'country_mismatch' end
    end
    for name,a in pairs(d.aps) do
        local path=profiles[a.device:gsub('_','.')]
        local dat=path and read(path) or ''
        local function dv(key) return ('\n'..dat):match('\n'..key..'=([^\n]*)') end
        if a.radio.txpower and a.radio.txpower~='' and tonumber(dv('TxPower'))~=tonumber(a.radio.txpower) then return false,'power_mismatch' end
        if a.radio.country and a.radio.country~='' and dv('CountryCode')~=a.radio.country then return false,'profile_country_mismatch' end
        local groups={}; for v in ((dv('MldGroup') or '0')..';'):gmatch('(.-);') do groups[#groups+1]=v end
        local grouped=false
        for _,g in ipairs(d.all_groups) do if g.config.disabled~='1' then for _,member in ipairs(g.members) do if member==name then grouped=true end end end end
        if grouped~=(tonumber(groups[tonumber(name:match('%d+$'))+1] or '0')~=0) then return false,'mlo_membership_mismatch' end
        local enabled=a.radio.disabled~='1' and a.iface.disabled~='1'
        local flags=tonumber(read('/sys/class/net/'..name..'/flags')) or 0
        if (flags%2==1)~=enabled then return false,'interface_state_mismatch' end
        if enabled then
            local ok,s=(env.hostapd_status or function(v)return M.hostapd_status(v,env)end)(name)
            local effective=model.effective(d,name)
            local ssid=('\n'..s..'\n'):match('\nssid%[0%]=([^\r\n]*)') or ('\n'..s..'\n'):match('\nssid=([^\r\n]*)')
            if not ok or ssid~=effective.ssid then return false,'ssid_mismatch' end
            local state=('\n'..s..'\n'):match('\nstate=([^\r\n]+)')
            if state~='ENABLED' then
                if state=='DFS' and (a.band=='5g' or a.radio.band=='5G') then
                    local total=tonumber(('\n'..s..'\n'):match('\ncac_time_seconds=(%d+)'))
                    local left=tonumber(('\n'..s..'\n'):match('\ncac_time_left_seconds=(%d+)'))
                    if not total or total<1 or total>600 or not left or left>total then return false,'ap_not_ready' end
                    pending='dfs_cac_pending';cac_remaining=math.max(cac_remaining or 0,left)
                elseif state=='ACS' or state=='HT_SCAN' then
                    pending=pending or 'ap_starting'
                else return false,'ap_not_ready' end
            end
            local cfg=read('/var/run/hostapd/hostapd-'..name..'.conf')
            local function val(k) return ('\n'..cfg):match('\n'..k..'=([^\n]*)') end
            if val('ssid')~=effective.ssid or val('ignore_broadcast_ssid')~=(effective.hidden or '0') or val('ap_isolate')~=(effective.isolate or '0') then return false,'ap_settings_mismatch' end
            local e=model.encryption(effective.encryption); local km=val('wpa_key_mgmt') or ''
            if effective.ieee80211w and val('ieee80211w')~=effective.ieee80211w and effective.ieee80211w~='0' then return false,'pmf_mismatch' end
            if e=='psk-mixed' and val('wpa')~='3' or e=='psk2' and val('wpa')~='2' then return false,'wpa_version_mismatch' end
            local channel=a.radio.channel or 'auto'
            if channel~='auto' and channel~='0' and not ('\n'..s..'\n'):find('\nchannel='..channel..'\n',1,true) then return false,'channel_mismatch' end
            if e=='owe' and not km:find('OWE',1,true) or e=='sae' and not km:find('SAE',1,true) or e=='none' and (val('wpa') or '0')~='0' then return false,'key_management_mismatch' end
            if e=='sae-mixed' and (not km:find('SAE',1,true) or not km:find('WPA-PSK',1,true)) then return false,'mixed_key_management_mismatch' end
            if (e=='psk2' or e=='psk-mixed') and not km:find('WPA-PSK',1,true) then return false,'psk_key_management_mismatch' end
        end
    end
    if pending then return false,pending,cac_remaining end
    return true
end
return M
