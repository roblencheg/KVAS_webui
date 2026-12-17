#!/bin/sh
# Temporary HTTPS viewer with optional SSH-confirmed edits. Run in an interactive Entware shell.
set -eu
umask 077
PATH=/opt/bin:/opt/sbin:/usr/bin:/usr/sbin:/bin:/sbin
export PATH
export LC_ALL=C
fail() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
ip=${1:-127.0.0.1}
case "$ip" in
    127.0.0.1|192.168.*|10.*|172.1[6-9].*|172.2[0-9].*|172.3[01].*) ;;
    *) fail 'Expected a private LAN IPv4 address' ;;
esac
case "$ip" in *[!0-9.]*) fail 'Invalid IPv4';; esac
printf '%s\n' "$ip" | awk -F. 'NF!=4{exit 1}{for(i=1;i<=4;i++) if($i=="" || $i>255 || $i~/^0[0-9]/)exit 1}' || fail 'Invalid IPv4'
here=$(cd "$(dirname "$0")" && pwd)
[ -r "$here/snapshot.sh" ] || fail 'Place snapshot.sh beside trial.sh'
for tool in openssl awk tar sha256sum mktemp; do
    command -v "$tool" >/dev/null || fail "Missing $tool"
done
[ "$(id -u)" = 0 ] || fail 'Use the Entware root shell'
uid=$(id -u nobody) || fail 'No nobody account'
[ "$uid" -gt 0 ] || fail 'Unsafe nobody account'
available(){
    awk '/^MemAvailable:/ {print $2; exit}' /proc/meminfo
}
before=$(available)
tmp=$(mktemp -d /tmp/kvas-ui.XXXXXX) || exit 1
pid=
cleanup() {
    trap - EXIT INT TERM HUP
    if [ -n "$pid" ]; then
        kill "$pid" 2>/dev/null || :
        wait "$pid" 2>/dev/null || :
    fi
    cd /
    rm -rf "$tmp"
}
trap cleanup EXIT
trap 'exit 1' INT TERM HUP
cd "$tmp"
mkdir packages www
extra=
if [ "${3:-}" = edit ]; then
    [ -r "$here/edit.sh" ] || fail 'Missing edit.sh'
    extra="lighttpd-mod-magnet liblua"
    if [ "${5:-}" = stage ]; then extra="$extra libopenssl"; fi
    if [ "${5:-}" = stage ] && opkg list-installed | grep -q '^libpcre2 - 10[.]42-'; then
        extra="$extra libpcre2"
    fi
fi
feed=${2:-}
case "$feed" in
    "") ;;
    mipselsf-k3.4)
        opkg print-architecture | grep -q '^arch mipsel-3[.]4 ' || fail 'Expected mipsel-3.4'
        base="https://bin.entware.net/$feed"
        ;;
    *) fail 'Unsupported HTTPS feed' ;;
