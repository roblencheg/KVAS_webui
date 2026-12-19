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
    if [ "${2:-no}" = yes ]; then
        ask "$1 [Y/n] "
        [ -n "$answer" ] || return 0
    else
        ask "$1 [y/N] "
    fi
    case "$answer" in y|Y|yes|да|Да|д|Д) return 0;; *) return 1;; esac
}
[ -t 0 ] || fail 'Нужна интерактивная SSH-консоль Entware'
[ "$(id -u)" = 0 ] || fail 'Войдите в Entware под root'
echo 'КВАС + KVAS WebUI 1.0.0 · Мастер установки'
command -v opkg >/dev/null || fail 'Сначала установите Entware для своей модели Keenetic и войдите по SSH в Entware. https://github.com/Entware/Entware/wiki'
root=/opt/etc/kvas-webui
cli=/opt/bin/kvas-webui
init=/opt/etc/init.d/S99kvaswebui
work=$(mktemp -d /tmp/kvas-setup.XXXXXX)
lock=/tmp/kvas-webui-setup.lock
mkdir "$lock" 2>/dev/null || { rmdir "$work"; fail 'Другой мастер уже запущен или осталась блокировка'; }
created=no
# Filter the running configuration before retaining any output.
rule(){
    # Keenetic can omit the last newline. Keep the success marker on its own line.
    { ndmc -c 'show running-config' && printf '\n__KVAS_CONFIG_COMPLETE__\n'; } | awk '
        /^__KVAS_CONFIG_COMPLETE__$/ {complete=1; next}
        /^ip http / {config=1}
        /^ip http proxy / {
            active=(tolower($4)=="kvas")
            if(active){ count++; if ($4!="kvas" || NF!=4) bad=1 }
            next
        }
        /^[^[:space:]]/ {active=0}
        active && NF {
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

fetch(){
    printf 'Загрузка %s\n' "$2"
    curl -q -fsSL --proto '=https' --proto-redir '=https' --connect-timeout 30 \
        --max-time 120 --retry 3 --retry-delay 2 "$1" -o "$2" || fail "Не удалось скачать $2"
}
download_webui(){
    cd "$work"
    repo=https://raw.githubusercontent.com/roblencheg/KVAS_webui
    fetch "$repo/cf03c7e69e70bcd99d4d77a3291831e2d12417c6/install.sh" install.sh
    echo 'a7feb295911d0e732f09461258b2c799b3ac46688b5adcb588e48a64b64856ac  install.sh' | sha256sum -c -
    # Reuse the pinned release manifest without altering the installed service.
    base=$(sed -n 's/^base=//p' install.sh)
    awk 'length($1)==64 && $1~/^[a-f0-9]+$/ && NF==2 {print $1 "  " $2}' install.sh > hashes
    [ "$(wc -l < hashes)" -eq 11 ] || fail 'Неверный манифест'
    while read -r hash name; do fetch "$base/$name" "$name"; done < hashes
    sha256sum -c hashes
    cd /
}
fresh=yes
if [ -e "$root/current" ] || [ -e "$init" ] || [ -L "$cli" ] || [ -e "$cli" ]; then
    [ -f "$root/.managed" ] && [ "$(readlink "$cli" || :)" = "$init" ] &&
        [ -x "$init" ] && grep -qx '# KVAS-WebUI managed' "$init" ||
        fail 'Неизвестная установка WebUI. Файлы оставлены без изменений.'
    installed_ui=$(awk '/echo "KVAS WebUI .* OK / {print $4;exit}' "$root/current/service.sh")
    case "$installed_ui" in
        1.0.0|1.0.0-rc3|1.0.0-rc4) ;;
        *) fail 'Для этой версии используйте отдельную инструкцию обновления. Файлы сохранены.' ;;
    esac
    echo "Уже установлена KVAS WebUI $installed_ui"
    echo '1. Проверить работу'
    echo '2. Подключить KeenDNS к локальной панели'
    echo '3. Обновить до 1.0.0 или переустановить эту версию с сохранением настроек'
    echo '4. Удалить только WebUI'
    echo '5. Выход'
    ask 'Выбор [1]: '
    case "$answer" in
        1|'') "$cli" status; "$cli" keendns diagnose; "$cli" menu status; exit 0 ;;
        2)
            [ ! -f "$root/state/keendns" ] || { "$cli" keendns diagnose; exit 0; }
            "$cli" status || fail 'Проверьте состояние службы'
            fresh=no ;;
        3)
            yesno 'Операции КВАС завершены? Перезапустить панель и установить 1.0.0?' || exit 0
            download_webui
            sh "$work/service.sh" update
            "$cli" status
            exit 0 ;;
        4)
            echo 'Будут удалены WebUI, входы и автозапуск. Останутся КВАС, ключи TLS, резервные данные и правило KeenDNS.'
            ask 'Для подтверждения введите REMOVE: '
            [ "$answer" = REMOVE ] || exit 0
            "$cli" remove
            echo 'При необходимости удалите правило kvas в настройках Keenetic.'
            exit 0 ;;
        5) exit 0 ;;
        *) fail 'Укажите вариант от 1 до 5' ;;
    esac
