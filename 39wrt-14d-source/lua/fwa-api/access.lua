#!/usr/bin/lua
-- SPDX-License-Identifier: MIT
local n, fs, json, uci = require('nixio'), require('nixio.fs'), require('luci.jsonc'), require('uci')
local model = dofile('/usr/share/39wrt-fwa-webui/access-model.lua')
local root, config, keyfile = '/var/run/39wrt-fwa-access', '/etc/config/dropbear', '/etc/dropbear/authorized_keys'
local cookie, lock, rpcid, error_code = nil, nil, nil, -32000
local function check(ok, message, code)
    if not ok then error_code = code or -32000; error(message, 0) end
    return ok
end
local function read(path) return fs.readfile(path) or '' end
local function now() return tonumber(read('/proc/uptime'):match('^[%d.]+')) or 0 end
local function pause() n.nanosleep(0, 100000000) end
local function regular(path)
    local st = fs.lstat(path)
    check(not st or st.type == 'reg', '配置路径不可写')
end
local function save(path, data)
    regular(path)
    local tmp = path .. '.fwa-' .. n.getpid()
    fs.unlink(tmp)
    local f = check(n.open(tmp, 'w', '600'), '无法保存配置')
    local ok = f:writeall(data) and f:sync(); f:close()
    if not ok or not fs.rename(tmp, path) then fs.unlink(tmp); check(false, '无法保存配置') end
end
-- Fixed argv, bounded execution, and stdin for all sensitive values. Never
-- interpolate a password, key or interface name into a shell command.
local function run(limit, input, ...)
    local args = {...}
    local r, w = n.pipe(); local ir, iw = n.pipe()
    check(r and w and ir and iw, '无法启动配置工具')
    local pid = check(n.fork(), '无法启动配置工具')
    if pid == 0 then
        n.setsid(); r:close(); iw:close()
        n.dup(ir, n.stdin); n.dup(w, n.stdout); ir:close()
        -- Only public capability help is captured from stderr. passwd output
        -- and all other command errors stay private.
        if args[1] == '/usr/bin/dropbearkey' and args[2] == '-h' then n.dup(w, n.stderr)
        else local null = n.open('/dev/null', 'w'); n.dup(null, n.stderr); null:close() end
        w:close()
        if lock then lock:close() end
        n.exec(unpack(args)); os.exit(127)
    end
    ir:close(); w:close(); iw:setblocking(false); r:setblocking(false)
    local data, offset, size, chunks, done, ok = input or '', 1, 0, {}, false, false
    local deadline = now() + limit
    while not done do
        if iw then
            if offset <= #data then local count = iw:write(data:sub(offset, offset + 4095)); if count then offset = offset + count end end
            if offset > #data then iw:close(); iw = nil end
        end
        local s = r:read(8192)
        if s and #s > 0 then size = size + #s; if size <= 262144 then chunks[#chunks + 1] = s end end
        local p, why, code = n.waitpid(pid, 'nohang')
        if p and p > 0 then done = true; ok = why == 'exited' and code == 0 end
        if not done and (now() >= deadline or size > 262144) then n.kill(-pid, 9); n.waitpid(pid); done = true end
        if not done then n.nanosleep(0, 10000000) end
    end
    if iw then iw:close() end
    while size <= 262144 do local s = r:read(8192); if not s or #s == 0 then break end; size = size + #s; chunks[#chunks + 1] = s end
    r:close(); return ok and size <= 262144, table.concat(chunks)
