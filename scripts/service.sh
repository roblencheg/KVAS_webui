#!/bin/sh
set -eu
umask 077
export LC_ALL=C
PATH=/opt/bin:/opt/sbin:/usr/bin:/usr/sbin:/bin:/sbin
export PATH
base=/opt/etc/kvas-webui
state=$base/state
app=$base/current
tls=/opt/etc/kvas-webui-tls
run=/tmp/kvas-webui-service
devices=/opt/etc/kvas-webui-devices
cli=/opt/bin/kvas-webui
init=/opt/etc/init.d/S99kvaswebui
die(){ echo "ERROR: $*" >&2; exit 1; }
[ "$(id -u)" = 0 ] || die 'Run from Entware root shell'
uid=$(id -u nobody)
[ "$uid" -gt 0 ] || die 'Invalid nobody account'
owned(){
    [ -d "$1" ] && [ ! -L "$1" ] &&
    ls -ldn "$1" | awk -v m="$2" 'NR==1{ok=($1==m && $3=="0")} END{exit !(NR==1 && ok)}'
}
check_devices(){
    owned "$devices" drwx--x--x && [ -f "$devices/.managed" ] || die 'Unknown device directory'
}
slots(){
    i=$2
    while [ "$i" -le "$3" ]; do
        file="$1/$i"
        if [ ! -e "$file" ]; then
            [ ! -L "$file" ] || die 'Unsafe session file'
            : > "$file"
            chown "$uid" "$file"
        fi
        [ ! -L "$file" ] && [ -f "$file" ] && ls -ldn "$file" | awk -v u="$uid" '$1=="-rw-------" && $2==1 && $3==u{ok=1} END{exit !ok}' || die 'Unsafe session permissions'
        i=$((i+1))
    done
}
sessions(){
    action=${1:-list}
    case "$action" in
        list|revoke-all) ;;
        revoke) case "${2:-}" in ''|*[!a-f0-9]*) die 'Expected session ID';; esac
            [ "${#2}" = 16 ] || die 'Expected 16 characters' ;;
        *) die 'Use devices list, devices revoke ID or devices revoke-all' ;;
    esac
    now=$(date +%s)
    found=0
    if [ -e "$devices" ]; then check_devices; slots "$devices" 1 12; fi
    if [ -e "$run" ]; then safe_run; owned "$run/sessions" drwx--x--x || die 'Invalid session directory'; slots "$run/sessions" 13 24; fi
    for file in "$devices"/[0-9]* "$run"/sessions/[0-9]*; do
        [ -f "$file" ] && [ ! -L "$file" ] && [ -s "$file" ] || continue
        if [ "$action" = revoke-all ]; then : > "$file"; continue; fi
        row=$(awk -v t="$now" 'NR==1 && length($1)==16 && $1~/^[a-f0-9]+$/ && $4~/^[0-9]+$/ && $4>t && $5~/^[a-zA-Z0-9\/-]+$/ {print $1,$5,"expires_unix=" $4}' "$file")
        [ -n "$row" ] || continue
        if [ "$action" = list ]; then
            case "$file" in "$devices"/*) echo "trusted $row";; *) echo "session $row";; esac
        elif [ "${row%% *}" = "$2" ]; then
            : > "$file"; found=1
        fi
    done
    [ "$action" != revoke ] || [ "$found" = 1 ] || die 'Session not found'
    [ "$action" = list ] || echo 'Revoked'
}
safe_run(){
    owned "$run" drwx--x--x && owned "$run/private" drwx------ || die 'Unsafe runtime directory'
}
alive(){
    [ -r "$run/private/$1.pid" ] || return 1
    read -r pid born < "$run/private/$1.pid" || return 1
    case "$pid" in ''|*[!0-9]*) return 1;; esac
    awk -v t="$born" '$22==t && $3!="Z"{live=1} END{exit !live}' 2>/dev/null < "/proc/$pid/stat"
}
remember(){
    awk 'NF>=22{print $1,$22}' "/proc/$2/stat" > "$run/private/$1.pid"
}
menu_start(){
    if [ -f "$state/menu.sha256" ]; then
        sh "$app/menu.sh" start || echo 'Menu skipped. WebUI remains available.' >&2
    fi
}
stop(){
    if [ -f "$app/menu.sh" ] && [ -d /tmp/kvas-menu ]; then sh "$app/menu.sh" stop; fi
    [ -e "$run" ] || return 0
    safe_run
    for name in web worker; do
        if alive "$name"; then
            if [ "$name" = worker ] && [ -s "$run/request" ]; then
                n=0
                while [ "$(head -n1 "$run/request")" != "$(awk '{print $1}' "$run/result")" ]; do
                    alive worker || break
                    [ "$n" -lt 60 ] || die 'Worker busy. Inspect KVAS before restarting.'
                    sleep 1; n=$((n+1))
                done
            fi
            kill "$pid" 2>/dev/null || :
            n=0
            while alive "$name"; do
                [ "$n" -lt 6 ] || die "Cannot stop $name"
                sleep 1; n=$((n+1))
            done
        fi
    done
    rm -rf "$run"
}
start(){
    if [ -e "$run" ]; then
        safe_run
        if alive worker && alive web; then echo 'Already running'; return; fi
        stop
    fi
    owned "$tls" drwx------ || die 'Check TLS directory'
    ip=$(cat "$state/ip")
    login=$(cut -d: -f1 "$state/users")
    case "$login" in ''|*[!a-zA-Z0-9_-]*) die 'Invalid user';; esac
    case "$ip" in ''|*[!0-9.]*) die 'Invalid IP';; esac
    openssl verify -purpose sslserver -CAfile "$tls/ca.pem" -verify_ip "$ip" "$tls/cert.pem" || die 'Check clock and TLS'
    if [ ! -e "$devices" ]; then
        mkdir "$devices"
        touch "$devices/.managed"
        chmod 711 "$devices"
    fi
    check_devices
    slots "$devices" 1 12
    mkdir "$run" || die 'Cannot create runtime'
    mkdir "$run/private" "$run/www"
    mkdir "$run/sessions"
    chmod 711 "$run" "$run/www" "$run/sessions"
    slots "$run/sessions" 13 24
    (
        cd "$run"
        trap '' HUP
        openssl x509 -in "$tls/ca.pem" -outform DER -out kvas-ca.cer
        chmod 444 kvas-ca.cer
        printf 'https://%s:8787\n' "$ip" > origin
        echo "$login" > login
        openssl rand -hex 24 > token
        echo 0 > request
        echo '0 ready' > result
        if command -v mkfifo >/dev/null; then mkfifo wake; else mknod wake p; fi
        cp "$app/login.html" login.html
        cp "$app/login-response.lua" login-response.lua
        cp "$app/api.lua" api.lua
        chmod 444 login-response.lua login.html origin login result api.lua
        chown "$uid" request wake token
        chmod 600 request wake
        chmod 400 token
        # Check the target crypt implementation with a random probe credential.
        secret=$(openssl rand -hex 20)
        printf '%s:' "$login" > users
        printf '%s\n' "$secret" | openssl passwd -6 -stdin >> users
        printf 'Authorization: Basic %s\nX-Kvas-Token: %s\nOrigin: https://%s:8787\n' \
            "$(printf '%s:%s' "$login" "$secret" | openssl base64 -A)" "$(cat token)" "$ip" > private/headers
        unset secret
        chown "$uid" users
        chmod 400 users
        cat > private/light.conf <<CONF
server.modules = ("mod_access","mod_openssl","mod_auth","mod_authn_file","mod_magnet")
server.username = "nobody"
server.bind = "$ip"
server.port = 8787
server.document-root = "$run/www"
server.follow-symlink = "disable"
server.stat-cache-engine = "disable"
server.max-connections = 8
server.max-keep-alive-idle = 3
server.max-request-size = 24
server.errorlog = "/dev/null"
index-file.names = ("index.html")
mimetype.assign = (".cer" => "application/pkix-cert", ".html" => "text/html; charset=utf-8")
ssl.engine = "enable"
ssl.pemfile = "$tls/cert.pem"
ssl.privkey = "$tls/key.pem"
auth.backend = "htpasswd"
auth.backend.htpasswd.userfile = "$run/users"
auth.require = ("/kvas/login" => ("method" => "basic", "realm" => "KVAS WebUI", "require" => "user=$login"))
\$HTTP["remoteip"] != "${ip%.*}.0/24" { url.access-deny = ("") }
magnet.attract-physical-path-to = ("$run/api.lua")
magnet.attract-response-start-to = ("$run/login-response.lua")
CONF
        sh "$app/worker.sh" "$app" "$state" "$uid" </dev/null >private/worker.log 2>&1 &
        remember worker $!
        n=0
        while [ ! -f private/ready ]; do
            alive worker && [ "$n" -lt 15 ] || { cat private/worker.log; die 'Snapshot failed'; }
            sleep 1; n=$((n+1))
        done
        lib="$app/runtime/lib"
        bin="$app/runtime/sbin/lighttpd"
        LD_LIBRARY_PATH="$lib:/opt/lib" "$bin" -m "$lib/lighttpd" -tt -f "$run/private/light.conf"
        LD_LIBRARY_PATH="$lib:/opt/lib" "$bin" -m "$lib/lighttpd" -D -f "$run/private/light.conf" </dev/null >/dev/null 2>private/start.log &
        remember web $!
        sleep 1
        alive web || { cat private/start.log; die 'Cannot bind panel. Stop the trial first.'; }
        awk -v u="$uid" '/^Uid:/{ok=($3==u)} END{exit !ok}' "/proc/$pid/status" || die 'Server UID'
        probe(){
            curl -q -sS --noproxy '*' --cacert "$tls/ca.pem" --max-time 6 --output private/response --write-out '%{http_code}' "$@"
        }
        url="https://$ip:8787"
        [ "$(probe "$url/kvas/")" = 200 ] && grep -q 'id="trust"' private/response && ! grep -Fq -f token private/response || die 'Public login check failed'
        [ "$(probe -D private/denied --data '' "$url/kvas/login")" = 403 ] &&
        grep -iq '^X-Kvas-Login: denied' private/denied &&
        ! grep -iq '^WWW-Authenticate:' private/denied || die 'Login response check failed'
        rm -f private/denied
        [ "$(probe "$url/kvas/api")" = 401 ] || die 'Authentication required'
        [ "$(probe -H "@$run/private/headers" -H 'X-Kvas-Remember: no' --data '' -c private/jar "$url/kvas/login")" = 200 ] || die 'Login check failed'
        sed '/^Authorization:/d' private/headers > private/session
        mv private/session private/headers
        [ "$(probe -b private/jar -H "@$run/private/headers" "$url/kvas/")" = 200 ] || die 'SHA512-crypt login check failed'
        if ! grep -Fq -f token private/response; then
            if grep -q 'id="trust"' private/response; then die 'Login page returned after authentication'; fi
            die "Instance token missing (received $(wc -c < private/response) bytes, snapshot $(wc -c < panel.html) bytes)"
        fi
        [ "$(sha256sum private/response | cut -d' ' -f1)" = "$(sha256sum panel.html | cut -d' ' -f1)" ] || die 'Snapshot response incomplete'
        [ "$(probe -b private/jar -H "@$run/private/headers" -H 'Content-Type: text/plain' --data status "$url/kvas/api")" = 200 ] &&
        [ "$(cat private/response)" = '0 ready' ] || die 'API check failed'
        check=$(openssl rand -hex 16)
        printf '%s refresh\n' "$check" > private/probe
        [ "$(probe -b private/jar -H "@$run/private/headers" -H 'Content-Type: text/plain' --data-binary @private/probe "$url/kvas/api")" = 202 ] ||
            die 'Cannot submit snapshot request'
        n=0
        while [ "$(cat result)" != "$check ok" ]; do
            alive worker && [ "$n" -lt 12 ] || die 'Worker did not refresh snapshot'
            sleep 1; n=$((n+1))
        done
        [ "$(probe -b private/jar -H "@$run/private/headers" -H 'Content-Type: text/plain' --data logout "$url/kvas/api")" = 200 ] || die 'Logout check failed'
        [ "$(probe -b private/jar "$url/kvas/api")" = 401 ] || die 'Session revocation failed'
        echo 'HTTPS, login, refresh and revocation OK'
        rm -f private/headers private/response private/probe private/jar
        cp "$state/users" private/newuser
        chown "$uid" private/newuser
        chmod 400 private/newuser
        mv private/newuser users
        echo "KVAS WebUI 1.0.0-rc2 OK  $url/  user=$login"
    )
}
credentials(){
    printf 'Login [kvas]: '
    IFS= read -r user
    user=${user:-kvas}
    case "$user" in *[!a-zA-Z0-9_-]*) die 'Use letters, digits, - or _';; esac
    [ "${#user}" -le 32 ] || die 'Login too long'
    echo 'Use a unique password of at least 14 characters.'
    hash=$(openssl passwd -6)
    case "$hash" in '$6$'*) ;; *) die 'Password error';; esac
    printf '%s:%s\n' "$user" "$hash" > "$state/users.new"
    mv "$state/users.new" "$state/users"
}
managed(){
    owned "$base" drwx------ && [ -f "$base/.managed" ] || die 'Unknown installation'
}
cmd=${1:-status}
if [ "$cmd" != install ]; then managed; fi
case "$cmd" in
    devices) shift; sessions "$@" ;;
    menu)
        case "${2:-status}" in
            status|enable|disable) sh "$app/menu.sh" "${2:-status}" ;;
            *) die 'Use menu enable|disable|status' ;;
        esac ;;
    start) trap 'stop' EXIT; start; trap - EXIT; menu_start ;;
    stop) stop ;;
    restart) stop; trap 'stop' EXIT; start; trap - EXIT; menu_start ;;
    status)
        [ -d "$run" ] || die "Stopped"
        safe_run
        for name in web worker; do
            alive "$name" || die "$name stopped"
            echo "$name PID $pid"
            grep -E '^(VmRSS|RssAnon):' "/proc/$pid/status"
            awk '{print "CPU ticks:",$14+$15}' "/proc/$pid/stat"
        done ;;
    certificate|diagnose)
        openssl x509 -in "$tls/ca.pem" -noout -subject -dates -sha256 -fingerprint
        if [ "$cmd" = diagnose ]; then
            openssl version
            opkg list-installed | grep -E '^(libopenssl|libpcre2|kvas) ' || :
            if alive web; then
                awk '/libssl|libcrypto|libpcre/{print $NF}' "/proc/$pid/maps" | sort -u
            fi
            sh "$app/service.sh" status
        fi ;;
    password) credentials; stop; sessions revoke-all; start; menu_start ;;
    remove)
        stop
        if [ -e "$devices" ]; then check_devices; rm -rf "$devices"; fi
        if [ -f "$init" ]; then grep -qx '# KVAS-WebUI managed' "$init" || die 'Unrelated init file'; rm "$init"; fi
        if [ "$(readlink "$cli" || :)" = "$init" ]; then rm "$cli"; fi
        rm -rf "$base/current" "$base/previous"
        rm -f "$state/users" "$state/menu.sha256"
        echo "Service removed. TLS and recovery data retained in $tls and $state" ;;
    rollback)
        old=$base/previous
        [ -s "$old/service.sh" ] && [ -s "$old/api.lua" ] && [ -s "$old/worker.sh" ] || die 'No previous version'
        swap=$(mktemp -d "$base/swap.XXXXXX")
        stop
        mv "$app" "$swap/current"
        if mv "$old" "$app" && sh "$app/service.sh" start; then
            mv "$swap/current" "$old"
            rmdir "$swap"
        else
            if [ -d "$app" ]; then mv "$app" "$old"; fi
            mv "$swap/current" "$app"
            rmdir "$swap"
            sh "$app/service.sh" start
            die 'Rollback failed'
        fi ;;
    install|update)
        here=$(cd "$(dirname "$0")" && pwd)
        if [ "$here" = "$app" ]; then
            [ "$cmd" = update ] || die 'Use update'
            digest=${2:-}
            case "$digest" in *[!0-9a-fA-F]*) die 'Invalid hash';; esac
            [ "${#digest}" = 64 ] || die 'Usage: kvas-webui update SHA256 (see README)'
            installer=$(mktemp /tmp/kvas-install.XXXXXX)
            trap 'rm -f "$installer"' EXIT
            curl -q -fsSL --proto '=https' --proto-redir '=https' --max-time 60 "https://raw.githubusercontent.com/roblencheg/KVAS_webui/main/install.sh?sha256=$digest" -o "$installer"
            echo "$digest  $installer" | sha256sum -c -
            sh "$installer" update
            exit
        fi
        if [ -e "$cli" ] || [ -L "$cli" ]; then
            [ "$(readlink "$cli" || :)" = "$init" ] || die 'Unrelated CLI file'
        fi
        [ -d /opt/etc/init.d ] || die 'Entware init.d is missing'
        if [ "$cmd" = install ]; then
            ip=${2:-192.168.1.1}
            [ ! -e "$init" ] && [ ! -L "$init" ] || die 'Init file exists. Use update.'
            if [ -e "$base" ]; then managed; else mkdir "$base"; touch "$base/.managed"; fi
            mkdir -p "$state"
            [ ! -e "$base/current" ] || die 'Already installed'
        else
            ip=$(cat "$state/ip")
            grep -qx '# KVAS-WebUI managed' "$init" || die 'Invalid init file'
        fi
        stage=$(mktemp -d "$base/stage.XXXXXX")
        trap 'rm -rf "$stage"' EXIT
        for f in trial.sh edit.sh snapshot.sh control.sh tasks.sh worker.sh service.sh menu.sh api.lua login.html login-response.lua; do cp "$here/$f" "$stage/$f"; done
        sh "$stage/trial.sh" "$ip" mipselsf-k3.4 edit local-tls stage
        if [ "$cmd" = install ]; then
            credentials
            echo "$ip" > "$state/ip"
        else
            stop
            rm -rf "$base/previous"
            mv "$app" "$base/previous"
        fi
        mv "$stage" "$app" || { [ ! -d "$base/previous" ] || mv "$base/previous" "$app"; exit 1; }
        trap - EXIT
        if ! sh "$app/service.sh" start; then
            mv "$app" "$stage"
            if [ -d "$base/previous" ]; then
                mv "$base/previous" "$app"
                sh "$app/service.sh" start
            fi
            rm -rf "$stage"
            die 'Activation failed'
        fi
        if [ "$cmd" = install ]; then
            printf '%s\n' '#!/bin/sh' '# KVAS-WebUI managed' 'exec /bin/sh /opt/etc/kvas-webui/current/service.sh "$@"' > "$base/init"
            chmod 755 "$base/init"
            mv "$base/init" "$init"
        fi
        [ -L "$cli" ] || ln -s "$init" "$cli"
        if [ "$cmd" = install ] && [ "$ip" = 192.168.1.1 ]; then
            printf 'Добавить КВАС в меню Keenetic? [Y/n] '
            if IFS= read -r choice; then
                case "$choice" in
                    ''|y|Y|yes|да|Да) sh "$app/menu.sh" enable || echo 'Menu skipped. WebUI remains available.' >&2 ;;
                esac
            fi
        fi ;;
    *) die 'Use install, update SHA256, rollback, certificate, diagnose, menu, devices, status, start, stop, restart, password or remove' ;;
esac