esac
fetch_https() {
    curl -q -fsSL --proto '=https' --proto-redir '=https' --connect-timeout 10 --max-time 90 "$base/$1" -o "$2" ||
        fail "HTTPS download failed for $1"
}
get_https_package() {
    if [ ! -f "$tmp/records" ]; then
        fetch_https Packages.gz "$tmp/index.gz"
        gzip -t "$tmp/index.gz" || fail 'Invalid Packages.gz'
        gzip -dc "$tmp/index.gz" | awk '
            {sub(/\r$/, "")}
            /^Package: / {p=$2; f=h=""}
            /^Filename: / {f=$2; sub(/^\.\//,"",f)}
            tolower($1)=="sha256sum:" {h=tolower($2)}
            p ~ /^(libopenssl|liblua|libpcre2|lighttpd(-mod-(auth|authn_file|openssl|magnet))?)$/ && f && h {
                print p, f, h; p=""
            }' > "$tmp/records"
        rm -f "$tmp/index.gz"
    fi
    record=$(awk -v name="$pkg" '$1==name {print $2,$3}' "$tmp/records")
    file=${record%% *}
    expected=${record#* }
    case "$file" in
        "" ) fail "No SHA256 record for $pkg in HTTPS index" ;;
        *[!a-zA-Z0-9_.+-]*) fail 'Invalid package filename' ;;
        "${pkg}_"*_mipsel-3.4.ipk) ;;
        *) fail "Unexpected architecture or filename for $pkg" ;;
    esac
    [ "${#expected}" = 64 ] || fail "Invalid SHA256 record for $pkg"
    printf 'SHA256sum: %s\n' "$expected" > meta
    fetch_https "$file" "$file"
}
get_package() {
    pkg=$1
    mkdir "$tmp/packages/$pkg"
    cd "$tmp/packages/$pkg"
    if [ -n "$feed" ]; then
        get_https_package
    else
        opkg info "$pkg" > meta
        if ! grep -iq "^SHA256sum:" meta; then
            for index in /opt/var/opkg-lists/* /opt/var/lib/opkg/lists/*; do
                [ -f "$index" ] || continue
                awk -v p="$pkg" '/^Package: / {matchpkg=($2==p)} matchpkg && tolower($1)=="sha256sum:" {print}' "$index" >> meta
            done
        fi
        opkg download "$pkg" || fail "Cannot download $pkg"
    fi
    set -- ./*.ipk
    [ "$#" = 1 ] && [ -f "$1" ] || fail "Missing archive for $pkg"
    hash=$(sha256sum "$1" | awk '{print $1}')
    [ -n "$hash" ] && [ "${#hash}" = 64 ] || fail "Cannot hash $pkg"
    grep -iq '^SHA256sum:' meta || fail "No SHA256 in local metadata for $pkg"
    awk -v h="$hash" 'tolower($1)=="sha256sum:" && tolower($2)==h {ok=1} END{exit !ok}' meta ||
        fail "SHA256 mismatch for $pkg. Refusing to unpack."
    echo "$pkg: SHA256 OK"
    if tar -tzf "$1" > files 2>/dev/null; then
        member=$(awk '/^(\.\/)?data\.tar\.gz$/{print;exit}' files)
        [ -n "$member" ] || fail 'Unsupported IPK data archive'
        tar -xOzf "$1" "$member" > data.gz
    else
        ar p "$1" data.tar.gz > data.gz || fail 'Unsupported IPK or missing ar'
    fi
    tar -xzf data.gz -C "$tmp/packages"
    rm -f "$1" data.gz meta files
    cd "$tmp"
}
bin=/opt/sbin/lighttpd
mods=/opt/lib/lighttpd
if [ -n "$extra" ] || [ ! -x "$bin" ] || [ ! -f "$mods/mod_auth.so" ] || [ ! -f "$mods/mod_authn_file.so" ] || [ ! -f "$mods/mod_openssl.so" ]; then
    for pkg in lighttpd lighttpd-mod-auth lighttpd-mod-authn_file lighttpd-mod-openssl $extra; do
        get_package "$pkg"
    done
    bin="$tmp/packages/opt/sbin/lighttpd"
    mods="$tmp/packages/opt/lib/lighttpd"
fi
LD_LIBRARY_PATH="$tmp/packages/opt/lib:/opt/lib" "$bin" -v || fail 'Check package dependencies or /tmp execution permissions'
if [ -n "$extra" ]; then
    sh "$here/edit.sh" setup "$ip" "$uid"
    KVAS_EDIT_TOKEN=$(cat token)
    export KVAS_EDIT_TOKEN
fi
sh "$here/snapshot.sh" > www/index.html
pass=$(openssl rand -hex 12)
[ "${#pass}" = 24 ] || fail 'Cannot generate password'
hash=$(printf '%s\n' "$pass" | openssl passwd -apr1 -stdin)
printf 'kvas:%s\n' "$hash" > users
trust="$tmp/cert.pem"
case "${4:-}" in
    "")
        openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 1 \
            -subj "/CN=$ip" -addext "subjectAltName=IP:$ip" -keyout key.pem -out cert.pem
        ;;
    local-tls)
        tls=/opt/etc/kvas-webui-tls
        if [ ! -e "$tls" ]; then
            # The issuer key lives only in the private temporary directory.
            mkdir issuer
            openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -sha256 -days 366 \
                -subj "/CN=KVAS WebUI Local $ip" -keyout issuer/key -out ca.pem \
                -addext 'basicConstraints=critical,CA:TRUE,pathlen:0' \
                -addext 'keyUsage=critical,keyCertSign,cRLSign' \
                -addext 'extendedKeyUsage=serverAuth'
            openssl req -new -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes \
                -subj "/CN=$ip" -keyout key.pem -out issuer/request
            cat > issuer/extensions <<EXT
basicConstraints=critical,CA:FALSE
keyUsage=critical,digitalSignature
extendedKeyUsage=serverAuth
subjectAltName=IP:$ip
subjectKeyIdentifier=hash
authorityKeyIdentifier=keyid,issuer
EXT
            openssl x509 -req -in issuer/request -CA ca.pem -CAkey issuer/key -set_serial 1 \
                -days 365 -sha256 -extfile issuer/extensions -out cert.pem
            rm -rf issuer
            openssl verify -purpose sslserver -verify_ip "$ip" -CAfile ca.pem cert.pem
            mkdir -m 700 "$tls" || fail 'Cannot create private TLS directory'
            cp ca.pem cert.pem key.pem "$tls/"
        else
            # Entware BusyBox may lack stat -c. Require numeric owner and exact mode.
            [ -d "$tls" ] && [ ! -L "$tls" ] &&
                ls -ldn "$tls" | awk 'NR==1 {ok=($1=="drwx------" && $3=="0")} END {exit !(NR==1 && ok)}' ||
                fail 'Expected a root-only TLS directory (0700)'
            for f in ca.pem cert.pem key.pem; do
                [ -f "$tls/$f" ] && [ ! -L "$tls/$f" ] || fail 'Incomplete TLS store'
                cp "$tls/$f" "$f"
            done
        fi
        openssl verify -purpose sslserver -verify_ip "$ip" -CAfile ca.pem cert.pem ||
            fail 'Check router clock, certificate expiry and LAN IP. See docs/trial.md'
        openssl x509 -in ca.pem -outform DER -out ca.der
        echo "CA SHA256: $(sha256sum ca.der | awk '{print $1}')"
        openssl x509 -in cert.pem -noout -enddate
        trust="$tmp/ca.pem"
        ;;
    *) fail 'Unknown TLS mode' ;;
esac
# Provision verified binaries and local TLS once, without starting a trial server.
if [ -n "${5:-}" ]; then
    [ "$5" = stage ] && [ "$4" = local-tls ] && [ -n "$extra" ] && [ -n "$feed" ] || fail 'Invalid stage'
    # Scope the new ABI-compatible libraries to the WebUI process.
    for so in libssl.so.3 libcrypto.so.3; do
        [ -s "packages/opt/lib/$so" ] && [ ! -L "packages/opt/lib/$so" ] || fail "Missing private $so"
    done
    version=$(LD_LIBRARY_PATH="$tmp/packages/opt/lib:/opt/lib" openssl version) || fail 'Private OpenSSL check failed'
    case "$version" in
        *"Library: "*) version=${version##*Library: }; version=${version%?} ;;
    esac
    case "$version" in
        "OpenSSL 3.5."*) echo "WebUI TLS: $version" ;;
        *) fail "Expected OpenSSL 3.5 LTS, got $version" ;;
    esac
    cp -R packages/opt "$here/runtime"
    exit 0
fi
cat > trial.conf <<CONF
server.modules = ("mod_access", "mod_openssl", "mod_auth", "mod_authn_file")
server.bind = "$ip"
server.port = 8787
server.username = "nobody"
server.document-root = "$tmp/www"
server.stat-cache-engine = "disable"
server.max-connections = 8
server.max-keep-alive-idle = 3
server.follow-symlink = "disable"
index-file.names = ("index.html")
mimetype.assign = (".html" => "text/html; charset=utf-8")
ssl.engine = "enable"
ssl.pemfile = "$tmp/cert.pem"
ssl.privkey = "$tmp/key.pem"
auth.backend = "htpasswd"
auth.backend.htpasswd.userfile = "$tmp/users"
auth.require = ("/" => ("method" => "basic", "realm" => "KVAS", "require" => "user=kvas"))
CONF
# Restrict clients to the same /24 even if a router forwards other subnets.
printf '$HTTP["remoteip"] != "%s.0/24" { url.access-deny = ("") }\n' "${ip%.*}" >> trial.conf
if [ -n "$extra" ]; then
    cat >> trial.conf <<CONF
server.modules += ("mod_magnet")
server.max-request-size = 24
\$HTTP["url"] == "/plan" {
    magnet.attract-physical-path-to = ("$tmp/plan.lua")
}
CONF
fi
chmod 711 "$tmp"
chown "$uid" users www/index.html
chmod 400 users www/index.html cert.pem key.pem
chmod 711 www
start_server(){
    LD_LIBRARY_PATH="$tmp/packages/opt/lib:/opt/lib" "$bin" -m "$mods" -tt -f "$tmp/trial.conf" || fail 'Configuration check failed'
    LD_LIBRARY_PATH="$tmp/packages/opt/lib:/opt/lib" "$bin" -m "$mods" -D -f "$tmp/trial.conf" &
    pid=$!
    sleep 1
    kill -0 "$pid" 2>/dev/null || fail 'Start failed'
    awk -v u="$uid" '/^Uid:/{ok=($3==u)} END{exit !ok}' "/proc/$pid/status" || fail 'Privileges not dropped'
}
probe_http(){
    curl -q --silent --show-error --noproxy '*' --http1.1 --max-time 6 \
        --cacert "$trust" --output "$tmp/result" --write-out '%{http_code}' "$@"
}
probe_access(){
    url="https://$ip:8787"
    code=$(probe_http "$url/") || fail 'Local HTTPS check failed'
    echo "AUTH anonymous: HTTP $code (expected 401)"
    [ "$code" = 401 ] || fail 'Expected an authentication challenge'
    code=$(probe_http --header "@$tmp/probe.headers" "$url/") || fail 'Authenticated HTTPS check failed'
    echo "AUTH login: HTTP $code (expected 200)"
    [ "$code" = 200 ] || fail 'Login failed before PLAN. No plan submitted.'
    grep -Fq -f "$tmp/token" "$tmp/result" || fail 'Wrong session in authenticated response'
}
probe_plan(){
    # Exercise the same endpoint as the browser. No real list hash or KVAS commands.
    probe=0000000000000000000000000000000000000000000000000000000000000000
    probe="$probe
+probe.invalid"
    : > pending
    code=$(probe_http --header "@$tmp/probe.headers" --header "Origin: $url" \
        --header 'Content-Type: text/plain' --data-binary "$probe" "$url/plan") || code=000
    echo "PLAN POST: HTTP $code"
    received=$(head -c 100 pending)
    : > pending
    [ "$code" = 200 ] && [ "$(cat result)" = QUEUED ] && [ "$received" = "$probe" ]
}
if [ -n "$extra" ]; then
    command -v curl >/dev/null || fail 'curl required for the PLAN self-test'
    # Keep the credentials out of curl's argument list and the document root.
    basic=$(printf 'kvas:%s' "$pass" | openssl base64 -A)
    [ "${#basic}" = 40 ] || fail 'Basic credential encoding failed'
    printf 'Authorization: Basic %s\nX-Kvas-Token: %s\n' "$basic" "$KVAS_EDIT_TOKEN" > probe.headers
    unset basic
    start_server
    probe_access
    probe_plan || fail 'Plan self-test failed. KVAS was not changed.'
    echo 'PLAN OK (queue cleared)'
    rm -f probe.headers result
else
    start_server
fi
printf 'URL: https://%s:8787/\nUser: kvas\nPassword: %s\n' "$ip" "$pass"
openssl x509 -in cert.pem -noout -fingerprint -sha256
unset pass hash
memory(){
    awk '/^(VmRSS|VmHWM|RssAnon|RssFile|RssShmem):/{print}' "/proc/$pid/status"
    for name in smaps_rollup smaps; do
        [ -r "/proc/$pid/$name" ] || continue
        if awk '/^Pss:/ {p+=$2;n++}
            /^Private_(Clean|Dirty):/ {u+=$2;m++}
            END {if(!n)exit 1; print "PSS_KiB:",p; if(m)print "Private_KiB:",u}' "/proc/$pid/$name" 2>/dev/null; then
            return 0
        fi
    done
    echo 'PSS_KiB: unavailable'
    if [ -r "/proc/$pid/statm" ]; then
        awk '$2>0 {print "Resident_pages:",$2,"File_or_shared_pages:",$3}' "/proc/$pid/statm" || :
    fi
}
ticks(){
    awk 'FILENAME==ARGV[1] {p=$14+$15; next}
        /^cpu / {for(i=2;i<=9;i++) total+=$i}
        /^cpu[0-9]+ / {cores++}
        END{printf "%.0f %.0f %d\n",p,total,cores}' "/proc/$pid/stat" /proc/stat
}
echo 'Open the URL, verify the fingerprint, log in, close the tab and press Enter.'
echo 'Type r and Enter to rebuild the snapshot, or just Enter to measure and stop.'
if [ -n "$extra" ]; then echo 'p: review pending edits. Only APPLY writes changes.'; fi
while IFS= read -r answer; do
    if [ "$answer" = p ] && [ -n "$extra" ]; then
        if [ ! -s pending ]; then echo 'No plan in queue. Send it from the browser first.'; continue; fi
        if sh "$here/edit.sh" review; then answer=r; else continue; fi
    fi
    case "$answer" in
        '') break ;;
        r|R)
            if sh "$here/snapshot.sh" > "$tmp/new.html" &&
               chown "$uid" "$tmp/new.html" && chmod 400 "$tmp/new.html" &&
               mv -f "$tmp/new.html" "$tmp/www/index.html"; then
                echo 'Snapshot updated. Reload the browser tab (Ctrl+F5).'
            else
                echo 'Refresh failed. Previous snapshot retained.' >&2
            fi ;;
        *) echo 'Enter r to refresh or press Enter to stop.' ;;
    esac
done
echo 'Waiting for connections to close, then measuring 30 seconds of idle time...'
sleep 5
start=$(ticks)
sleep 30
finish=$(ticks)
echo '=== KVAS REPORT ==='
echo "MemAvailable_before_KiB: ${before:-unknown}"
echo "MemAvailable_running_KiB: $(available)"
memory
echo "$start $finish" | awk 'NF==6 && $5>$2 && $4>=$1 && $3==$6 && $3>0 {
    print "CPU_ticks_delta:",$4-$1
    printf "CPU_all: %.3f%% of total CPU capacity\n",100*($4-$1)/($5-$2)
    ok=1
} END{if(!ok)print "CPU_all: unavailable"}'
kill "$pid"
wait "$pid" || :
pid=
cd /
rm -rf "$tmp"
trap - EXIT INT TERM HUP
sleep 2
echo "MemAvailable_after_KiB: $(available)"
echo '=== END REPORT ==='
