-- SPDX-License-Identifier: MIT
-- Pure validation shared by the CGI and fixture tests. No device/model matching.
local M = {}
local function check(ok, message) if not ok then error(message, 0) end end
function M.instances(input, current, interfaces)
    check(type(input) == 'table' and #input <= 16, '最多配置 16 个 SSH 实例')
    local names, known, seen, out = {[''] = true}, {}, {}, {}
    for _, name in ipairs(interfaces) do names[name] = true end
    for _, row in ipairs(current) do known[row.id] = row end
    for k in pairs(input) do check(type(k) == 'number' and k >= 1 and k <= #input and k % 1 == 0, 'SSH 实例格式错误') end
    for _, row in ipairs(input) do
        check(type(row) == 'table', 'SSH 实例格式错误')
        local id = row.id
        check(type(id) == 'string' and (known[id] or id:match('^new%-%d+$')) and not seen[id], 'SSH 实例已变化，请刷新')
        seen[id] = true
        check(type(row.interface) == 'string' and (names[row.interface] or known[id] and known[id].interface == row.interface), '所选网络接口不存在')
        local port = row.port
        check(type(port) == 'number' and port == math.floor(port) and port >= 1 and port <= 65535, 'SSH 端口须为 1–65535 的整数')
        for _, name in ipairs({'enabled', 'password_auth', 'root_password_auth', 'gateway_ports'}) do
            check(type(row[name]) == 'boolean', 'SSH 开关格式错误')
        end
        if row.enabled then
            for _, previous in ipairs(out) do
                check(not previous.enabled or previous.port ~= port or
                    previous.interface ~= '' and row.interface ~= '' and previous.interface ~= row.interface,
                    'SSH 实例的监听接口和端口重叠')
            end
        end
        out[#out + 1] = {id = id, interface = row.interface, port = port, enabled = row.enabled,
            password_auth = row.password_auth, root_password_auth = row.root_password_auth, gateway_ports = row.gateway_ports}
    end
    return out
end
local function fields(blob)
    local pos = 1
    return function()
        check(pos + 3 <= #blob, '公钥内容不完整')
        local a, b, c, d = blob:byte(pos, pos + 3)
        local size = ((a * 256 + b) * 256 + c) * 256 + d
        pos = pos + 4
        check(size <= #blob - pos + 1, '公钥内容不完整')
        local value = blob:sub(pos, pos + size - 1); pos = pos + size
        return value
    end, function() return pos == #blob + 1 end
end
-- Verify the SSH wire encoding, not just a base64-looking prefix.
function M.public_key(line, decode, encode, existing)
    check(type(line) == 'string' and #line <= 16384 and not line:find('[%z\r\n]'), '公钥格式错误')
    check(not line:find('PRIVATE KEY', 1, true), '请添加公钥（.pub），不能上传私钥')
    local algorithm, encoded, comment = line:match('^%s*(%S+)%s+(%S+)%s*(.-)%s*$')
    if existing then
        for _, pattern in ipairs({'ssh%-ed25519', 'ssh%-rsa', 'ecdsa%-sha2%-nistp%d+'}) do
            local _, _, a, b, c = line:find('(' .. pattern .. ')%s+(%S+)%s*(.-)%s*$')
            if a then algorithm, encoded, comment = a, b, c; break end
        end
    end
    check(algorithm == 'ssh-ed25519' or algorithm == 'ssh-rsa' or
        algorithm == 'ecdsa-sha2-nistp256' or algorithm == 'ecdsa-sha2-nistp384' or algorithm == 'ecdsa-sha2-nistp521',
        '请使用 Ed25519、RSA 或 ECDSA 格式的 OpenSSH 公钥')
    check(encoded and encoded:match('^[A-Za-z0-9+/]+=?=?$'), '公钥编码错误')
    local blob = decode(encoded)
    check(blob and encode(blob):gsub('=+$', '') == encoded:gsub('=+$', ''), '公钥编码错误')
    local take, done = fields(blob)
    check(take() == algorithm, '公钥类型与内容不一致')
    if algorithm == 'ssh-ed25519' then
        local key = take(); check(#key == 32 and key:find('[^%z]'), 'Ed25519 公钥长度或内容错误')
    elseif algorithm == 'ssh-rsa' then
        local exponent, modulus = take(), take()
        local function positive(v)
            return #v > 0 and v:byte(1) < 128 and v:find('[^%z]') and
                (v:byte(1) ~= 0 or #v > 1 and v:byte(2) >= 128)
        end
        check(positive(exponent) and #exponent <= 8 and positive(modulus) and #modulus >= 128 and #modulus <= 2049, 'RSA 公钥参数错误')
    else
        local curve, point = take(), take()
        local sizes = {nistp256 = 65, nistp384 = 97, nistp521 = 133}
        check(algorithm == 'ecdsa-sha2-' .. curve and #point == sizes[curve] and point:byte(1) == 4, 'ECDSA 公钥参数错误')
    end
    check(done(), '公钥包含多余内容')
    check(not comment:find('[%z\1-\31\127]'), '公钥备注包含无效字符')
    return {algorithm = algorithm, encoded = encode(blob), blob = blob, comment = comment,
        line = algorithm .. ' ' .. encode(blob) .. (comment ~= '' and ' ' .. comment or '')}
end
return M