fi
for tool in awk grep sed sha256sum tar mktemp; do
    command -v "$tool" >/dev/null || fail "Нет утилиты $tool. Проверьте установку Entware."
done
opkg print-architecture | grep -q '^arch mipsel-3[.]4 ' || fail 'Требуется Entware mipselsf-k3.4'
control=/opt/lib/opkg/info/kvas.control
conf=/opt/etc/kvas.conf
kv=/opt/bin/kvas
target=1.1.8-release_2
guide=https://github.com/qzeleza/kvas/wiki
check_version(){
    version=$(awk '$1=="Version:" {print $2;exit}' "$control")
    [ "$version" = "$target" ] || fail "КВАС $version. Панель проверена с $target. Автоматическую замену не выполняю. $guide"
    [ -x "$kv" ] && [ -f "$conf" ] && [ ! -L "$conf" ] || fail 'Установка КВАС неполная. Проверьте файлы пакета.'
}
need_kvas=no
if [ -f "$control" ]; then
    check_version
else
    for item in "$control" "$conf" "$kv" /opt/apps/kvas /opt/etc/adblock/sources.list; do
        if [ -e "$item" ] || [ -L "$item" ]; then fail "Найден $item без записи пакета. Проверьте прежнюю установку КВАС."; fi
    done
    installed=$(opkg list-installed) || fail 'Ошибка чтения списка Entware'
    if printf '%s\n' "$installed" | grep -q '^kvas '; then fail 'Проверьте метаданные КВАС в opkg'; fi
    echo "КВАС не установлен. 1 — установить $target, 2 — инструкция, 3 — выход."
    echo 'Пакет добавит службы и зависимости Entware. DNS и сеть могут временно прерваться.'
    echo 'Сохраните резервную копию. Используйте локальный SSH. При отмене настройки пакет останется установлен.'
    ask 'Выбор [3]: '
    case "$answer" in
        1) need_kvas=yes ;;
        2) echo "$guide"; exit 0 ;;
        3|'') exit 0 ;;
        *) fail 'Укажите 1, 2 или 3' ;;
    esac
fi
# Keep the router's package sources and installed versions unchanged where possible.
missing=
command -v curl >/dev/null || missing="$missing curl"
command -v openssl >/dev/null || missing="$missing openssl-util"
command -v jq >/dev/null || missing="$missing jq"
command -v ip >/dev/null || missing="$missing ip-full"
if [ ! -s /opt/etc/ssl/certs/ca-certificates.crt ] && [ ! -s /etc/ssl/certs/ca-certificates.crt ]; then
    missing="$missing ca-bundle"
fi
if [ -n "$missing" ]; then
    yesno "Установить утилиты Entware:$missing?" || exit 0
fi
if [ -n "$missing" ] || [ "$need_kvas" = yes ]; then
    opkg update || fail 'Не удалось обновить индексы Entware'
    if [ -n "$missing" ]; then opkg install $missing || fail 'Не установлены зависимости WebUI'; fi
fi
for tool in curl openssl jq ip; do command -v "$tool" >/dev/null || fail "Не найден $tool"; done
if [ "$need_kvas" = yes ]; then
    pkg=kvas_1.1.8-release_2_all.ipk
    fetch "https://raw.githubusercontent.com/qzeleza/kvas/e53a357905cfcf693ba1effbf0995e643e81a567/ipk/$pkg" "$work/$pkg"
    echo "6a1e2877153e532643fd5da0966ab57ac7555a849dac84226661b7e9315e4219  $work/$pkg" | sha256sum -c -
    opkg install "$work/$pkg" || fail 'Проверьте зависимости и конфликты opkg. Мастер не удаляет конфликтующие пакеты.'
    check_version
