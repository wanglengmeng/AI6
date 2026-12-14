-- SPDX-License-Identifier: MIT
-- SHA-256 over bytes. nixio.bit may use 52-bit unsigned values: explicitly
-- reduce additions to 32 bits and implement rotations without overflowing shl.
local bit=require('nixio').bit
local band,bxor=bit.band,bit.bxor
local mod=4294967296
local K={
  0x428a2f98,0x71374491,0xb5c0fbcf,0xe9b5dba5,0x3956c25b,0x59f111f1,0x923f82a4,0xab1c5ed5,
  0xd807aa98,0x12835b01,0x243185be,0x550c7dc3,0x72be5d74,0x80deb1fe,0x9bdc06a7,0xc19bf174,
  0xe49b69c1,0xefbe4786,0x0fc19dc6,0x240ca1cc,0x2de92c6f,0x4a7484aa,0x5cb0a9dc,0x76f988da,
  0x983e5152,0xa831c66d,0xb00327c8,0xbf597fc7,0xc6e00bf3,0xd5a79147,0x06ca6351,0x14292967,
  0x27b70a85,0x2e1b2138,0x4d2c6dfc,0x53380d13,0x650a7354,0x766a0abb,0x81c2c92e,0x92722c85,
  0xa2bfe8a1,0xa81a664b,0xc24b8b70,0xc76c51a3,0xd192e819,0xd6990624,0xf40e3585,0x106aa070,
  0x19a4c116,0x1e376c08,0x2748774c,0x34b0bcb5,0x391c0cb3,0x4ed8aa4a,0x5b9cca4f,0x682e6ff3,
  0x748f82ee,0x78a5636f,0x84c87814,0x8cc70208,0x90befffa,0xa4506ceb,0xbef9a3f7,0xc67178f2}
local function rotr(x,n) return math.floor(x/2^n)+(x%2^n)*2^(32-n) end
local function be(x)
  return string.char(math.floor(x/16777216)%256,math.floor(x/65536)%256,math.floor(x/256)%256,x%256)
end
return function(value)
  local bits=#value*8
  value=value..'\128'..string.rep('\0',(55-#value)%64)..be(math.floor(bits/mod))..be(bits%mod)
  local H={0x6a09e667,0xbb67ae85,0x3c6ef372,0xa54ff53a,0x510e527f,0x9b05688c,0x1f83d9ab,0x5be0cd19}
  for start=1,#value,64 do
    local w={}
    for i=0,15 do local a,b,c,d=value:byte(start+i*4,start+i*4+3);w[i+1]=((a*256+b)*256+c)*256+d end
    for i=17,64 do
      local a,b=w[i-15],w[i-2]
      w[i]=(w[i-16]+bxor(rotr(a,7),rotr(a,18),math.floor(a/8))+w[i-7]+bxor(rotr(b,17),rotr(b,19),math.floor(b/1024)))%mod
    end
    local a,b,c,d,e,f,g,h=unpack(H)
    for i=1,64 do
      local t1=(h+bxor(rotr(e,6),rotr(e,11),rotr(e,25))+bxor(band(e,f),band(4294967295-e,g))+K[i]+w[i])%mod
      local t2=(bxor(rotr(a,2),rotr(a,13),rotr(a,22))+bxor(band(a,b),band(a,c),band(b,c)))%mod
      h,g,f,e,d,c,b,a=g,f,e,(d+t1)%mod,c,b,a,(t1+t2)%mod
    end
    local v={a,b,c,d,e,f,g,h};for i=1,8 do H[i]=(H[i]+v[i])%mod end
  end
  for i=1,8 do H[i]=string.format('%04x%04x',math.floor(H[i]/65536),H[i]%65536) end
  return table.concat(H)
end
