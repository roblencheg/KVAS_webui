#!/bin/sh
# Executed separately from the unprivileged request handler.
set -eu
umask 077
export LC_ALL=C
PATH=/opt/bin:/opt/sbin:/usr/bin:/usr/sbin:/bin:/sbin
export PATH
die(){ echo "ERROR: $*" >&2; exit 1; }
if [ "$1" = setup ]; then
    : > pending
    printf '%s\n' "https://$2:8787" > origin
    openssl rand -hex 24 > token
    chown "$3" pending token origin
    chmod 400 token origin
    chmod 600 pending
    cat > plan.lua <<'HANDLER'
local r = lighty.r
local h = r.req_header
local dir = r.req_attr["physical.doc-root"] .. "/../"
local function line(name)
    local f = assert(io.open(dir .. name, "r"))
    local value = assert(f:read("*l"))
    f:close()
    return value
end
if r.req_attr["request.method"] ~= "POST" or r.req_env["REMOTE_USER"] ~= "kvas"
    or h["Content-Type"] ~= "text/plain" or h["Origin"] ~= line("origin")
    or h["X-Kvas-Token"] ~= line("token") then return 403 end
local b = r.req_body
if b.len <= 64 or b.len > 16384 then return 403 end
if not b.collect then return 0 end
local body = b.get
if not body or #body ~= b.len then return 400 end
local f = assert(io.open(dir .. "pending", "w"))
local ok = f:write(body, "\n")
if not f:close() or not ok then return 500 end
r.resp_header["Cache-Control"] = "no-store"
r.resp_header["Content-Type"] = "text/plain"
r.resp_body.set("QUEUED")
return 200
HANDLER
    chmod 444 plan.lua
    exit 0
fi
case "$1" in review|restore) ;; *) die 'Invalid mode';; esac
# Only the service worker passes a private absolute state directory.
state=${2:-}
[ "$1" != restore ] || [ -n "$state" ] || die 'No restore point'

