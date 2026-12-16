#!/bin/sh
# Called by the private worker. Only the selected action and ID cross from HTTP.
set -eu
umask 077
export LC_ALL=C
cfg=/opt/etc/kvas.conf
dns=/opt/etc/dnsmasq.conf
map=/opt/etc/inface_equals
ads=/opt/etc/adblock/ads.hosts.list
init=/opt/etc/init.d/S56dnsmasq
vpn=/opt/apps/kvas/bin/libs/vpn
hash(){ sha256sum "$1" | awk '{print $1}'; }
field(){ awk -F= -v k="$1" '$1==k {v=$2;n++}END{if(n==1)print v}' "$cfg"; }
running(){ pidof "$1" >/dev/null 2>&1; }
eligible(){
    grep -qx 'Version: 1.1.8-release_2' /opt/lib/opkg/info/kvas.control &&
    grep -qx 'SETUP_FINISHED=true' "$cfg" &&
    [ -f "$dns" ] && [ ! -L "$dns" ] && [ -x "$init" ] &&
    running dnsmasq && ! running AdGuardHome
}
# No scanning or reconnecting interfaces. Never pass a menu position to vpn set.
mapping(){
    awk -F'|' '$1~/^Wireguard[0-9]+$/ && $2~/^nwg[0-9]+$/ {id[NR]=$1;dev[NR]=$2}
      {line[NR]=$0}
      END{for(i in id){n=0;for(j in line)if(index(line[j],dev[i])||index(line[j],id[i]"|")==1)n++
          if(n==1)print id[i],dev[i]}}' "$map" | sort
}
connected(){
    curl -q -fs --noproxy '*' --max-time 3 http://127.0.0.1:79/rci/show/interface |
    jq -r '.[]|select(.type=="Wireguard" and .state=="up" and .defaultgw!=true and (.connected=="yes" or .connected==true))|.id' | tr "\n" " "
}
inspect(){
    eligible || return 1
    ad=na; crypt=na; targets=; current=$(field INFACE_ENT)
    if [ -s "$ads" ] && [ -f "$ads" ]; then
        ad=$(awk -v rule="addn-hosts=$ads" '$0==rule{n++} index($0,substr(rule,12)) && $0!=rule && $0!~/^[ \t]*#/{bad=1}
          END{print ((bad||n>1)?"na":n?"on":"off")}' "$dns")
    fi
    lib=$(hash "$vpn")
    if [ "$lib" = 2303f66a3373bcba84dd153356dcb9aace1184be85ba41199cd10aaeeff1f445 ]; then
        port=$(field DNS_CRYPT_PORT)
        plain=$(field DNS_STATIC_1)
        upstream=$(sed -n 's/^server=//p' "$dns")
        if [ -x /opt/etc/init.d/S09dnscrypt-proxy2 ] &&
           printf '%s\n' "$port" | grep -Eq '^[0-9]{2,5}$' &&
           printf '%s\n' "$plain" | grep -Eq '^[0-9]+(\.[0-9]+){3}$' &&
           [ "$(grep -c 'server=' "$dns")" = 1 ]; then
            if running dnscrypt-proxy; then
                [ "$upstream" != "127.0.0.1#$port" ] || crypt=on
            elif [ "$upstream" = "$plain" ]; then crypt=off; fi
        fi
        if ! running ss-redir && [ -s "$map" ] && [ ! -f /opt/etc/ndm/netfilter.d/100-proxy-redirect ] &&
           [ -f /opt/etc/ndm/fs.d/100-vpn ] && [ -f /opt/etc/cron.5mins/check_vpn ]; then
            pairs=$(mapping)
            if printf '%s\n' "$pairs" | awk -v d="$current" '$2==d{ok=1}END{exit !ok}'; then
                case "$mode" in
                    info) online=${KVAS_ONLINE:-} ;;
                    vpn) online=$(connected || :) ;;
                    *) online= ;;
                esac
                targets=$(printf '%s\n' "$pairs" | awk -v d="$current" -v up="$online" '$2!=d && index(" " up " "," " $1 " "){print $1,$2}')
            fi
        fi
    fi
    dnshash=$(hash "$dns")
    rev=$({ sha256sum "$cfg"; printf '%s\n' "$dnshash"; [ ! -f "$map" ] || sha256sum "$map"; printf '%s\n' "$ad" "$crypt" "$lib"; } | sha256sum | awk '{print $1}')
}
mode=$1
if [ "$mode" = info ]; then
    inspect || exit 0
    printf '%s %s %s\n' "$rev" "$ad" "$crypt"
    printf '%s\n' "$targets" | cut -d' ' -f1
    exit 0
