-- A single lighttpd process owns submission. Only the worker publishes results.
local r = lighty.r
local h = r.req_header
r.resp_header["Cache-Control"] = "no-store"
r.resp_header["X-Frame-Options"] = "DENY"
r.resp_header["X-Content-Type-Options"] = "nosniff"
local dir = r.req_attr["physical.doc-root"] .. "/../"
local function read(name, fmt)
    local f = assert(io.open(dir .. name, "r"))
    local value = f:read(fmt or "*l")
    f:close()
    return value
end
local function reply(code, text)
    r.resp_header["Cache-Control"] = "no-store"
    r.resp_header["Content-Type"] = "text/plain; charset=utf-8"
    r.resp_body.set(text)
    return code
end
-- Runs after mod_auth. Only /kvas/login accepts Basic credentials.
-- Nothing private resides in the public document root.
local path = r.req_attr["uri.path"]
local method = r.req_attr["request.method"]
local proxy = tostring(r.req_attr["request.server-port"]) == "8788"
local origin = read(proxy and "proxy-origin" or "origin")
if proxy then
    local host=h["Host"] or ""
    local proto=h["X-Forwarded-Proto"]
    local hostok = "https://"..host==origin
    -- Only a fixed loopback upstream name may replace the external Host.
    local rewritten = host=="127.0.0.1:8788" or host=="localhost:8788"
    if path=="/kvas/probe" and method=="GET" then
        if h["Origin"]~=origin then return reply(200,read("probe-id").." bad-origin") end
        return reply(200,read("probe-id").." "..(hostok and "domain" or rewritten and "loopback" or "unknown").." "..(proto=="https" and "https" or "unconfirmed"))
    end
    if not (hostok or rewritten) or proto~="https" then return 403 end
end
r.resp_header["Referrer-Policy"] = "no-referrer"
r.resp_header["Content-Security-Policy"] = "default-src 'none'; script-src 'self' 'unsafe-inline'; style-src 'self' 'unsafe-inline'; img-src 'self' data:; connect-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'"
if not proxy and "https://" .. (h["Host"] or "") ~= origin then return 403 end
if path=="/" and method=="GET" then
    r.resp_header["Location"]="/kvas/"
    return 303
end
local function html(name)
    r.resp_header["Content-Type"]="text/html; charset=utf-8"
    -- A Lua string over 64 KiB can force lighttpd to write a temporary file.
    -- Only the two fixed, local filenames reach this function.
    r.resp_body.set({{filename=dir..name}})
    return 200
