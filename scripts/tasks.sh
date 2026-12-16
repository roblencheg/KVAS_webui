#!/bin/sh
# Executed from the private FIFO worker. Never evaluate web data or configuration.
set -eu
umask 077
export LC_ALL=C
action=$1
state=$2
cfg=/opt/etc/kvas.conf
ads=/opt/etc/adblock
sources=$ads/sources.list
except=$ads/exception.list
block=$ads/ads.hosts.list
hosts=/opt/etc/hosts.list
dns=/opt/etc/dnsmasq.conf
lib=/opt/apps/kvas/bin/libs/vpn
init=/opt/etc/init.d/S56dnsmasq
lock=/opt/etc/.kvas-webui.lock
die(){ echo "$1" >&2; exit 1; }
hash(){ sha256sum "$1" | awk '{print $1}'; }
field(){ awk -F= -v name="$1" '$1==name{print $2;exit}' "$cfg"; }
domain(){
    [ "${#1}" -le 253 ] && printf '%s\n' "$1" | awk -F. '
    NF<2 || $NF!~/[a-z]/ {exit 1}
    {for(i=1;i<=NF;i++) if(length($i)>63||$i!~/^[a-z0-9-]+$/||$i~/^-|-$/)exit 1}'
}
source_ok(){
    case "$1" in https://*) ;; *) return 1;; esac
    [ "${#1}" -le 400 ] || return 1
    case "$1" in *..*|*//*//*) return 1;; esac
    grep -Fxq "$1" /opt/apps/kvas/etc/conf/adblock.sources 2>/dev/null && return 0
    printf '%s\n' "$1" | grep -Eq '^https://raw\.githubusercontent\.com/[a-zA-Z0-9_.-]+/[a-zA-Z0-9_.-]+/[a-zA-Z0-9_.-]+/[a-zA-Z0-9_./-]+$'
}
regular(){ [ ! -L "$1" ] && { [ ! -e "$1" ] || [ -f "$1" ]; }; }
revision(){
    for f in "$sources" "$except" "$hosts" "$cfg" "$dns" "$state/settings/hashes"; do
        if [ -f "$f" ]; then sha256sum "$f"; else echo missing; fi
    done | sha256sum | awk '{print $1}'
}
[ "$action" = auto ] || [ "$(wc -l < private/input)" -le 4 ] || exit 1
if [ "$action" = auto ]; then arg=; value=; else
arg=$(sed -n '3p' private/input)
value=$(sed -n '4p' private/input)
fi
dev=$(field INFACE_ENT)
case "$dev" in nwg*) printf '%s\n' "$dev" | grep -Eq '^nwg[0-9]+$' || dev=;; *) dev=;; esac
routing(){
    [ -n "$dev" ] && [ -f /opt/etc/ndm/fs.d/100-vpn ] &&
    [ ! -f /opt/etc/ndm/netfilter.d/100-proxy-redirect ] &&
    ip -4 route show table 1001 | awk -v d="$dev" '$1=="default"{for(i=1;i<NF;i++)if($i=="dev"&&$(i+1)==d)ok=1} END{exit !ok}' || { echo unknown; return; }
    rules=$(ip -4 rule show) || { echo unknown; return; }
    printf '%s\n' "$rules" | awk '
      $1=="1778:" || /lookup 1001$/ {n++}
      $1=="1778:" && $2=="from" && $3=="all" && $4=="fwmark" && $5=="0xd1000/0xd1000" && $6=="lookup" && $7=="1001" && NF==7 {ok=1}
      END{print (ok&&n==1?"active":n==0?"absent":"unknown")}'
}
route_status(){
    status=$(routing)
    if [ "$status" = absent ]; then
        if grep -Fxq "$dev" "$state/paused" 2>/dev/null; then status=paused; else status=unknown; fi
    fi
    echo "$status"
}
valid_ip(){
    printf '%s\n' "$1" | awk -F. 'NF!=4{exit 1}{for(i=1;i<=4;i++)if($i!~/^[0-9]+$/||length($i)>3||$i>255)exit 1}'
}
resolve(){
    kdig +short +timeout=3 +retry=0 "$1" A 2>/dev/null | awk -F. 'NF==4 && /^[0-9.]+$/ && !seen[$0]++ && ++n<=6 {print}'
}
external(){
    [ -n "$1" ] || return 0
    if [ "$action" = geo ]; then
        curl -q -4fsS --noproxy '*' --interface "if!$1" --connect-timeout 4 --max-time 9 --max-filesize 8192 https://ipwho.is/ |
        jq -cr 'select(.success==true)|[.ip,.country,.connection.isp]|map(strings)|join(" · ")'
        return
    fi
    addr=$(curl -q -4fsS --noproxy '*' --interface "if!$1" --connect-timeout 4 --max-time 9 --max-filesize 128 -w '\n%{time_connect}' https://api.ipify.org) || return 0
    ip4=$(printf '%s\n' "$addr" | head -n1)
    if valid_ip "$ip4"; then
        printf '%s' "$ip4"
        printf '%s\n' "$addr" | awk 'END{if(NR>1&&$0~/^[0-9]+[.][0-9]+$/)printf " · TCP %.0f мс",$0*1000}'
    fi
}
points="$state/points"
list_points(){
    {
        for i in 1 2 3; do
            if [ -s "$points/$i/meta" ]; then cat "$points/$i/meta"; fi
        done
        if [ -s "$state/settings/hashes" ]; then
            legacy=$state/settings
            jq -nc --arg id "$(hash "$legacy/hashes")" --arg date "$(cat "$legacy/date")" \
                --arg files "$(awk '{print $2}' "$legacy/hashes")" --arg size "$(du -sk "$legacy"|awk '{print $1*1024}')" \
                '{id:$id,date:$date,files:$files,size:$size,reason:"legacy"}'
        fi
    } | jq -sc '.'
}
locate(){
    printf '%s\n' "$value" | grep -Eq '^[a-f0-9]{64}$' || exit 1
    for i in 1 2 3; do
        path=$points/$i
        if [ -f "$path/meta" ] && [ "$(jq -r .id "$path/meta")" = "$value" ]; then
            [ "$(hash "$path/backup.tgz")" = "$value" ] || die 'Archive hash mismatch'
            mkdir "$tmp/restored"
            tar -xzf "$path/backup.tgz" -C "$tmp/restored"
            point=$tmp/restored
            break
        fi
    done
    if [ -z "$point" ]; then
        point=$state/settings
        [ -s "$point/hashes" ] && [ "$(hash "$point/hashes")" = "$value" ] || exit 2
    fi
    (cd "$point" && sha256sum -c hashes >/dev/null)
}
save_point(){
    mkdir -p "$points" "$tmp/save"
    capture "$tmp/raw"
    (cd "$tmp/raw" && sha256sum -c hashes >/dev/null && tar -czf ../save/backup.tgz .)
    archive=$tmp/save/backup.tgz
    mkdir "$tmp/check"
    tar -xzf "$archive" -C "$tmp/check"
    (cd "$tmp/check" && sha256sum -c hashes >/dev/null)
    jq -nc --arg id "$(hash "$archive")" --arg date "$(cat "$tmp/raw/date")" --arg reason "$1" \
        --arg size "$(wc -c < "$archive")" --arg files "$(awk '{print $2}' "$tmp/raw/hashes")" \
        '{id:$id,date:$date,reason:$reason,size:$size,files:$files}' > "$tmp/save/meta"
    if [ -d "$points/3" ]; then mv "$points/3" "$tmp/oldest"; fi
    if [ -d "$points/2" ]; then mv "$points/2" "$points/3"; fi
    if [ -d "$points/1" ]; then mv "$points/1" "$points/2"; fi
    mv "$tmp/save" "$points/1"
}
case "$action" in
    journal)
        if [ -f private/history ]; then jq -sc 'reverse' private/history; else echo '[]'; fi
        exit ;;
    probe)
        [ -s "$sources" ] && [ "$(wc -c < "$sources")" -le 32768 ] || exit 1
        grep '^[^#]' "$sources" | head -n 32 | while IFS= read -r src; do
            code=invalid
            if source_ok "$src"; then
                code=$(curl -q -sS -I --proto '=https' --max-time 7 --connect-timeout 4 -o /dev/null -w '%{http_code}' "$src" || :)
            fi
            jq -nc --arg url "$src" --arg code "$code" '{url:$url,code:$code}'
        done | jq -sc '.'
        exit ;;
    internet|geo)
        wan=$(ip -4 route show table main | awk '$1=="default"{for(i=1;i<NF;i++)if($i=="dev"){print $(i+1);exit}}')
        case "$wan" in ''|*[!a-zA-Z0-9_.-]*|nwg*|tun*|wg*) wan=;; esac
        pingurl=https://www.gstatic.com/generate_204
        code=
        if [ "$action" = internet ]; then code=$(curl -q -4s --noproxy '*' --max-time 7 --output /dev/null -w '%{http_code}' "$pingurl" || :); fi
        jq -nc --arg web "$code" --arg wan "$wan" --arg direct "$(external "$wan")" --arg vpn "$dev" --arg tunnel "$(external "$dev")" '{web:$web,wan:$wan,direct:$direct,vpn:$vpn,tunnel:$tunnel}'
        exit ;;
    lookup)
        domain "$arg" || exit 1
        ad=unknown
        if [ -f "$block" ] && [ ! -L "$block" ]; then
            if awk -v d="$arg" '{sub(/#.*/,"");for(i=2;i<=NF;i++)if(tolower($i)==d){ok=1;exit}}END{exit !ok}' "$block"; then ad=yes; else ad=no; fi
        fi
        answers=$(resolve "$arg")
        for addr in $answers; do
            valid_ip "$addr" || continue
            hit=unknown; mark=
            if ipset test unblock "$addr" >/dev/null 2>&1; then
                hit=yes; mark=0xd1000
            elif ipset list -name 2>/dev/null | grep -qx unblock; then hit=no; fi
            iface=
            if [ "$hit" != unknown ]; then
                if [ -n "$mark" ]; then line=$(ip -4 route get "$addr" mark "$mark" 2>/dev/null || :)
                else line=$(ip -4 route get "$addr" 2>/dev/null || :); fi
                iface=$(printf '%s\n' "$line" | awk '{for(i=1;i<NF;i++)if($i=="dev"){print $(i+1);exit}}')
            fi
            jq -nc --arg ip "$addr" --arg set "$hit" --arg iface "$iface" '{ip:$ip,set:$set,iface:$iface}'
        done | jq -sc --arg ad "$ad" --arg host "$arg" '{host:$host,ads:$ad,addresses:.}'
        exit ;;
    checkui)
        url=https://raw.githubusercontent.com/roblencheg/KVAS_webui/main/install.sh
        curl -q -fsS --proto '=https' --connect-timeout 8 --max-time 25 --max-filesize 32768 "$url" -o private/installer.new
        ver=$(sed -n '2s/^# KVAS WebUI \([0-9]*\.[0-9]*\.[0-9]*[a-z0-9.-]*\) .*/\1/p' private/installer.new)
        printf '%s\n' "$ver" | grep -Eq '^[0-9]+[.][0-9]+[.][0-9]+(-rc[0-9]+)?$' || exit 1
        mv private/installer.new private/installer
        jq -nc --arg version "$ver" --arg digest "$(hash private/installer)" '{version:$version,digest:$digest}'
        exit ;;
    info)
        previous=$(sed -n 's/.*echo "KVAS WebUI \([0-9.rc-]*\) OK.*/\1/p' "$state/../previous/service.sh" 2>/dev/null || :)
        expires=$(openssl x509 -in /opt/etc/kvas-webui-tls/cert.pem -noout -enddate | cut -d= -f2)
        jq -nc --arg expires "$expires" --argjson points "$(list_points)" --arg rev "$(revision)" --arg route "$(route_status)" --arg saved "$(cat "$state/settings/date" 2>/dev/null || :)" --arg previous "$previous" '{expires:$expires,points:$points,rev:$rev,route:$route,saved:$saved,previous:$previous}'
        exit ;;