end
local digest=dofile('/usr/share/39wrt-fwa-webui/sha256.lua')
local function random()
    local f = check(n.open('/dev/urandom', 'r'), '无法创建管理会话')
    local value = f:read(32); f:close()
    check(value and #value == 32, '无法创建管理会话'); return n.bin.hexlify(value)
end
local function root_hash()
    local user = n.getsp('root')
    return check(user and type(user.pwdp) == 'string' and user.pwdp, '无法读取 root 密码状态')
end
local function jread(path) return json.parse(read(path)) end
local function jsave(path, value) save(path, json.stringify(value)) end
local auth = dofile('/usr/share/39wrt-fwa-webui/auth.lua')
local function bool(value, default)
    if value == nil then return default end
    return value == '1' or value == 'on' or value == 'true' or value == 'yes'
end
local function cursor(path) return uci.cursor(path or '/etc/config', root .. '/delta') end
local function load()
    local c, rows, interfaces = cursor(), {}, {}
    c:foreach('network', 'interface', function(s) interfaces[#interfaces + 1] = s['.name'] end)
    c:foreach('dropbear', 'dropbear', function(s)
        rows[#rows + 1] = {id = s['.name'], interface = s.Interface or '', port = tonumber(s.Port) or 22,
            enabled = bool(s.enable, true), password_auth = bool(s.PasswordAuth, true),
            root_password_auth = bool(s.RootPasswordAuth, true), gateway_ports = bool(s.GatewayPorts, false),
            root_login = bool(s.RootLogin, true)}
    end)
    c:close(); table.sort(interfaces)
    return rows, interfaces
end
local function key_lines()
    regular(keyfile)
    local raw = read(keyfile); check(#raw <= 65536, '公钥文件过大，请通过 SSH 管理')
    local lines, offset = {}, 1
    while offset <= #raw do
        local ending = raw:find('\n', offset, true) or #raw
        local chunk = raw:sub(offset, ending); offset = ending + 1
        lines[#lines + 1] = {raw = chunk, text = chunk:gsub('[\r\n]+$', '')}
    end
    return raw, lines
end
local function key_algorithms()
    -- Capabilities of the installed SSH binary, independent of board identity.
    local ok, help = run(2, nil, '/usr/bin/dropbearkey', '-h')
    local list, allowed = {}, {}
    if ok then
        for _, kind in ipairs({'ed25519', 'rsa', 'ecdsa'}) do
            if help:match('\n%s+' .. kind .. '%s*\n') then
                if kind == 'ecdsa' then
                    local sizes = help:match('ECDSA has sizes ([%d ]+)') or ''
                    for size in sizes:gmatch('%d+') do
                        local algorithm = 'ecdsa-sha2-nistp' .. size
                        allowed[algorithm] = true; list[#list + 1] = algorithm
                    end
                else local algorithm = 'ssh-' .. kind; allowed[algorithm] = true; list[#list + 1] = algorithm end
            end
        end
    end
    return list, allowed
end
local function key_list(allowed)
    local raw, lines = key_lines(); local rows, seen = {}, {}
    for _, line in ipairs(lines) do
        if line.text:match('%S') and not line.text:match('^%s*#') then
            local ok, key = pcall(model.public_key, line.text, n.bin.b64decode, n.bin.b64encode, true)
            local id = digest(line.raw)
            if not seen[id] then rows[#rows + 1] = {id = id, algorithm = ok and key.algorithm or '现有条目',
                comment = ok and key.comment or '', fingerprint = ok and 'SHA256:' .. n.bin.b64encode(n.bin.unhexlify(digest(key.blob))):gsub('=+$', '') or '',
                valid = ok, supported = ok and allowed[key.algorithm] or false, public_key = line.text}; seen[id] = true end
        end
    end
    return rows, digest(raw)
end
local function get()
    local instances, interfaces = load()
    local algorithms, allowed = key_algorithms()
    local keys, keys_revision = key_list(allowed)
    return {password_set = root_hash() ~= '', ssh_available = fs.access('/etc/init.d/dropbear', 'x') and true or false,
        instances = instances, interfaces = interfaces, revision = digest(read(config)), keys = keys, keys_revision = keys_revision, key_algorithms = algorithms}
end
local function require_revision(expected, path)
    check(type(expected) == 'string' and expected == digest(read(path)), '配置已被其他页面更改，请刷新后重试', -32009)
end
local function key_add(params)
    require_revision(params.revision, keyfile)
    check(type(params.text) == 'string' and #params.text <= 32768, '公钥内容过大')
    local raw, lines = key_lines(); local present, additions, total = {}, {}, 0
    local algorithms, allowed = key_algorithms()
    check(#algorithms > 0, '无法确认设备支持的公钥类型，请检查 Dropbear')
    for _, line in ipairs(lines) do
        local ok, key = pcall(model.public_key, line.text, n.bin.b64decode, n.bin.b64encode, true)
        if ok then present[key.encoded] = true; total = total + 1 end
    end
    for line in (params.text .. '\n'):gmatch('(.-)\n') do
        line = line:gsub('\r$', '')
        if line:match('%S') then
            local key = model.public_key(line, n.bin.b64decode, n.bin.b64encode)
            check(allowed[key.algorithm], '设备的 SSH 服务不支持此公钥类型：' .. key.algorithm)
            check(not present[key.encoded], '该公钥已存在')
            present[key.encoded] = true; additions[#additions + 1] = key.line .. '\n'
        end
    end
    check(#additions > 0, '请粘贴或选择 SSH 公钥')
    check(total + #additions <= 64, '最多保存 64 个 SSH 公钥')
    local next_value = raw .. (raw ~= '' and raw:sub(-1) ~= '\n' and '\n' or '') .. table.concat(additions)
    check(#next_value <= 65536, '公钥内容过大')
    local dir = fs.lstat('/etc/dropbear')
    check(not dir or dir.type == 'dir', '公钥目录不可写')
    if not dir then check(fs.mkdir('/etc/dropbear', '700'), '无法创建公钥目录') end
    require_revision(params.revision, keyfile); save(keyfile, next_value)
    return get()
end
local function key_remove(params)
    require_revision(params.revision, keyfile)
    check(type(params.id) == 'string' and #params.id == 64, '公钥标识错误')
    local _, lines = key_lines(); local keep, found = {}, false
    for _, line in ipairs(lines) do
        if digest(line.raw) == params.id then found = true else keep[#keep + 1] = line.raw end
    end
    check(found, '公钥已变化，请刷新')
    require_revision(params.revision, keyfile); save(keyfile, table.concat(keep))
    return get()
end
local function service_matches(rows)
    local ok, output = run(2, nil, '/bin/ubus', 'call', 'service', 'list', '{"name":"dropbear"}')
    if not ok then return false end
    local services = json.parse(output) or {}
    local running = services.dropbear and services.dropbear.instances or {}
    local commands = {}
    for _, process in pairs(running) do if process.running then commands[#commands + 1] = process.command or {} end end
    local expected = 0
    for _, row in ipairs(rows) do
        local addresses = {}
        if row.enabled and row.interface ~= '' then
            local got, data = run(2, nil, '/bin/ubus', 'call', 'network.interface.' .. row.interface, 'status', '{}')
            local status = got and json.parse(data) or {}
            for _, group in ipairs({'ipv4-address', 'ipv6-address'}) do
                for _, address in ipairs(status[group] or {}) do addresses[#addresses + 1] = address.address end
            end
            for _, prefix in ipairs(status['ipv6-prefix-assignment'] or {}) do
                if prefix['local-address'] then addresses[#addresses + 1] = prefix['local-address'].address end
            end
        end
        if row.enabled and (row.interface == '' or #addresses > 0) then
            expected = expected + 1
            local matched = false
            for i, command in ipairs(commands) do
                local flags, ports = {}, {}
                for j, arg in ipairs(command) do flags[arg] = true; if arg == '-p' then ports[command[j + 1]] = true end end
                local ports_match = row.interface == '' and ports[tostring(row.port)] or row.interface ~= '' and #addresses > 0
                for _, address in ipairs(addresses) do
                    ports_match = ports_match and (ports[address .. ':' .. row.port] or ports['[' .. address .. ']:' .. row.port])
                end
                if ports_match and (not flags['-s']) == row.password_auth and (not flags['-g']) == row.root_password_auth and (flags['-a'] or false) == row.gateway_ports then
                    matched = true; commands[i] = {}; break
                end
            end
            if not matched then return false end
        end
    end
    return #commands == expected
end
local function ssh_set(params)
    check(fs.access('/etc/init.d/dropbear', 'x'), '设备未安装 Dropbear')
    regular(config); require_revision(params.revision, config)
    check(read('/tmp/.uci/dropbear') == '', 'LuCI 中有未提交的 SSH 设置，请先处理后刷新')
    local current, interfaces = load()
    local rows = model.instances(params.instances, current, interfaces)
    local unchanged = #rows == #current
    for i, row in ipairs(rows) do for k, value in pairs(row) do if not current[i] or current[i][k] ~= value then unchanged = false end end end
    if unchanged then return get() end
    local stage = root .. '/stage-' .. n.getpid()
    check(fs.mkdir(stage, '700'), '无法准备 SSH 配置')
    local before = read(config); save(stage .. '/dropbear', before)
    local c, ids = cursor(stage), {}
    local good, failure = pcall(function()
        for _, row in ipairs(rows) do
            local id = row.id
            if id:match('^new%-') then id = check(c:add('dropbear', 'dropbear'), '无法创建 SSH 实例') end
            ids[id] = true
            for key, value in pairs({Port = tostring(row.port), enable = row.enabled and '1' or '0',
                PasswordAuth = row.password_auth and 'on' or 'off', RootPasswordAuth = row.root_password_auth and 'on' or 'off', GatewayPorts = row.gateway_ports and 'on' or 'off'}) do
                check(c:set('dropbear', id, key, value), '无法保存 SSH 配置')
            end
            if row.interface == '' then c:delete('dropbear', id, 'Interface')
            else check(c:set('dropbear', id, 'Interface', row.interface), '无法保存监听接口') end
        end
        for _, row in ipairs(current) do if not ids[row.id] then check(c:delete('dropbear', row.id), '无法删除 SSH 实例') end end
        check(c:commit('dropbear'), '无法准备 SSH 配置')
    end)
    c:close()
    local candidate = read(stage .. '/dropbear'); fs.unlink(stage .. '/dropbear'); fs.rmdir(stage)
    check(good, failure or '无法准备 SSH 配置')
    require_revision(params.revision, config)
    save(root .. '/dropbear.backup', before); save(config, candidate)
    local applied = run(8, nil, '/etc/init.d/dropbear', 'reload')
    local deadline, consecutive = now() + 4, 0
    while applied and now() < deadline do
        if service_matches(rows) then consecutive = consecutive + 1 else consecutive = 0 end
        if consecutive >= 3 then break end
        pause()
    end
    if not applied or consecutive < 3 then
        if read(config) == candidate then
            save(config, before)
            local restored = run(8, nil, '/etc/init.d/dropbear', 'reload')
            check(restored, 'SSH 应用失败，原配置已恢复，但服务重载失败，请检查设备')
            check(false, 'SSH 未能按设置启动，已恢复原配置；请检查端口是否被占用')
        end
        check(false, 'SSH 配置已被其他程序修改，请刷新检查实际状态', -32009)
    end
    fs.unlink(root .. '/dropbear.backup')
    return get()
end
local function same_origin()
    local host, origin, site = os.getenv('HTTP_HOST') or '', os.getenv('HTTP_ORIGIN'), os.getenv('HTTP_SEC_FETCH_SITE')
    local name = host:match('^%[([%x:%.]+)%]:?%d*$') or host:match('^([%w%.%-]+):?%d*$')
    local own = (n.uname().nodename or ''):lower()
    check(#host <= 240 and name and (name:match('^%d+%.%d+%.%d+%.%d+$') or name:find(':', 1, true) or
        name:lower() == 'localhost' or name:lower() == own or name:lower() == own .. '.lan' or name:lower() == own .. '.local'), '请使用设备地址访问管理页面', -32003)
    local scheme = os.getenv('HTTPS') == 'on' and 'https://' or 'http://'
    check(origin == scheme .. host and (not site or site == 'same-origin' or site == 'none'), '需要同源请求', -32003)
end
local ok, result = pcall(function()
    same_origin()
    local length = tonumber(os.getenv('CONTENT_LENGTH')) or 0
    check(os.getenv('REQUEST_METHOD') == 'POST' and (os.getenv('CONTENT_TYPE') or ''):match('^application/json') and
        length >= 1 and length <= 65536 and length % 1 == 0, '无效请求', -32600)
    local body = io.read(length) or ''
    check(#body == length and not body:find('%z'), '请求包含无效字符', -32600)
    -- json-c's Lua binding exposes C strings and would truncate a decoded NUL.
    -- Reject it before parsing, while allowing a literal escaped "\\u0000".
    for slashes in body:gmatch('(\\+)u0000') do check(#slashes % 2 == 0, '密码或公钥不能包含空字符', -32600) end
    local request = json.parse(body)
    check(type(request) == 'table' and request.jsonrpc == '2.0' and type(request.id) == 'number' and type(request.method) == 'string', '无效请求', -32600)
    rpcid = request.id
    local params = request.params or {}; check(type(params) == 'table', '无效参数', -32602)
    local st = fs.lstat(root)
    check(not st or st.type == 'dir' and st.uid == 0, '管理服务目录不可用')
    if not st then check(fs.mkdir(root, '700'), '无法创建管理服务目录') end
    fs.mkdir(root .. '/delta', '700')
    local method = request.method
    auth.init(); auth.require_session(true)
    if method == 'access.status' then return {authenticated=true,password_set=root_hash()~=''} end
    if method == 'access.get' then return get() end
    lock = check(n.open(root .. '/lock', 'w', '600'), '无法锁定管理配置')
    check(lock:lock('tlock'), '其他管理操作正在进行，请稍后重试', -32010)
    if method == 'access.password' then auth.acquire(); return auth.change(params)
    elseif method == 'access.ssh' then return ssh_set(params)
    elseif method == 'access.key_add' then return key_add(params)
    elseif method == 'access.key_remove' then return key_remove(params)
    else check(false, '未知管理操作', -32601) end
end)
auth.close()
if lock then lock:close() end
cookie = auth.cookie()
local response = {jsonrpc = '2.0', id = rpcid}
if ok then response.result = result else
    -- Do not expose stack traces, paths, command output or submitted secrets.
    local message = type(result) == 'string' and not result:match(':%d+:') and result or '管理操作失败，请刷新后重试'
    response.error = type(result)=='table' and {code=result.code,message=result.message} or {code = error_code, message = message}
end
io.write('Content-Type: application/json\r\nCache-Control: no-store\r\nX-Content-Type-Options: nosniff\r\nReferrer-Policy: no-referrer\r\n')
if cookie then io.write('Set-Cookie: ' .. cookie .. '\r\n') end
io.write('\r\n' .. json.stringify(response))