end
local now=os.time()
local function random(n)
    local f=assert(io.open("/dev/urandom","rb"))
    local v=f:read(n)
    f:close()
    assert(v and #v==n)
    return lighty.c.hexenc(v):lower()
end
local function sha(v)
    return assert(lighty.c.md("sha256",(proxy and origin.."|" or "")..v.."|"..read("users"))):lower()
end
-- Only fixed filenames. The private /opt directory is writable by root only.
local function filename(i)
    return (i<=12 and "/opt/etc/kvas-webui-devices/" or dir.."sessions/")..i
end
local function get(i)
    local f=assert(io.open(filename(i),"r"))
    local line=f:read("*l") or ""
    f:close()
    local id,key,issued,expiry,client=line:match("^([a-f0-9]+) ([a-f0-9]+) (%d+) (%d+) ([a-zA-Z0-9/-]+)$")
    if id and #id==16 and #key==64 and tonumber(issued)<=now and now<tonumber(expiry) then
        return {id=id,key=key,issued=issued,expiry=expiry,client=client}
    end
end
local function put(i,v)
    local f=assert(io.open(filename(i),"w"))
    local ok=f:write(v)
    assert(f:close() and ok)
end
local cookie="__Secure-Kvas06"
local function issue(value,age)
    r.resp_header["Set-Cookie"]=cookie.."="..value.."; Path=/kvas/; HttpOnly; Secure; SameSite=Lax"..(age and "; Max-Age="..age or "")
end
local slot,current
local raw=("; "..(h["Cookie"] or "")..";"):match(";%s*__Secure%-Kvas06=(%d+%.[a-f0-9]+);")
if raw and #raw<=67 then
    local index,key=raw:match("^(%d+)%.([a-f0-9]+)$")
    index=tonumber(index)
    if index>=1 and index<=24 and #key==64 then
        local record=get(index)
        if record and lighty.c.secret_eq(record.key,sha(key)) then slot,current=index,record end
    end
end
if path=="/kvas/login" then
    if method~="POST" or h["Origin"]~=origin or r.req_env["REMOTE_USER"]~=read("login")
        or not h["Authorization"] or (h["X-Kvas-Remember"]~="yes" and h["X-Kvas-Remember"]~="no") then return 403 end
    local keep=h["X-Kvas-Remember"]=="yes"
    local age=keep and 7776000 or 43200
    local first=keep and 1 or 13
    local pick
    for i=first,first+11 do
        if i==slot or not get(i) then pick=i;break end
    end
    if not pick then return reply(409,"full") end
    local ua=h["User-Agent"] or ""
    local osname=ua:find("Android") and "Android" or ua:find("Windows") and "Windows" or (ua:find("iPhone") or ua:find("iPad")) and "iOS" or ua:find("Macintosh") and "macOS" or ua:find("Linux") and "Linux" or "Other"
    local client=ua:find("Edg") and "Edge" or ua:find("Firefox") and "Firefox" or ua:find("Chrome") and "Chrome" or ua:find("Safari") and "Safari" or "Other"
    local secret=random(32)
    put(pick,table.concat({random(8),sha(secret),now,now+age,client.."/"..osname}," ").."\n")
    if slot and slot~=pick then put(slot,"") end
    issue(pick.."."..secret,keep and age or nil)
    return reply(200,"ok")
end
if path=="/kvas/" and method=="GET" then
    if not slot then return html("login.html") end
    return html("panel.html")
end
if not slot then return reply(401,"expired") end
if not proxy and path=="/kvas/kvas-ca.cer" and method=="GET" then
    r.resp_header["Content-Type"]="application/pkix-cert"
    r.resp_body.set(read("kvas-ca.cer","*a"))
    return 200
end
if path~="/kvas/api" then return 404 end
if method ~= "POST"
    or h["Content-Type"] ~= "text/plain" or h["Origin"] ~= origin
    or h["X-Kvas-Token"] ~= read("token") then return 403 end
local b = r.req_body
if b.len < 1 or b.len > 16450 then return 400 end
if not b.collect then return 0 end
local body = b.get
if not body or #body ~= b.len then return 400 end
if body=="devices" then
    local lines={}
    for i=1,24 do
        local v=get(i)
        if v then
            lines[#lines+1]=table.concat({v.id,v.client,v.issued,v.expiry,i<=12 and "trusted" or "session",i==slot and "here" or "other"}," ")
        end
    end
    return reply(200,table.concat(lines,"\n"))
end
local revoke=body:match("^revoke ([a-f0-9]+)$")
if revoke or body=="logout" or body=="revoke-all" then
    local done=false
    for i=1,24 do
        local v=get(i)
        if v and (v.id==revoke or body=="revoke-all" or (body=="logout" and i==slot)) then
            put(i,"")
            done=true
            if i==slot then issue("",0) end
        end
    end
    return reply(done and 200 or 404,"ok")
end
local state = read("result")
local download=body:match("^download ([a-f0-9]+)$")
if download then
    if #download~=32 or not state:find("^"..download.." data%-") then return 409 end
    local f=io.open(dir.."archive","rb")
    if not f then return 404 end
    f:close()
    r.resp_header["Content-Type"]="application/gzip"
    r.resp_header["Content-Disposition"]='attachment; filename="kvas-settings.tar.gz"'
    r.resp_body.set({{filename=dir.."archive"}})
    local pipe=assert(io.open(dir.."wake","r+"))
    pipe:write("clear"..download.."\n")
    pipe:close()
    return 200
end
if body == "status" then
    if #state<=65536 then return reply(200,state) end
    r.resp_header["Content-Type"]="text/plain; charset=utf-8"
    r.resp_body.set({{filename=dir.."result",length=#state}})
    return 200
end
local id, action, data = body:match("^([a-f0-9]+) ([a-z]+)\n(.*)$")
if not id or #id ~= 32 or data:find("[^a-zA-Z0-9%+%-%*%.\n:/_]") then return 400 end
if state:match(" restarting$") then return reply(409,"busy") end
local empty={refresh=true,adcount=true,info=true,geo=true,probe=true,journal=true,filters=true,internet=true,checkui=true,rollback=true}
local revised={backup=true,routes=true,rebuild=true,pause=true,resume=true,upgrade=true}
if empty[action] then
    if data ~= "" then return 400 end
elseif revised[action] then
    if #data~=64 or not data:match("^[a-f0-9]+$") then return 400 end
elseif action=="verify" or action=="export" or action=="recover" then
    local rev,point=data:match("^([a-f0-9]+)\n([a-f0-9]+)$")
    if not rev or #rev~=64 or #point~=64 then return 400 end
elseif action=="lookup" then
    if #data>253 or not data:match("^[a-z0-9][a-z0-9%.%-]+$") then return 400 end
elseif action=="sourceadd" or action=="sourcedel" or action=="allowadd" or action=="allowdel" then
    local rev,value=data:match("^([a-f0-9]+)\n([^\n]+)$")
    if not rev or #rev~=64 or #value>400 then return 400 end
elseif action=="adson" or action=="adsoff" or action=="dnson" or action=="dnsoff" or action=="vpn" then
    local hash, value = data:match("^([0-9a-f]+)%.([a-zA-Z0-9]+)$")
    if not hash or #hash~=64 or #value>20 then return 400 end
    if action=="vpn" then
        if not value:match("^Wireguard%d+$") then return 400 end
    elseif value~=action:sub(4) then return 400 end
elseif action == "apply" then
    if data:find("[^a-zA-Z0-9%+%-%*%.\n]") or #data <= 64 or #data > 16384 or not data:match("^[a-f0-9]+\n[+-]") then return 400 end
elseif action == "restore" then
    if #data ~= 64 or not data:match("^[a-f0-9]+$") then return 400 end
else return 400 end
local last = state:match("^([a-f0-9]+) ")
if read("request") ~= last or id == last then return reply(409,"busy") end
local f = assert(io.open(dir .. "request", "w"))
local ok = f:write(id,"\n",action,"\n",data,"\n")
if not f:close() or not ok then return 500 end
-- O_RDWR avoids blocking lighttpd on open if a worker was interrupted.
local pipe = assert(io.open(dir .. "wake", "r+"))
ok = pipe:write("1\n")
if not pipe:close() or not ok then return 500 end
return reply(202,id)