esac
grep -qx 'Version: 1.1.8-release_2' /opt/lib/opkg/info/kvas.control &&
grep -qx 'SETUP_FINISHED=true' "$cfg" || exit 1
for f in "$sources" "$except" "$hosts" "$cfg" "$dns" "$block"; do regular "$f" || exit 1; done
filters(){
    [ -f "$sources" ] && [ "$(wc -c < "$sources")" -le 32768 ] || exit 1
    if [ -f "$except" ]; then [ "$(wc -c < "$except")" -le 32768 ] || exit 1; fi
    jq -nc --arg rev "$(revision)" --arg src "$(cat "$sources")" --arg exc "$(cat "$except" 2>/dev/null || :)" '
        def items: split("\n") | map(select(length>0 and (startswith("#")|not)));
        {rev:$rev,sources:($src|items),exceptions:($exc|items)}'
}
if [ "$action" = filters ]; then filters; exit; fi
if [ "$action" = auto ]; then [ -d "$lock" ] || exit 1; else mkdir "$lock" || exit 1; fi
tmp=
cleanup(){ [ -z "$tmp" ] || rm -rf "$tmp"; [ "$action" = auto ] || rmdir "$lock"; }
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
[ "$action" = auto ] || [ "$arg" = "$(revision)" ] || exit 2
tmp=$(mktemp -d /opt/etc/.webui-task.XXXXXX)
# Keep only local, root-created restore points. Never accept an uploaded archive.
settings_files(){
    printf '%s\n' "$cfg" "$hosts" "$dns" "$sources" "$except" "$block" /opt/etc/dnscrypt-proxy.toml
}
capture(){
    mkdir "$1"
    settings_files > "$tmp/paths"
    while IFS= read -r f; do
        regular "$f" || exit 1
        if [ -f "$f" ]; then cp -p "$f" "$1/${f##*/}"; else touch "$1/${f##*/}.absent"; fi
    done < "$tmp/paths"
    date -u '+%Y-%m-%d %H:%M:%S UTC' > "$1/date"
    printf '%s\n' "$dev" "$(sed -n '/^server=/p' "$dns")" "$(hash "$lib")" > "$1/context"
    (cd "$1" && sha256sum ./* > ../hashes && mv ../hashes hashes)
}
apply_files(){
    while IFS= read -r f; do
        regular "$f" || return 1
        if [ -f "$1/${f##*/}.absent" ]; then rm -f "$f" || return 1
        else
            cp -p "$1/${f##*/}" "$tmp/replace" && mv -f "$tmp/replace" "$f" || return 1
        fi
    done < "$tmp/paths"
}
sync_routes(){
    (
        set +eu
        . /opt/apps/kvas/bin/libs/vpn
        . /opt/apps/kvas/bin/libs/check
        . /opt/apps/kvas/bin/libs/update
        . /opt/apps/kvas/bin/libs/hosts
        . /opt/apps/kvas/bin/main/setup
        # The settings snapshot already includes the exact generated block list.
        update_adblock(){ :; }
        reset_all_connection(){ :; }
        cmd_kvas_init no
    ) </dev/null >private/log 2>&1
}
case "$action" in
    auto|backup)
        save_point "$action"
        echo '{}'; exit ;;
    verify|export|recover)
        point=
        locate
        case "$action" in
            verify) echo '{}'; exit ;;
            export)
                if [ "$point" = "$state/settings" ]; then
                    (cd "$point" && tar -czf "$tmp/download" .)
                else cp "$path/backup.tgz" "$tmp/download"; fi
                [ "$(wc -c < "$tmp/download")" -le 16777216 ] || exit 1
                cp "$tmp/download" private/archive
                jq -nc --arg sha "$(hash private/archive)" '{sha:$sha}'
                exit ;;
        esac
        [ "$(route_status)" = active ] && [ -d "$ads" ] && [ ! -L "$ads" ] || exit 2
        capture "$tmp/recovery"
        [ "$(hash "$tmp/recovery/context")" = "$(hash "$point/context")" ] || exit 2
        [ "$(hash "$lib")" = 2303f66a3373bcba84dd153356dcb9aace1184be85ba41199cd10aaeeff1f445 ] || exit 1
        [ "$arg" = "$(revision)" ] || exit 2
        save_point auto
        [ "$arg" = "$(revision)" ] || exit 2
        if apply_files "$point" && sync_routes && pidof dnsmasq >/dev/null && [ "$(routing)" = active ]; then
            echo '{}'; exit 0
        fi
        apply_files "$tmp/recovery" && sync_routes
        exit 1 ;;
