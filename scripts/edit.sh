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
    cat > www/plan.cgi <<'HANDLER'
#!/bin/sh
set -eu
PATH=/opt/bin:/opt/sbin:/bin:/usr/bin
export PATH
cd "${0%/*}/.."
reject(){ printf 'Status: 403 Forbidden\r\nContent-Type: text/plain\r\n\r\nDenied\n'; exit 0; }
[ "${REQUEST_METHOD:-}" = POST ] && [ "${REMOTE_USER:-}" = kvas ] || reject
[ "${HTTP_ORIGIN:-}" = "$(cat origin)" ] && [ "${HTTP_X_KVAS_TOKEN:-}" = "$(cat token)" ] || reject
[ "${CONTENT_TYPE:-}" = text/plain ] || reject
case "${CONTENT_LENGTH:-}" in ''|*[!0-9]*) reject;; esac
[ "$CONTENT_LENGTH" -gt 64 ] && [ "$CONTENT_LENGTH" -le 16384 ] || reject
body=$(head -c "$CONTENT_LENGTH")
[ "${#body}" = "$CONTENT_LENGTH" ] || reject
printf '%s\n' "$body" > pending
printf 'Content-Type: text/plain\r\nCache-Control: no-store\r\n\r\nQUEUED\n'
HANDLER
    chmod 555 www/plan.cgi
    exit 0
fi
[ "$1" = review ] || die 'Invalid mode'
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
    if(++changes>50 || !valid(v) || key in ops || (op!="+" && op!="-"))stop()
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
backup=$(mktemp /opt/etc/.kvas-webui-backup.XXXXXX)
cp "$work/original" "$backup"
chmod 600 "$backup"
same "$backup" "$work/original" || die 'Backup failed'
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
    : > pending
    echo 'List verified. Check DNS and VPN separately.'
else
    if sort "$list" > "$work/actual" && same "$work/expected" "$work/actual"; then
        replace "$backup"
        "$kvas" update </dev/null > "$work/restore" 2>&1 || die 'Backup copied, service recovery not confirmed'
        die 'KVAS update failed. Previous list restored; check services.'
    fi
    die 'Unexpected list after update; inspect backup and current file before restoring'
fi