fi
dns_ready(){
    result=$(curl -q -fsS --noproxy '*' --max-time 5 http://127.0.0.1:79/rci/opkg/dns-override) ||
        fail 'Нет ответа локального API Keenetic. Проверьте opkg dns-override.'
    state=$(printf '%s' "$result" | jq -r 'if type=="object" then (if has("dns-override") then .["dns-override"] else .opkg["dns-override"] end) else . end') ||
        fail 'Невозможно проверить DNS Keenetic'
    case "$state" in true) return 0;; false) return 1;; *) fail 'Неизвестный ответ Keenetic. Проверьте opkg dns-override.';; esac
}
if ! grep -qx 'SETUP_FINISHED=true' "$conf"; then
    grep -qx 'SETUP_FINISHED=' "$conf" || fail 'Неизвестное состояние КВАС. Проверьте /opt/etc/kvas.conf'
    echo 'Штатная настройка КВАС меняет DNS и маршруты, может отключить IPv6 и заменить nano на nano-full.'
    echo 'Доступ к сети может прерваться. Подготовьте VPN или данные Shadowsocks. Эти изменения мастер WebUI не откатывает.'
    yesno 'Запустить интерактивный kvas setup?' || { echo 'Продолжить можно повторным запуском мастера.'; exit 0; }
    if ! dns_ready; then
        command -v ndmc >/dev/null || fail 'КВАС требует opkg dns-override. Проверьте настройки Keenetic.'
        echo 'КВАС требует opkg dns-override. Это отключает использование DNS провайдера и может прервать доступ к интернету.'
        yesno 'Включить opkg dns-override на роутере?' || exit 0
        ndmc -c 'opkg dns-override' || fail 'Не удалось изменить параметры DNS'
        echo 'Изменение пока в текущей конфигурации Keenetic.'
        if yesno 'Сохранить ВСЕ текущие настройки Keenetic, включая другие несохранённые изменения?'; then
            ndmc -c 'system configuration save'
        fi
        if ! dns_ready; then
            fail 'Проверьте opkg dns-override и доступность DNS. Может потребоваться сохранение настроек и перезагрузка. Затем повторите команду.'
        fi
    fi
    "$kv" setup || fail 'Ошибка kvas setup. Устраните причину и повторите команду.'
    grep -qx 'SETUP_FINISHED=true' "$conf" || fail 'КВАС не подтвердил завершение настройки. WebUI не установлена.'
fi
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
discover(){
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
    if ! domain_ok "$domain"; then domain=; fi
}
tls_ready(){
    curl -q -sS --noproxy '*' --max-time 10 --resolve "$domain:443:$ip" -o /dev/null "https://$domain/"
}
discover
while :; do
    choice=2
    if [ -n "$domain" ]; then
        if tls_ready; then
            echo "KeenDNS: $domain — сертификат подтверждён"
            choice=1
        else
            echo "Для $domain пока не подтверждён HTTPS. Доступен локальный вход."
        fi
    else
        echo 'Домен KeenDNS не найден. Локальный вход не требует регистрации.'
    fi
    echo '1. KeenDNS через HTTPS, после проверки закрыть 8787'
    echo '2. Локальный HTTPS на 8787 с собственным сертификатом'
    echo '3. Оба адреса'
    echo '4. Регистрация KeenDNS или повторная проверка сертификата'
    ask "Способ входа [$choice]: "
    mode=${answer:-$choice}
    case "$mode" in
        2) break ;;
        4)
            echo 'В интерфейсе Keenetic откройте KeenDNS, зарегистрируйте имя и дождитесь выпуска сертификата для поддоменов.'
            echo 'Оставьте удалённый доступ выключенным. Не публикуйте панель в интернете.'
            ask 'Enter — проверить повторно, 2 — локальный HTTPS: '
            if [ "$answer" = 2 ]; then mode=2; break; fi
            discover
            continue ;;
        1|3) ;;
        *) echo 'Укажите вариант от 1 до 4.'; continue ;;
    esac
    if ! command -v ndmc >/dev/null || ! command -v nslookup >/dev/null; then
        yesno 'Нет ndmc или nslookup. Выбрать локальный HTTPS?' || exit 0
        mode=2
        break
    fi
    if [ -z "$domain" ]; then
        ask 'Полный адрес kvas.NAME.keenetic.pro, .link или .name: '
        domain=$answer
        if ! domain_ok "$domain"; then domain=; echo 'Проверьте имя домена.'; continue; fi
    fi
    if [ "$choice" != 1 ] && ! tls_ready; then
        echo 'HTTPS не подтверждён. Проверьте сертификат или выберите локальный вход.'
        discover
        continue
    fi
    echo 'Мастер проверит или создаст приватное правило kvas и настроит заголовки.'
    echo 'При изменении локального DNS возможен краткий перерыв. Не меняйте настройки параллельно.'
    break
done
if [ "$fresh" = yes ]; then
    yesno "Установить WebUI на $ip?" yes || exit 0
else
    [ "$mode" != 2 ] || { echo "https://$ip:8787/kvas/"; exit 0; }
    yesno 'Подключить KeenDNS к установленной панели?' || exit 0
fi
if [ "$fresh" = yes ]; then
    download_webui
    echo 'Подготовка WebUI. Дождитесь строки Login [kvas] перед вводом логина. Затем дважды введите отдельный пароль от 14 символов. Ввод пароля скрыт.'
    sh "$work/service.sh" install "$ip"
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