esac
route_rule(){
    ip -4 rule "$1" fwmark 0xd1000/0xd1000 lookup 1001 priority 1778
}
case "$action" in
    pause)
        [ "$(route_status)" = active ] || exit 2
        echo "$dev" > "$state/paused"
        route_rule del
        [ "$(routing)" = absent ] || exit 1 ;;
    resume)
        [ "$(route_status)" = paused ] || exit 2
        route_rule add
        [ "$(routing)" = active ] || exit 1
        rm -f "$state/paused" ;;
    sourceadd|sourcedel|allowadd|allowdel)
        [ -d "$ads" ] && [ ! -L "$ads" ] || exit 1
        case "$action" in
            source*) file=$sources; source_ok "$value" || exit 1 ;;
            allow*) file=$except; domain "$value" || exit 1 ;;
        esac
        if [ -f "$file" ]; then cp -p "$file" "$tmp/new"; else : > "$tmp/new"; fi
        case "$action" in
            *add)
                if grep -Fxq "$value" "$tmp/new"; then exit 2; fi
                awk '1' "$tmp/new" > "$tmp/lines"
                printf '%s\n' "$value" >> "$tmp/lines" ;;
            *del)
                grep -Fxq "$value" "$tmp/new" || exit 2
                awk -v v="$value" '$0!=v' "$tmp/new" > "$tmp/lines" ;;
        esac
        if [ "$file" = "$sources" ]; then
            n=$(grep -c '^[^#]' "$tmp/lines" || :)
            [ "$n" -gt 0 ] && [ "$n" -le 32 ] || exit 1
        fi
        [ "$(wc -c < "$tmp/lines")" -le 32768 ] || exit 1
        cat "$tmp/lines" > "$tmp/new"
        [ "$arg" = "$(revision)" ] || exit 2
        save_point auto
        [ "$arg" = "$(revision)" ] || exit 2
        mv "$tmp/new" "$file"
        filters; exit ;;
    rebuild)
        [ -s "$block" ] && [ -s "$sources" ] && [ -x "$init" ] && pidof dnsmasq >/dev/null || exit 1
        [ "$(grep -c '^[^#]' "$sources")" -le 32 ] || exit 1
        script=/opt/apps/kvas/bin/main/adblock
        [ "$(hash "$script")" = 4d70adc6c1bf4cabb2a84103cc8da105a3fd027c7398d065312076f1448f76e6 ] || exit 1
        original=$(hash "$block")
        sed -n '/^0\.0\.0\.0 /p' "$script" > "$tmp/all"
        n=0
        while IFS= read -r src || [ -n "$src" ]; do
            case "$src" in ''|'#'*) continue;; esac
            source_ok "$src" || exit 1
            curl -q -fsS --proto '=https' --max-filesize 16777216 --max-time 45 --connect-timeout 8 "$src" -o "$tmp/one"
            awk '($1=="0.0.0.0"||$1=="127.0.0.1") && $2~/^[A-Za-z0-9_-]+([.][A-Za-z0-9_-]+)+$/ && $2!="localhost.localdomain" {print "0.0.0.0 "tolower($2);ok=1}END{exit !ok}' "$tmp/one" >> "$tmp/all"
            [ "$(wc -c < "$tmp/all")" -le 33554432 ] || exit 1
            n=$((n+1))
        done < "$sources"
        [ "$n" -gt 0 ] || exit 1
        [ -s "$hosts" ] || exit 1
        cat "$hosts" > "$tmp/skip"
        if [ -s "$except" ]; then printf '\n' >> "$tmp/skip"; cat "$except" >> "$tmp/skip"; fi
        TMPDIR="$tmp" sort -u "$tmp/all" > "$tmp/sorted"
        awk 'NR==FNR{sub(/#.*/,"");sub(/^[*][.]/,"");if(length)skip[tolower($1)]=1;next}
          {v=$2;while(length(v)){if(v in skip)next;if(!sub(/^[^.]*[.]/,"",v))break}print}' "$tmp/skip" "$tmp/sorted" > "$tmp/built"
        [ -s "$tmp/built" ] && [ "$arg" = "$(revision)" ] || exit 2
        cp -p "$block" "$tmp/old"
        cp -p "$block" "$tmp/new"
        cat "$tmp/built" > "$tmp/new"
        [ "$original" = "$(hash "$block")" ] && [ "$arg" = "$(revision)" ] || exit 2
        save_point auto
        [ "$original" = "$(hash "$block")" ] && [ "$arg" = "$(revision)" ] || exit 2
        mv "$tmp/new" "$block"
        if grep -Fxq "addn-hosts=$block" "$dns"; then
            if ! "$init" restart >private/log 2>&1 || ! pidof dnsmasq >/dev/null; then
                mv "$tmp/old" "$block"
                "$init" restart >private/log 2>&1 || :
                exit 1
            fi
        fi ;;
    routes)
        [ "$(route_status)" = active ] || exit 2
        [ "$(hash "$lib")" = 2303f66a3373bcba84dd153356dcb9aace1184be85ba41199cd10aaeeff1f445 ] || exit 1
        save_point auto
        sync_routes
        [ "$(routing)" = active ] && pidof dnsmasq >/dev/null || exit 1 ;;
    *) exit 1 ;;
esac
echo '{}'