list=/opt/etc/hosts.list
kvas=/opt/bin/kvas
[ -f "$list" ] && [ ! -L "$list" ] || die 'No regular list'
[ -x "$kvas" ] && grep -qx 'SETUP_FINISHED=true' /opt/etc/kvas.conf || die 'KVAS setup incomplete'
work=$(mktemp -d /tmp/kvas-review.XXXXXX)
next=
locked=
lock=/opt/etc/.kvas-webui.lock
cleanup(){
    [ -z "$next" ] || rm -f "$next"
    [ -z "$locked" ] || rmdir "$lock"
    rm -rf "$work"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
hash(){ sha256sum "$1" | awk '{print $1}'; }
same(){
    a=$(hash "$1")
    [ "${#a}" = 64 ] && [ "$a" = "$(hash "$2")" ]
}
head -c 16386 pending > "$work/input"
[ -s "$work/input" ] || die 'Send a plan from the browser first'
[ "$(wc -c < "$work/input")" -le 16385 ] || die 'Plan too large'
tr -cd 'a-zA-Z0-9.*+\n-' < "$work/input" > "$work/checked"
same "$work/input" "$work/checked" || die 'Invalid characters'
base=$(head -n1 "$work/input")
[ "${#base}" = 64 ] && [ "$base" = "$(hash "$list")" ] || die 'List has changed. Refresh with r.'
cp "$list" "$work/original"
[ "$(hash "$work/original")" = "$base" ] || die 'List changed'
if [ "$1" = restore ]; then
    [ -f "$state/undo" ] && [ "$(head -n1 "$state/undo")" = "$base" ] || die 'No matching restore point'
    tail -n +2 "$state/undo" > "$work/proposed"
    [ -s "$work/proposed" ] || die 'Empty backup'
else
awk '
function valid(s, a,n,i) {
    sub(/^\*\./,"",s)
    if(length(s)>253 || s !~ /[a-zA-Z]/) return 0
    n=split(s,a,"[.]")
    for(i=1;i<=n;i++) if(length(a[i])>63 || a[i]!~/^[a-zA-Z0-9-]+$/ || a[i]~/^-|-$/)return 0
    return n>=2 && a[n]~/[a-zA-Z]/
}
function stop(){err=1;exit 1}
NR==FNR {
    if(FNR==1)next
    op=substr($0,1,1);v=substr($0,2);key=tolower(v)
    if(++changes>500 || !valid(v) || key in ops || (op!="+" && op!="-"))stop()
    ops[key]=op; value[key]=v;next
}
{
    key=tolower($0)
    if(ops[key]=="-"){if(++removed[key]>1 || $0!=value[key])stop();next}
    if(ops[key]=="+")stop()
    print;count++
}
END{
    if(err || !changes)exit 1
    for(k in value)if(ops[k]=="+"){print value[k];count++}else if(!removed[k])exit 1
    if(!count)exit 1
}' "$work/input" "$work/original" > "$work/proposed" || die 'Invalid, conflicting or empty change set'
fi
[ "$(wc -c < "$work/proposed")" -le 262144 ] || die 'Result too large'
# Refuse if the installed KVAS cleanup could silently drop existing records.
normalize(){
    sed 's/#.*//; /^$/d; s/^\.//g' "$1" | sort -u
}
normalize "$work/original" > "$work/norm"
sort "$work/original" > "$work/raw"
same "$work/norm" "$work/raw" || die 'Manual review required: comments, duplicates or nonstandard records'
normalize "$work/proposed" > "$work/expected"
echo 'Review exact changes (+ add, - delete):'
sed '1d' "$work/input"
echo 'KVAS update may interrupt DNS/VPN. Type APPLY to write, anything else cancels.'
read -r confirm || exit 1
[ "$confirm" = APPLY ] || {  : > pending; echo 'Cancelled'; exit 1; }
mkdir "$lock" || die 'Editor locked'
locked=yes
[ "$(hash "$list")" = "$base" ] || die 'Stale snapshot'
if [ -n "${KVAS_AUTO:-}" ]; then
    sh "$KVAS_AUTO" auto "$state" || die 'Automatic backup failed'
fi
if [ -n "$state" ]; then
    backup="$state/before.new"
else
    backup=$(mktemp /opt/etc/.kvas-webui-backup.XXXXXX)
fi
cp "$work/original" "$backup"
chmod 600 "$backup"
same "$backup" "$work/original" || die 'Backup failed'
if [ -n "$state" ]; then
    mv -f "$backup" "$state/before"
    backup="$state/before"
fi
echo "Backup: $backup"
replace(){
    next=$(mktemp /opt/etc/.webui-list.XXXXXX)
    cat "$1" > "$next"
    chmod 600 "$next"
    mv -f "$next" "$list"
    next=
}
[ "$(hash "$list")" = "$base" ] || die 'Concurrent update'
replace "$work/proposed"
if "$kvas" update </dev/null > "$work/log" 2>&1 && sort "$list" > "$work/actual" && same "$work/expected" "$work/actual"; then
    if [ -n "$state" ]; then
        hash "$list" > "$state/undo.new"
        cat "$backup" >> "$state/undo.new"
        mv -f "$state/undo.new" "$state/undo"
    fi
    : > pending
    echo 'List verified. Check DNS and VPN separately.'
else
    if sort "$list" > "$work/actual" && same "$work/expected" "$work/actual"; then
        replace "$backup"
        "$kvas" update </dev/null > "$work/restore" 2>&1 || die 'Backup copied, service recovery not confirmed'
        sort "$list" > "$work/restored"
        same "$work/restored" "$work/raw" || die 'Restored list differs. Check backup'
        die 'KVAS update failed. Previous list restored; check services.'
    fi
    die 'Unexpected list after update; inspect backup and current file before restoring'
fi
