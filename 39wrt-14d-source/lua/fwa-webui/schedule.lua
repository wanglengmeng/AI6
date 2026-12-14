-- SPDX-License-Identifier: MIT
-- Local-time schedules; an overnight window belongs to its starting weekday.
local M={}
function M.minute(s)
 if type(s)~='string' then return end
 local h,m=s:match('^(%d%d):(%d%d)$');h,m=tonumber(h),tonumber(m)
 if h and h<24 and m<60 then return h*60+m end
end
function M.valid(v)
 if type(v)~='table' or type(v.all_day)~='boolean' then return false end
 if v.all_day then return true end
 if not M.minute(v.start) or not M.minute(v.finish) or v.start==v.finish or type(v.days)~='table' or #v.days<1 or #v.days>7 then return false end
 local seen={};for _,d in ipairs(v.days) do if type(d)~='number' or d%1~=0 or d<1 or d>7 or seen[d] then return false end;seen[d]=true end
 return true
end
function M.active(v,wall,trusted,date)
 if not M.valid(v) then return false end;if v.all_day then return true end;if not trusted then return false end
 local d=(date or os.date)('*t',wall);local minute=d.hour*60+d.min;local day=(d.wday+5)%7+1
 local first,last=M.minute(v.start),M.minute(v.finish);local in_window
 if first<last then in_window=minute>=first and minute<last
 else in_window=minute>=first or minute<last;if minute<last then day=(day+5)%7+1 end end
 if not in_window then return false end
 for _,chosen in ipairs(v.days) do if chosen==day then return true end end;return false
end
return M
