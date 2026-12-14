-- SPDX-License-Identifier: MIT
-- The SDK documents NITZ as YY/MM/DD,HH:MM:SS+/-TZ,daylight;
-- TZ is in quarter hours. Only confirm a system clock that already agrees.
-- This module never sets the system clock or assumes the units of abs_time.
local M={}
function M.nitz_epoch(text)
    if type(text)~='string' or #text>40 then return nil end
    local y,m,d,h,mi,s,sign,z,dst=text:match('^(%d%d)/(%d%d)/(%d%d),(%d%d):(%d%d):(%d%d)([+-])(%d%d),([012])$')
    if not y then return nil end
    y=2000+tonumber(y);m=tonumber(m);d=tonumber(d);h=tonumber(h);mi=tonumber(mi);s=tonumber(s);z=tonumber(z)
    if y<2020 or m<1 or m>12 or d<1 or h>23 or mi>59 or s>59 or z>56 then return nil end
    local leap=y%4==0 and (y%100~=0 or y%400==0)
    local md={31,leap and 29 or 28,31,30,31,30,31,31,30,31,30,31}
    if d>md[m] then return nil end
    local days=0
    for year=1970,y-1 do days=days+365+((year%4==0 and (year%100~=0 or year%400==0)) and 1 or 0) end
    for month=1,m-1 do days=days+md[month] end
    -- The transmitted offset already expresses local time; the daylight field
    -- is informational and must not be applied a second time.
    return (days+d-1)*86400+h*3600+mi*60+s-(sign=='+' and z or -z)*900
end
function M.agrees(topic,wall)
    if type(topic)~='table' or (topic.status~='ok' and topic.status~='partial') or type(topic.expires_in_ms)~='number' or topic.expires_in_ms<=0 then return false end
    local v=type(topic.data)=='table' and topic.data.nitz_time
    local t=type(v)=='table' and v.status=='valid' and M.nitz_epoch(v.value)
    local age=topic.age_ms
    if not t or type(age)~='number' or age<0 or age>90000 then return false end
    return math.abs(wall-t-age/1000)<=5
end
return M
