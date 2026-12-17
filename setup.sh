#!/bin/sh
# Interactive bootstrap for KVAS WebUI 1.0.0. No code is read from stdin.
set -eu
umask 077
PATH=/opt/bin:/opt/sbin:/usr/bin:/usr/sbin:/bin:/sbin
export PATH
fail(){ printf 'Ошибка: %s\n' "$*" >&2; exit 1; }
ask(){
    printf '%s' "$1"
    IFS= read -r answer || fail 'Сеанс прерван'
}
yesno(){
    ask "$1 [y/N] "
    case "$answer" in y|Y|yes|да|Да|д|Д) return 0;; *) return 1;; esac
}
[ -t 0 ] || fail 'Нужна интерактивная SSH-консоль Entware'
[ "$(id -u)" = 0 ] || fail 'Войдите в Entware под root'
echo 'KVAS WebUI 1.0.0 · Мастер установки'
root=/opt/etc/kvas-webui
cli=/opt/bin/kvas-webui
init=/opt/etc/init.d/S99kvaswebui
fresh=yes
if [ -e "$root/current" ] || [ -e "$init" ] || [ -L "$cli" ] || [ -e "$cli" ]; then
    [ -f "$root/.managed" ] && [ "$(readlink "$cli" || :)" = "$init" ] &&
        [ -x "$init" ] && grep -qx '# KVAS-WebUI managed' "$init" &&
        grep -Fq 'KVAS WebUI 1.0.0 OK ' "$root/current/service.sh" ||
        fail 'Обнаружена другая или неполная установка. Файлы оставлены без изменений.'
    echo 'Панель уже установлена. Пароль и файлы сохраняются.'
    "$cli" status || fail 'Проверьте остановленную службу через kvas-webui status'
    if [ -f "$root/state/keendns" ]; then
        "$cli" keendns diagnose
        exit 0
    fi
    fresh=no
fi
for tool in opkg curl openssl awk grep sed sha256sum tar mktemp jq ip; do
    command -v "$tool" >/dev/null || fail "Нет утилиты $tool"
done
opkg print-architecture | grep -q '^arch mipsel-3[.]4 ' || fail 'Требуется Entware mipselsf-k3.4'
[ -x /opt/bin/kvas ] && grep -qx 'SETUP_FINISHED=true' /opt/etc/kvas.conf ||
    fail 'Сначала установите и настройте КВАС'
grep -qx 'Version: 1.1.8-release_2' /opt/lib/opkg/info/kvas.control ||
    fail 'Мастер рассчитан на КВАС 1.1.8-release_2'
echo 'Entware mipsel-3.4 и КВАС 1.1.8 проверены.'
# Only offer private /24 addresses actually assigned to this router.
addresses=$(ip -4 addr show | awk '$1=="inet" && $2~/\/24$/ {
    split($2,a,"/");split(a[1],p,"[.]")
    if (p[1]==10 || (p[1]==172 && p[2]>=16 && p[2]<=31) || (p[1]==192 && p[2]==168))
        if (!seen[a[1]]++) print a[1]
}')
[ -n "$addresses" ] || fail 'Нет частного адреса IPv4 с маской /24'
valid_ip(){ printf '%s\n' "$addresses" | grep -Fxq -e "$1"; }
if [ "$fresh" = yes ]; then
    ssh_ip=$(printf '%s\n' "${SSH_CONNECTION:-}" | awk 'NF==4{print $3}')
    default=
    if valid_ip "$ssh_ip"; then default=$ssh_ip
    elif valid_ip 192.168.1.1; then default=192.168.1.1
    elif [ "$(printf '%s\n' "$addresses" | wc -l)" -eq 1 ]; then default=$addresses
    fi
    printf 'Адреса роутера:\n%s\n' "$addresses"
    ask "LAN IP домашней сети [$default]: "
    ip=${answer:-$default}
else
    ip=$(cat "$root/state/ip")
