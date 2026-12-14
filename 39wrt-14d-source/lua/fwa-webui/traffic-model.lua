-- SPDX-License-Identifier: MIT
-- Quota state machine. All effects are injected; no modem library, shell, or
-- board identity is used to decide whether accounting/enforcement is enabled.
local M={MAX=9007199254740991, GB=1000000000}
local function clone(v)
    if type(v)~='table' then return v end
    local t={};for k,x in pairs(v) do t[k]=clone(x) end;return t
end
local function integer(v,lo,hi) return type(v)=='number' and v==math.floor(v) and v>=lo and v<=hi end
local function keys(t,allowed)
    if type(t)~='table' then return false end
    for k in pairs(t) do if not allowed[k] then return false end end;return true
end
local cfgkeys={enabled=true,plan_type=true,limit_bytes=true,warn_bytes=true,alert_phone=true,sms_lang=true}
function M.config_valid(c)
    if not keys(c,cfgkeys) or type(c.enabled)~='boolean' or (c.plan_type~='monthly' and c.plan_type~='one_time') then return false end
    if not integer(c.limit_bytes,1,M.MAX) or not integer(c.warn_bytes,1,c.limit_bytes) then return false end
    if type(c.alert_phone)~='string' or (c.alert_phone~='' and (not c.alert_phone:match('^%+?%d+$') or #c.alert_phone<3 or #c.alert_phone>20)) then return false end
    return c.sms_lang=='zh-CN' or c.sms_lang=='ja' or c.sms_lang=='en'
end
function M.defaults() return {enabled=false,plan_type='monthly',limit_bytes=100*M.GB,warn_bytes=80*M.GB,alert_phone='',sms_lang='zh-CN'} end
function M.device_name(vendor,model)
    vendor=type(vendor)=='string' and vendor or '';model=type(model)=='string' and model or ''
    vendor=vendor:gsub('[%c]',''):sub(1,64);model=model:gsub('[%c]',''):sub(1,96)
    if vendor~='' and model:sub(1,#vendor):lower()==vendor:lower() and model:sub(#vendor+1,#vendor+1):match('[%s%-]') then model=model:sub(#vendor+1):gsub('^[%s%-]+','') end
    if vendor=='' then return model~='' and model or '39Wrt' end
    return model~='' and vendor..'-'..model or vendor
end
function M.sms(lang,name,used,now)
    local amount=string.format('%.2f',used/M.GB)
    if lang=='en' then return 'As of '..os.date('%Y-%m-%d %H:%M',now)..', your '..name..' has used a total of '..amount..' GB of cellular data. Please manage your data usage to avoid unnecessary charges.' end
    if lang=='ja' then return os.date('%Y年%m月%d日 %H時%M分',now)..'現在、お使いの '..name..' のモバイルデータ通信量は累計 '..amount..' GB に達しました。不要な超過料金を防ぐため、データ使用量の管理にご注意ください。' end
    return '截至'..os.date('%Y年%m月%d日 %H时%M分',now)..'，您的 '..name..' 蜂窝流量已累计消耗 '..amount..' GB，请注意使用量管理避免造成不必要的费用支出。'
end
function M.new(d,s,config)
    local self={d=d,available=false,clock_ready=false,storage_ok=true,error='',last_save=0,last_bytes=0}
    if s then
        if s.schema_version~=1 or not M.config_valid(s.config) or not integer(s.used_bytes,0,M.MAX) or not integer(s.revision,1,M.MAX) or not integer(s.last_modem_bytes,0,M.MAX) or type(s.last_boot_id)~='string' or type(s.active_cycle_key)~='string' then return nil,'流量记录损坏' end
        if not integer(s.last_saved_epoch or 0,0,M.MAX) or not (s.active_cycle_key=='' or s.active_cycle_key:match('^%d%d%d%d%-%d%d$')) then return nil,'流量记录损坏' end
        if s.warning and (type(s.warning)~='table' or type(s.warning.status)~='string' or (s.warning.status=='pending' and ((type(s.warning.deadline)~='number' or s.warning.deadline<0 or s.warning.deadline>M.MAX) or type(s.warning.runtime_boot)~='string' or type(s.warning.phone)~='string' or type(s.warning.body)~='string'))) then return nil,'流量记录损坏' end
        if s.control and (type(s.control)~='table' or type(s.control.id)~='string' or (s.control.value~=0 and s.control.value~=1) or type(s.control.before_owner)~='string') then return nil,'流量记录损坏' end
        if not integer(s.unassigned_bytes or 0,0,s.used_bytes) then return nil,'流量记录损坏' end
        s=clone(s)
    else
        s={schema_version=1,revision=1,config=clone(config or M.defaults()),used_bytes=0,last_boot_id='',last_modem_bytes=0,active_cycle_key='',last_saved_epoch=0}
        if not M.config_valid(s.config) then return nil,'流量配置无效' end
    end
    s.unassigned_bytes=s.unassigned_bytes or 0
    self.s=s;self.last_bytes=s.used_bytes
    local function used() return s.used_bytes end
    local function save()
        -- An unsynchronised future boot clock must never poison the durable
        -- lower bound and suppress all later month changes after NTP corrects it.
        if self.clock_ready then s.last_saved_epoch=math.max(s.last_saved_epoch or 0,self.trusted_epoch or 0) end
        self.storage_ok=d.save(clone(s))==true
        if self.storage_ok then self.last_save=d.mono();self.last_bytes=s.used_bytes end
        return self.storage_ok
    end
    self.save=save
    local function reset_warning()
        -- A new calibration below the warning threshold permits one new alert.
        s.warning=nil
    end
    local function release()
        if s.owner then s.restore=true end
    end
    local function new_period(key)
        -- Keep bytes collected without a trustworthy calendar. Their exact
        -- month cannot be recovered; conservatively charge the verified month.
        if s.control and s.control.value==1 then s.restore=true end
        s.used_bytes=s.unassigned_bytes;s.active_cycle_key=key;reset_warning();s.override=false;release();s.revision=s.revision+1
    end
    function self.snapshot(public)
        local c=s.config;local cutoff=s.cutoff==true
        local u={enabled=c.enabled,plan_type=c.plan_type,used_bytes=used(),limit_bytes=c.limit_bytes,warn_bytes=c.warn_bytes,remaining_bytes=math.max(0,c.limit_bytes-used()),cutoff_active=cutoff,
            stage=(cutoff or used()>=c.limit_bytes) and 'cutoff' or used()>=c.warn_bytes and 'warning' or 'normal'}
        if public then return u end
        u.unassigned_bytes=s.unassigned_bytes;u.available=self.available;u.estimated=true;u.source='modem_mac_estimate';u.clock_ready=self.clock_ready;u.storage_ok=self.storage_ok
        u.override_active=s.override==true;u.pending=s.control~=nil or s.restore==true
        u.warning_status=s.warning and s.warning.status or 'none';u.error=self.error
        return {revision=s.revision,config=clone(c),usage=u,reset_policy=c.plan_type=='monthly' and 'monthly_day1_0001' or 'none'}
    end
    function self.request(method,p)
        if method=='traffic.get' then return self.snapshot() end
        if not self.storage_ok then return nil,'流量存储不可用' end
        if type(p)~='table' or p.revision~=s.revision then return nil,'设置已变化，请刷新后重试',-32011 end
        if s.control then return nil,'正在切换蜂窝网络，请稍后重试' end
        local before=clone(s)
        if method=='traffic.config.set' then
            if not keys(p,{revision=true,config=true}) or not M.config_valid(p.config) then return nil,'流量配置无效' end
            local old=s.config;s.config=clone(p.config)
            if s.config.plan_type~=old.plan_type then s.active_cycle_key='';s.unassigned_bytes=0 end
            if not s.config.enabled then s.unassigned_bytes=0 end
            if used()<s.config.warn_bytes then reset_warning() end
            if not s.config.enabled or used()<s.config.limit_bytes then release() end
            if old.enabled~=s.config.enabled or old.limit_bytes~=s.config.limit_bytes or old.plan_type~=s.config.plan_type then s.override=false end
        elseif method=='traffic.calibrate' then
            if not s.config.enabled then return nil,'请先启用流量限制' end
            if not keys(p,{revision=true,mode=true,bytes=true}) then return nil,'校准数值无效' end
            local n=p.mode=='reset' and 0 or p.bytes
            if (p.mode~='reset' and p.mode~='used' and p.mode~='remaining') or not integer(n,0,s.config.limit_bytes) then return nil,'校准数值无效' end
            s.used_bytes=p.mode=='remaining' and s.config.limit_bytes-n or n
            s.unassigned_bytes=0
            if used()<s.config.warn_bytes then reset_warning() end
            s.override=false;if used()<s.config.limit_bytes then release() end
        elseif method=='traffic.resume' then
            if not keys(p,{revision=true}) or not s.owner then return nil,'当前没有流量限制触发的断网' end
            -- Explicit resume suspends the current limit until next period,
            -- calibration, limit change, or disable/re-enable. Never recut off
            -- immediately while the user is trying to top up their plan.
            s.override=true;release()
        else return nil,'未知操作',-32601 end
        s.revision=s.revision+1
        if not save() then s=before;self.s=s;return nil,'流量存储不可用' end
        if d.project then d.project(s.config,s.revision) end
        return self.snapshot()
    end
    local function clear_owner()
        s.owner=nil;s.cutoff=false;s.restore=false;s.control=nil
    end
    local function control(airplane)
        local op=s.control
        -- A monthly cutoff must never strand an uncalibrated boot before it
        -- can discover that a new billing period has started. Resume remains
        -- available, and already submitted operations retain their identity.
        local enforce=s.config.plan_type~='monthly' or self.clock_ready
        if op and op.value==1 and not enforce then return end
        if op then
            if airplane and airplane.request_id==op.id then
                if not airplane.pending and airplane.verified and airplane.value==op.value then
                    if op.value==1 then s.owner=op.id;s.cutoff=true;s.control=nil
                    else clear_owner() end
                    self.error='';save();return
                end
                if not airplane.pending and (airplane.operation_failed or (airplane.verified and airplane.value~=op.value)) then
                    -- A failed resume still belongs to quota enforcement. The
                    -- shared control service retained this newer request ID,
                    -- so move our ownership forward instead of mistaking the
                    -- failed restore for a later manual airplane action.
                    if op.value==0 and s.owner then s.owner=op.id;s.cutoff=true end
                    s.control=nil;self.error='蜂窝网络切换失败';self.retry_at=d.mono()+30;save();return
                end
            elseif airplane and airplane.request_id~=op.before_owner and airplane.request_id~='' then
                -- A later explicit user action wins even if it sets the same value.
                clear_owner();s.override=true;save();return
            end
            if d.mono()-(self.control_started or d.mono())>30 then
                self.error='蜂窝网络切换失败';self.retry_at=d.mono()+30
                -- Retain the durable intent for readback after a delayed response.
            end
            if not airplane or airplane.pending or (self.retry_at and d.mono()<self.retry_at) then return end
            if airplane.request_id==op.id then return end
            local r=d.rpc('signal','cellular.controls.set',{key='airplane',value=op.value,request_id=op.id,expected_revision=airplane.revision})
            if not r then self.error='蜂窝网络切换失败';self.retry_at=d.mono()+5 end
            return
        end
        if not airplane or not airplane.verified then
            if s.restore or (enforce and s.config.enabled and not s.override and used()>=s.config.limit_bytes and not s.cutoff and (not s.warning or s.warning.status~='pending')) then self.error='蜂窝控制暂不可用' end
            return
        end
        if airplane.pending then return end
        if s.owner and (airplane.request_id~=s.owner or airplane.value~=1) then clear_owner();s.override=true;save();return end
        local value
        if s.restore and s.owner then value=0
        elseif enforce and s.config.enabled and not s.override and used()>=s.config.limit_bytes and not s.cutoff and airplane.value==0 and (not s.warning or s.warning.status~='pending') then value=1 end
        if value==nil or (self.retry_at and d.mono()<self.retry_at) then return end
        s.control={id='traffic-'..d.random(),value=value,before_owner=airplane.request_id or ''};self.control_started=d.mono()
        if save() then control(airplane) end
    end
    local function warning(airplane)
        local w=s.warning
        if w and w.status=='pending' then
            -- Restarts retain the exact operation/SIM/body; never submit a new
            -- operation for an ambiguous previous delivery.
            if w.runtime_boot~=d.boot() then w.status='unknown';save();return end
            if d.mono()>=w.deadline then w.status='timeout';w.body=nil;w.phone=nil;save();return end
            local op
            if w.id then
                op=d.rpc('sms','sms.operation',{sim=w.sim,operation_id=w.id})
                if not op and d.mono()<w.deadline then op=d.rpc('sms','sms.send',{sim=w.sim,operation_id=w.id,address=w.phone,body=w.body}) end
            else
                local sms=d.rpc('sms','sms.state',{})
                if sms and sms.available and type(sms.operation_epoch)=='string' and #sms.operation_epoch==16 and d.mono()<w.deadline then
                    w.id=sms.operation_epoch..d.random():sub(1,16);w.sim=sms.sim
                    if save() and d.mono()<w.deadline then op=d.rpc('sms','sms.send',{sim=w.sim,operation_id=w.id,address=w.phone,body=w.body}) end
                end
            end
            if op and (op.status=='done' or op.status=='sent') then w.status='sent'
            elseif op and (op.status=='failed' or op.status=='unknown' or op.status=='partial' or op.status=='interrupted') then w.status=op.status
            elseif d.mono()>=w.deadline then w.status='timeout' end
            if w.status~='pending' then w.body=nil;w.phone=nil;save() end
            return
        end
        if (s.config.plan_type=='monthly' and not self.clock_ready) or not s.config.enabled or used()<s.config.warn_bytes or w or s.config.alert_phone=='' then return end
        if airplane and airplane.verified and airplane.value==1 then return end
        s.warning={status='pending',deadline=d.mono()+15,runtime_boot=d.boot(),phone=s.config.alert_phone,body=M.sms(s.config.sms_lang,d.device_name(),used(),d.wall())}
        save()
    end
    function self.tick(counter,airplane,trusted,draining)
        self.error=''
        self.clock_ready=trusted==true and d.wall()>=(s.last_saved_epoch or 0)
        self.trusted_epoch=self.clock_ready and d.wall() or 0
        if not self.storage_ok and not save() then return end
        local delta,period_changed=0,false
        if counter and type(counter.boot_id)=='string' and counter.boot_id~='' and integer(counter.modem_total_bytes,0,M.MAX) then
            local total=counter.modem_total_bytes
            if s.last_boot_id==counter.boot_id then
                if total>=s.last_modem_bytes then delta=total-s.last_modem_bytes end
            elseif s.last_boot_id~='' then delta=total end
            s.last_boot_id=counter.boot_id;s.last_modem_bytes=total
            self.available=counter.available==true
        else self.available=false end
        if s.config.enabled then
            local monthly=s.config.plan_type=='monthly'
            if monthly and self.clock_ready then
                local key=d.cycle_key(self.trusted_epoch-60)
                if s.active_cycle_key=='' then s.active_cycle_key=key;period_changed=true
                elseif key>s.active_cycle_key then new_period(key);period_changed=true end
                s.unassigned_bytes=0
            end
            -- Reconcile the period BEFORE adding this sample. Persist the
            -- counter baseline and both buckets together, never an intermediate
            -- reset that loses the boundary sample after a daemon restart.
            s.used_bytes=math.min(M.MAX,s.used_bytes+delta)
            if monthly and not self.clock_ready then
                s.unassigned_bytes=math.min(s.used_bytes,s.unassigned_bytes+delta)
            end
        end
        if period_changed then save() end
        if draining then return end
        if s.control and not self.control_started then self.control_started=d.mono() end
        if s.config.enabled then warning(airplane) end
        if self.storage_ok then control(airplane) end
        local elapsed=d.mono()-self.last_save
        if elapsed>=60 or (elapsed>=5 and math.abs(s.used_bytes-self.last_bytes)>=10485760) then save() end
    end
    return self
end
return M
