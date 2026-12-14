-- SPDX-License-Identifier: MIT
local M = {}
function M.validate(value)
    local function check(ok, message) if not ok then error({code=-32602, message=message}, 0) end end
    check(type(value)=='string' and #value<=64 and not value:find('[%z\1-\31\127]'), '密码格式错误')
    -- Count Unicode scalar values, matching Array.from() in the browser.
    local count, i = 0, 1
    while i <= #value do
        local a, b, c, d = value:byte(i, i+3)
        local size = a < 128 and 1 or a >= 194 and a <= 223 and 2 or a >= 224 and a <= 239 and 3 or a >= 240 and a <= 244 and 4 or 0
        check(size>0 and i+size-1<=#value, '密码格式错误')
        for j=1,size-1 do local byte=value:byte(i+j); check(byte>=128 and byte<=191, '密码格式错误') end
        check(not (a==224 and b<160 or a==237 and b>=160 or a==240 and b<144 or a==244 and b>=144), '密码格式错误')
        count=count+1; i=i+size
    end
    check(count>=8 and count<=16, '新密码须为 8–16 位')
    check(value:find('[A-Z]') and value:find('[a-z]') and value:find('[0-9]') and value:find('[!-/:-@[-`{-~]'), '新密码须包含大写字母、小写字母、数字和符号')
    return value
end
return M