fi
valid_ip "$ip" || fail 'Выберите LAN IP из списка'
domain_ok(){
    case "$1" in *[!a-z0-9.-]*) return 1;; esac
    printf '%s\n' "$1" | grep -Eq '^kvas\.[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.keenetic\.(pro|link|name)$'
}
domain=
if command -v ndmc >/dev/null; then
    domain=$(ndmc -c 'show ndns' 2>/dev/null | awk '
        $1=="name:" && !name {name=$2}
        $1=="domain:" && !zone {zone=$2}
        END {if(name && zone) print tolower("kvas." name "." zone)}')
fi
if ! domain_ok "$domain" && command -v ndmc >/dev/null && command -v timeout >/dev/null; then
    domain=$(timeout 5 openssl s_client -connect "$ip:443" -servername my.keenetic.net </dev/null 2>/dev/null |
        openssl x509 -noout -ext subjectAltName 2>/dev/null | tr ',' '\n' |
        sed -n 's/^[[:space:]]*DNS:\*\.\([a-z0-9-]*\.keenetic\.[a-z]*\)$/kvas.\1/p' | head -n 1)
fi
if domain_ok "$domain"; then echo "KeenDNS: $domain"; choice=1; else domain=; choice=2; fi
echo '1. KeenDNS через HTTPS, после проверки закрыть 8787'
echo '2. Локальный HTTPS на 8787 с собственным сертификатом'
echo '3. Оба адреса'
ask "Способ входа [$choice]: "
mode=${answer:-$choice}
case "$mode" in 1|2|3) ;; *) fail 'Укажите 1, 2 или 3';; esac
if [ "$mode" != 2 ]; then
    command -v ndmc >/dev/null && command -v nslookup >/dev/null || fail 'Для KeenDNS нужны ndmc и nslookup'
    if [ -z "$domain" ]; then
        ask 'Полный адрес kvas.NAME.keenetic.pro, .link или .name: '
        domain=$answer
    fi
    domain_ok "$domain" || fail 'Нужен зарегистрированный KeenDNS с сертификатом для поддоменов'
    echo 'Мастер проверит или создаст приватное правило kvas и настроит заголовки.'
    echo 'При изменении локального DNS возможен краткий перерыв. Не меняйте настройки параллельно.'
fi
if [ "$fresh" = yes ]; then
    yesno "Установить WebUI на $ip?" || exit 0
else
    [ "$mode" != 2 ] || { echo "https://$ip:8787/kvas/"; exit 0; }
    yesno 'Подключить KeenDNS к установленной панели?' || exit 0