fi
lock=/opt/etc/.kvas-webui.lock
mkdir "$lock" || exit 2
tmp=
cleanup(){ [ -z "$tmp" ] || rm -rf "$tmp"; rmdir "$lock"; }
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
[ "$(wc -l < "$2")" = 3 ] || exit 2
request=$(sed -n '3p' "$2")
inspect || exit 2
[ "${request%%.*}" = "$rev" ] || exit 2
target=${request#*.}
case "$target" in ''|*[!a-zA-Z0-9]*) exit 2;; esac
[ "${#target}" -le 20 ] && [ "$request" = "$rev.$target" ] || exit 2
save_settings(){
    if [ -n "${KVAS_AUTO:-}" ]; then
        sh "$KVAS_AUTO" auto "$KVAS_STATE" || exit 4
    fi
}
case "$mode:$target" in
    adson:on|adsoff:off)
        case "$ad:$target" in on:off|off:on) ;; *) exit 2;; esac
        tmp=$(mktemp -d /opt/etc/.webui-dns.XXXXXX)
        cp -p "$dns" "$tmp/old"
        [ "$(hash "$tmp/old")" = "$dnshash" ] || exit 2
        cp -p "$tmp/old" "$tmp/new"
        awk -v rule="addn-hosts=$ads" -v want="$target" '$0!=rule{print} END{if(want=="on")print rule}' "$tmp/old" > "$tmp/new"
        [ "$(hash "$dns")" = "$dnshash" ] || exit 2
        newhash=$(hash "$tmp/new")
        save_settings
        [ "$(hash "$dns")" = "$dnshash" ] || exit 2
        mv -f "$tmp/new" "$dns"
        if "$init" restart && running dnsmasq && inspect && [ "$ad" = "$target" ]; then exit 0; fi
        if [ "$(hash "$dns")" = "$newhash" ]; then
            mv -f "$tmp/old" "$dns"
            "$init" restart && running dnsmasq && exit 3
        fi
        exit 1 ;;
    dnson:on|dnsoff:off)
        case "$crypt:$target" in on:off|off:on) ;; *) exit 2;; esac
        # Use the installed functions: the CLI preamble also rewrites hosts.list.
        save_settings
        (
            set +eu
            . /opt/apps/kvas/bin/libs/vpn
            . /opt/apps/kvas/bin/libs/check
            . /opt/apps/kvas/bin/libs/update
            . /opt/apps/kvas/bin/libs/hosts
            . /opt/apps/kvas/bin/main/setup
            case "$mode" in dnson) cmd_dns_crypt_on;; dnsoff) cmd_dns_crypt_off;; *) exit 1;; esac
        ) </dev/null
        inspect && [ "$crypt" = "$target" ] || exit 1 ;;
    vpn:Wireguard*)
        dev=$(printf '%s\n' "$targets" | awk -v id="$target" '$1==id{print $2}')
        [ -n "$dev" ] || exit 2
        save_settings
        (
            set +eu
            . /opt/apps/kvas/bin/libs/vpn
            . /opt/apps/kvas/bin/libs/check
            . /opt/apps/kvas/bin/libs/update
            . /opt/apps/kvas/bin/libs/hosts
            . /opt/apps/kvas/bin/main/setup
            is_install_stage=no
            switch_vpn_on "$dev" "$target" && cmd_vpn_iptable_reset
        ) </dev/null
        [ "$(field INFACE_ENT)" = "$dev" ] && [ "$(field INFACE_CLI)" = "$target" ] &&
        connected | tr " " "\n" | grep -Fxq "$target" && running dnsmasq || exit 1 ;;
    *) exit 2 ;;
esac
