-- mod_auth already rejected the request. Keep the denial, but let the form
-- show the error instead of triggering the browser's HTTP Basic dialog.
local r = lighty.r
if r.req_attr["uri.path"] == "/kvas/login" and r.resp_header["WWW-Authenticate"] then
    r.resp_header["WWW-Authenticate"] = ""
    r.resp_header["Cache-Control"] = "no-store"
    r.resp_header["Content-Type"] = "text/plain; charset=utf-8"
    r.resp_header["X-Kvas-Login"] = "denied"
    r.resp_body.set("denied")
    return 403
end
return 0