fi
work=$(mktemp -d /tmp/kvas-setup.XXXXXX)
lock=/tmp/kvas-webui-setup.lock
mkdir "$lock" 2>/dev/null || { rmdir "$work"; fail 'Другой мастер уже запущен или осталась блокировка'; }
created=no
# Filter the running configuration before retaining any output.
rule(){
    { ndmc -c 'show running-config' && echo __KVAS_CONFIG_COMPLETE__; } | awk '
        /^__KVAS_CONFIG_COMPLETE__$/ {complete=1; next}
        /^ip http / {config=1}
        /^ip http proxy / {
            active=(tolower($4)=="kvas")
            if(active){ count++; if ($4!="kvas" || NF!=4) bad=1 }
            next
        }
        /^[^[:space:]]/ {active=0}
        active {
            $1=$1
            if($0=="security-level private" || $0=="domain ndns" ||
               $0=="upstream http 127.0.0.1 8788" || $0=="ssl redirect" ||
               $0=="preserve-host" || $0=="x-real-ip" || $0=="preserve-origin") print
            else if(NF) bad=1
        }
        END{if(!complete || !config || count>1 || bad) exit 1; if(!count) print "absent"}'
}
cleanup(){
    trap - EXIT HUP INT TERM
    if [ "$created" = yes ] && [ ! -e "$root/state/keendns" ]; then
        if current=$(rule) && [ "$current" != absent ] &&
           printf '%s\n' "$current" | grep -Fxq 'security-level private'; then
            ndmc -c 'no ip http proxy kvas' || echo 'Проверьте правило kvas вручную' >&2
        fi
        [ "$(rule || echo unknown)" = absent ] || echo 'Проверьте, осталось ли правило kvas' >&2
    fi
    rm -rf "$work"
    rmdir "$lock"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
if [ "$fresh" = yes ]; then
    cd "$work"
    fetch(){
        printf 'Загрузка %s\n' "$2"
        curl -q -fsSL --proto '=https' --proto-redir '=https' --connect-timeout 30 \
            --max-time 120 --retry 3 --retry-delay 2 "$1" -o "$2" || fail "Не удалось скачать $2"
    }
    repo=https://raw.githubusercontent.com/roblencheg/KVAS_webui
    fetch "$repo/ba305edbaaaa9ab05e65c22759bd18601bf55ab6/install.sh" install.sh
    echo '7abb51bec47245700448f5930cf1db7afcba8b69db6a9d732a61963c9b80dd6d  install.sh' | sha256sum -c -
    # Reuse the pinned release manifest without altering the installed service.
    base=$(sed -n 's/^base=//p' install.sh)
    awk 'length($1)==64 && $1~/^[a-f0-9]+$/ && NF==2 {print $1 "  " $2}' install.sh > hashes
    [ "$(wc -l < hashes)" -eq 11 ] || fail 'Неверный манифест'
    while read -r hash name; do fetch "$base/$name" "$name"; done < hashes
    sha256sum -c hashes
    echo 'Задайте отдельный логин и пароль панели. При вводе пароля символы не отображаются.'
    sh "$work/service.sh" install "$ip"
    cd /
fi
echo "Локальная панель: https://$ip:8787/kvas/"
echo 'Перед входом по IP проверьте отпечаток CA через kvas-webui certificate и настройте доверие.'
[ "$mode" != 2 ] || exit 0
curl -q -sS --noproxy '*' --max-time 10 --resolve "$domain:443:$ip" -o /dev/null "https://$domain/" ||
    fail 'Сертификат KeenDNS не подтверждён. Локальный вход сохранён.'
flags=$(rule) || fail 'Не удалось проверить правило kvas. Изменений в Keenetic нет.'
if [ "$flags" = absent ]; then
    # Never expose a listener owned by another application through KeenDNS.
    [ -r /proc/net/tcp ] || fail 'Не удалось проверить порт 8788'
    for table in /proc/net/tcp /proc/net/tcp6; do
        [ -e "$table" ] || continue
        awk 'toupper($2) ~ /:2254$/ && $4=="0A" {exit 1}' "$table" ||
            fail 'Порт 8788 уже занят. Правило не создано.'
    done
    echo 'Создаю приватное правило kvas.'
    ndmc -c 'ip http proxy kvas security-level private'
    created=yes
    flags=$(rule) || fail 'Непредвиденные параметры нового правила'
    printf '%s\n' "$flags" | grep -Fxq 'security-level private' || fail 'Приватный доступ не подтверждён'
    ndmc -c 'ip http proxy kvas ssl redirect'
    ndmc -c 'ip http proxy kvas domain ndns'
    ndmc -c 'ip http proxy kvas upstream http 127.0.0.1 8788'
fi
"$cli" keendns auto "$domain" || fail 'KeenDNS не активирован. Проверьте kvas-webui status.'
created=no
"$cli" keendns diagnose
printf 'Откройте https://%s/kvas/ и проверьте вход в браузере.\n' "$domain"
if yesno 'Вход работает? Сохранить ВСЕ текущие настройки Keenetic, включая другие несохранённые изменения?'; then
    ndmc -c 'system configuration save'
    if [ "$mode" = 1 ]; then "$cli" keendns only; fi
else
    echo 'Оставлены оба адреса. Для сохранения настроек Keenetic позже выполните ndmc -c "system configuration save".'
fi
"$cli" keendns status
"$cli" menu status
