#!/usr/bin/lua
if os.getenv('HTTPS')~='on' or os.getenv('REQUEST_METHOD')~='POST' then
 io.write('Status: 403 Forbidden\r\nContent-Length: 0\r\n\r\n');os.exit(0)
end
require('nixio').exec('/usr/sbin/39wrt-fwa-call-audio','--http')
