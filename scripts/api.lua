-- A single lighttpd process owns submission. Only the worker publishes results.
local r = lighty.r
local h = r.req_header
r.resp_header["Cache-Control"] = "no-store"
r.resp_header["X-Frame-Options"] = "DENY"
r.resp_header["X-Content-Type-Options"] = "nosniff"
if r.req_attr["uri.path"] ~= "/api" then return 0 end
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
if r.req_attr["request.method"] ~= "POST" or r.req_env["REMOTE_USER"] ~= read("login")
    or h["Content-Type"] ~= "text/plain" or h["Origin"] ~= read("origin")
    or h["X-Kvas-Token"] ~= read("token") then return 403 end
local b = r.req_body
if b.len < 1 or b.len > 16450 then return 400 end
if not b.collect then return 0 end
local body = b.get
if not body or #body ~= b.len then return 400 end
local state = read("result")
if body == "status" then return reply(200, state) end
local id, action, data = body:match("^([a-f0-9]+) ([a-z]+)\n(.*)$")
if not id or #id ~= 32 or data:find("[^a-zA-Z0-9%+%-%*%.\n]") then return 400 end
if action == "refresh" then
    if data ~= "" then return 400 end
elseif action == "apply" then
    if #data <= 64 or #data > 16384 or not data:match("^[a-f0-9]+\n[+-]") then return 400 end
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
