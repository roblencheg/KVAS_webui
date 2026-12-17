#!/bin/sh
# UTF-8 HTML to stdout. No writes, service commands or configuration sourcing.
set -eu
PATH=/opt/bin:/opt/sbin:/bin:/sbin:/usr/bin:/usr/sbin
export PATH
export LC_ALL=C
file=/opt/etc/hosts.list
fail(){ echo "$1" >&2; exit 1; }
[ -f "$file" ] && [ ! -L "$file" ] && [ -r "$file" ] || fail 'Cannot read KVAS hosts.list. Check Entware SSH port and permissions.'
bytes=$(wc -c < "$file")
[ "$bytes" -le 262144 ] || fail 'List exceeds 256 KiB'
# Only hex data may cross the HTML boundary.
# Some BusyBox builds provide od -b but reject -A and -t.
hex(){
    case "$encoder" in
        dump) hexdump -v -e '1/1 "%02x"' ;;
        octal) od -b -v | awk '{
            for(i=2;i<=NF;i++){
                if ($i !~ /^[0-7][0-7][0-7]$/) exit 1
                printf "%02x",64*substr($i,1,1)+8*substr($i,2,1)+substr($i,3,1)
            }
        }' ;;
    esac
}
encoder=
for candidate in dump octal; do
    encoder=$candidate
    if [ "$(printf '\000\012\101\377' | hex 2>/dev/null)" = 000a41ff ]; then break; fi
    encoder=
done
[ -n "$encoder" ] || fail 'No compatible hexdump or od -b -v'
metrics=${KVAS_METRICS:-0,0,0,0}
case "$metrics" in *[!0-9,]*) fail 'Invalid metrics';; esac
panel=0
[ "${KVAS_PANEL:-}" != 1 ] || panel=1
token=${KVAS_EDIT_TOKEN:-}
base=
if [ -n "$token" ]; then
    case "$token" in *[!0-9a-f]*) fail 'Bad token';; esac
    base=$(sha256sum "$file" | awk '{print $1}')
fi
data=$(head -c 262145 "$file" | hex) || fail "Cannot encode hosts.list"
[ "${#data}" -eq "$((bytes * 2))" ] || fail 'List changed or unable to encode it. Retry.'
if [ -n "$base" ]; then
    [ "$base" = "$(sha256sum "$file" | awk '{print $1}')" ] || fail 'List changed'
fi
memory=$(awk '/^MemTotal:/ {t=$2} /^MemAvailable:/ {a=$2} END {if(t && a!="") printf "%d/%d",a,t}' /proc/meminfo)
version=$(awk '/^Version: /{print $2;exit}' /opt/lib/opkg/info/kvas.control 2>/dev/null | hex)
case "$data$version" in *[!0-9a-fA-F]*) fail 'Unexpected encoder output';; esac
stamp=$(date -u '+%Y-%m-%dT%H:%M:%SZ')
process(){
    if ! command -v pidof >/dev/null; then printf '?'
    elif pidof "$1" >/dev/null 2>&1; then printf 1
    else printf 0; fi
}
# Read selected fields only. Never source KVAS configuration or run its CLI.
conf=/opt/etc/kvas.conf
field(){
    awk -F= -v k="$1" '$1==k{print $2;exit}' "$conf" 2>/dev/null || :
}
ent=$(field INFACE_ENT)
cli=$(field INFACE_CLI)
if [ -f /opt/etc/ndm/netfilter.d/100-proxy-redirect ]; then
    cli=shadowsocks
elif [ -n "$ent" ] && [ -r /opt/etc/inface_equals ]; then
    mapped=$(awk -F'|' -v dev="$ent" '$2==dev {print $1;exit}' /opt/etc/inface_equals)
    cli=${mapped:-$cli}
fi
case "$cli" in *[!A-Za-z0-9._-]*) cli=;; esac
vpnstate=unknown
online=
description=
if [ "$cli" = shadowsocks ]; then
    description=Shadowsocks
    if [ "$(process ss-redir)" = 1 ]; then vpnstate=process; fi
elif [ -n "$cli" ] && command -v jq >/dev/null && command -v curl >/dev/null; then
    summary=$(curl -q -fs --noproxy '*' --max-time 3 http://127.0.0.1:79/rci/show/interface 2>/dev/null |
      jq -c --arg iface "$cli" '{selected:first(.[]|select(.id==$iface)|{state,description}),online:[.[]|select(.type=="Wireguard" and .state=="up" and .defaultgw!=true and (.connected=="yes" or .connected==true)) | {id,description}]}' 2>/dev/null || :)
    online=$(printf '%s' "$summary" | jq -r '[.online[]?.id]|join(" ")' 2>/dev/null || :)
    vpnstate=$(printf '%s' "$summary" | jq -r '.selected.state // empty' 2>/dev/null || :)
    description=$(printf '%s' "$summary" | jq -r '.selected.description // empty' 2>/dev/null | head -c 160)
fi
case "$vpnstate" in up|down|process) ;; *) vpnstate=unknown;; esac
if [ -z "$description" ] && [ -n "$cli" ] && [ -r /opt/etc/inface_equals ]; then
    description=$(awk -F'|' -v id="$cli" '$1==id {print substr($3,1,160);exit}' /opt/etc/inface_equals)
fi
vpntitle=$(printf '%s' "$description" | hex)
ads=unknown
if [ -r /opt/etc/dnsmasq.conf ]; then
    ads=$(awk '{sub(/#.*/,"");gsub(/[[:space:]]/,"")}
      $0=="addn-hosts=/opt/etc/adblock/ads.hosts.list"{found=1}
      END {print found?"on":"off"}' /opt/etc/dnsmasq.conf)
    if [ "$ads" = on ] && [ ! -r /opt/etc/adblock/ads.hosts.list ]; then ads=missing; fi
fi
cat <<'HTML'
<!doctype html>
<html lang="ru"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; connect-src 'self'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; base-uri 'none'; form-action 'none'">
<title>KVAS WebUI · Снимок</title>
<style>
*{box-sizing:border-box}
:root{--bg:#f2f5f8;--card:#fff;--nav:#f9fafb;--ink:#273749;--soft:#5c6c7a;--line:#d1dbe2;--blue:#0079b0;--ok:#007a51;--select:#e1f0fa;--input:#fff;--side:clamp(238px,15.4vw,296px);--top:clamp(62px,3.86vw,74px);--gap:clamp(18px,1.4vw,27px)}
.dark{--bg:#1b2433;--card:#1b2433;--nav:#181e2a;--ink:#c8cdd5;--soft:#a2aab6;--line:#495464;--blue:#0ca2dd;--ok:#23c18c;--select:#2c3e59;--input:#161f2e;color-scheme:dark}
body{margin:0;color:var(--ink);background:var(--bg);font:16px/1.45 Roboto,"Segoe UI",Arial,sans-serif}
button,input,textarea,.btn{font:inherit;color:inherit;background:transparent;border:1px solid var(--line);border-radius:4px;padding:9px 14px;min-width:0}
button,.btn,a{cursor:pointer;color:var(--blue);font-weight:500}
button,.btn,.row,.between,.actions,.group,header,.brand{display:flex;align-items:center;gap:12px}
button,.btn{justify-content:center;font-size:15px;border-color:var(--blue);text-decoration:none}
button:hover,.btn:hover{background:var(--select)}
button:disabled{opacity:.55;cursor:default}
:focus-visible{outline:2px solid var(--blue);outline-offset:2px}
.primary,.primary:hover{background:#007faf;color:white}
.primary:hover{filter:brightness(1.1)}
svg{width:21px;height:21px;flex:none;vertical-align:middle}
h1,h2,h3,p{margin:0}
h1,h2,.caption{font-size:18px;font-weight:650;letter-spacing:.55px;text-transform:uppercase}
p,small,.muted,#time,.count,.badge{font-size:14px;color:var(--soft)}
header,.between{justify-content:space-between}
header{position:fixed;inset:0 0 auto;height:var(--top);z-index:5;padding:0 var(--gap);background:var(--card);box-shadow:0 5px 10px #0003}
.brand{color:var(--blue);font-size:24px;letter-spacing:1px;gap:10px}
.brand svg{width:111px;height:21px}
.brand span{font-size:21px;letter-spacing:1px;color:var(--ink);font-weight:300}
.text,header button,nav button,#fold{border:0;padding:7px}
header button svg{width:23px;height:23px;stroke-width:2.3}
aside{position:fixed;inset:var(--top) auto 0 0;background:var(--nav);width:var(--side);display:flex;flex-direction:column;z-index:4;border-right:1px solid var(--select)}
nav{overflow:auto;flex:1;scrollbar-width:thin;scrollbar-color:#405471 transparent}
.group{font-size:13px;font-weight:700;text-transform:uppercase;color:var(--blue);padding:16px var(--gap) 13px}
.group svg{width:23px;height:23px;stroke-width:2.3}
nav button,nav a{display:flex;align-items:center;justify-content:start;text-align:left;width:100%;font-weight:400;font-size:16px;border-radius:0;padding:9px var(--gap);color:inherit;text-decoration:none}
nav button.active,nav a:hover{background:var(--select)}
nav a{gap:10px;color:var(--blue)}
footer{font-size:13px;color:var(--soft);padding:18px var(--gap)}
#fold{padding:22px var(--gap);border-top:1px solid var(--select);justify-content:start;font-size:17px}
#fold svg{transform:rotate(180deg)}
main{margin-left:var(--side);padding:calc(var(--top) + var(--gap)) var(--gap) 44px}
#menu,#shade{display:none}
.grid{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:var(--gap);margin-bottom:var(--gap)}
.panel,dialog{border:1px solid var(--line);border-radius:9px;background:var(--card);color:inherit;min-width:0;padding:var(--gap);overflow-wrap:anywhere}
.panel+.panel{margin-top:var(--gap)}
.grid .panel{margin:0;display:flex;flex-direction:column}
.panel>h2,.panel>.between:first-child{margin-bottom:19px}
.grid .between h2{font-size:18px}
.grid .between:first-child button{color:var(--soft)}
.grid .between:first-child{margin-bottom:22px}
.summary{display:flex;align-items:center;gap:20px;margin-bottom:16px}
.summary svg{width:36px;height:36px;color:var(--blue)}
.summary strong{font-size:18px;font-weight:500}
.line{display:flex;align-items:center;justify-content:space-between;gap:12px;padding:12px 0;border-bottom:1px solid var(--select);min-width:0}
.line:last-child{border:0}
.line b{font-weight:500;text-align:right;min-width:0}
#list b{text-align:left}
.line>span:first-child,.metrics label{color:var(--soft);font-size:15px}
.tag{display:inline-flex;align-items:center;gap:8px;padding:4px 11px;font-size:12px;text-transform:uppercase;background:var(--select);border-radius:4px;letter-spacing:.2px;color:var(--soft)}
.tag.ok{background:#75a09832;color:var(--ok)}
.tag:before{content:"";width:6px;height:6px;border-radius:50%;background:currentColor}
.metrics{display:flex;flex-wrap:wrap;justify-content:space-between;gap:14px;margin-top:auto;padding-top:17px}
.metrics>div{display:grid;gap:4px}
.metrics b{font-size:16px;font-weight:400}
#time{margin-right:10px}
.meter{display:flex;overflow:hidden;border-radius:3px;background:var(--select);height:15px;gap:1px;margin:15px 0 3px}
.meter i{background:#62a4db}
.meter i:nth-child(2){background:#22b18c}
.meter i:nth-child(3){background:#c4ce78}
.meter i:nth-child(4){background:#b491cf}
#breakdown{height:34px;margin:15px 0}
.legend{display:flex;gap:12px 22px;flex-wrap:wrap;font-size:14px;color:var(--soft)}
.legend i{display:inline-block;width:9px;height:9px;border-radius:50%;margin-right:7px}
#total{font-size:28px;font-weight:400;margin-right:7px}
#domains .between,#domains>.between>.row,.actions{flex-wrap:wrap}
#domains .line .row{flex-shrink:0}
#domains .line .text{color:var(--soft)}
#domains .line .text:hover{color:#ed795e}
input,textarea{width:100%;background:var(--input);border-radius:4px}
input{margin-top:8px}
textarea{display:block;resize:vertical;margin-top:8px;min-height:84px}
#editor{padding:14px 0 20px;border-bottom:1px solid var(--line);margin:0 0 12px}
.actions{margin:16px 0}
#devices{border-top:1px solid var(--border);margin-top:26px;padding-top:20px}
#devices .line{padding:15px 0;gap:14px;flex-wrap:wrap}
#devices .line p{margin:4px 0}
#details #devices .line button{margin-top:0}
#details button,#restore{margin-top:18px}
#details a{display:inline-flex;margin:18px 16px 0 0}
#hint{margin-top:18px}
dialog{width:min(490px,94vw);color:var(--ink);background:var(--card)}
dialog::backdrop{background:#071525a6}
dialog p{margin:14px 0}
dialog .actions{justify-content:end;margin-bottom:0}
#review{max-height:42vh;overflow:auto;white-space:pre-wrap;overflow-wrap:anywhere;background:var(--select);padding:14px}
#toast{position:fixed;bottom:28px;left:50%;transform:translateX(-50%);background:#26394e;color:white;padding:14px 22px;border-radius:5px;z-index:6;width:max-content;max-width:92vw}
@media(min-width:1041px){.folded aside{display:none}.folded main{margin-left:0}.folded #menu{display:flex}}
@media(max-width:1040px){aside{display:none}aside.open{display:flex}aside.open+#shade{display:block;position:fixed;inset:0;background:#0006;z-index:3}main{margin:0}#menu{display:flex}}
@media(max-width:790px){.grid{grid-template-columns:1fr}#time{display:none}.panel{padding:16px}.grid .between:first-child{margin-bottom:10px}.brand svg{width:86px}.brand span{font-size:15px}.row,header,.brand{gap:6px}.panel h2,.grid .between h2{font-size:16px}}
@media(max-width:580px){:root{--gap:13px;--top:56px}body{font-size:15px}.wide,.brand span,#list small{display:none}#domains .actions button{width:100%}.metrics label{font-size:13px}#details .line{flex-wrap:wrap}.summary{gap:12px}.tag{font-size:11px;padding:4px 7px}#list .line{gap:2px}.grid .line{flex-wrap:wrap}.grid .line b{text-align:left}.metrics{gap:10px}.badge{font-size:12px}}
[hidden]{display:none!important}
#rules,#bulk,.serviceSetting,.vpnChoice{display:flex;align-items:center;gap:12px;flex-wrap:wrap;margin:16px 0}
#rules select{max-width:100%;font:inherit;padding:8px;background:var(--input);color:var(--ink);border:1px solid var(--line);border-radius:4px}
#rules small{flex-basis:100%}
#changes{max-height:32vh;overflow:auto}
#stats:not(:empty){padding:10px 12px;background:var(--select);border-left:3px solid var(--blue);margin-top:12px}
#domains input[type=checkbox]{width:18px;height:18px;flex:none;margin:0;accent-color:var(--blue);cursor:pointer}
#bulk label,#list label{display:flex;align-items:center;gap:10px;min-width:0;cursor:pointer;overflow-wrap:anywhere}
#bulk{padding-bottom:12px;border-bottom:1px solid var(--line)}
#bulk button{padding:6px 12px}
#details .serviceSetting,#details .vpnChoice{justify-content:space-between;padding:14px 16px;background:var(--input);border:1px solid var(--line);border-radius:5px;overflow-wrap:anywhere}
#details .serviceSetting button,#details .vpnChoice button{margin:0}
#details .switch{border:none;background:transparent;padding:8px 0;gap:10px;color:var(--soft)}
.switch i{width:42px;height:15px;border-radius:12px;background:var(--line);position:relative}
.switch i:after{content:"";position:absolute;top:-4px;left:0;background:var(--soft);width:23px;height:23px;border-radius:50%;box-shadow:0 1px 4px #0003}
#details .switch[aria-checked=true]{color:var(--blue)}
.switch[aria-checked=true] i{background:#4686ab70}
.switch[aria-checked=true] i:after{left:19px;background:var(--blue)}
#details p{margin-top:12px}
#details h3{margin:22px 0 10px;font-size:16px}
#details .vpnChoice small{display:block}
#details .vpnChoice.active{border-left:3px solid var(--ok)}
#details output{display:block;margin-top:12px;font-size:18px}
.tools{margin-top:24px;border-top:1px solid #8195ac55;padding-top:4px;overflow-wrap:anywhere}
.tools button,.tools a{margin:6px 10px 6px 0}
.toolrow{display:flex;align-items:center;justify-content:space-between;gap:12px;border-bottom:1px solid #8195ac33;padding:6px 0}
.toolrow input,.toolrow span{min-width:0;flex:1}.toolrow button{flex:none;margin-right:0}
.tools .point{border:1px solid var(--line);padding:16px;background:var(--input);border-radius:5px;margin:12px 0}
.tools .point summary{cursor:pointer;color:var(--blue);margin-bottom:8px}
.tools details,.tools .point p{margin:8px 0}
#details .tools button{display:inline-flex;margin:6px 10px 6px 0;min-height:38px;padding:8px 14px}
#details .toolrow button{margin-right:0}
.good{color:var(--ok)}.inactive{color:var(--soft)}
.good:before,.inactive:before{content:"● ";font-size:12px}
.tools .source{display:block;font-size:14px;color:var(--soft);cursor:pointer}
.tools .source summary{color:var(--ink);font-size:16px}
@media(max-width:580px){#details .tools button{margin-right:0;width:100%}#details .toolrow button{width:auto}.tools .point{padding:12px}.toolrow{gap:7px}#details .tools{margin-top:16px}.tools h3{margin:14px 0 8px}}
</style>
HTML
if [ "$panel" = 1 ]; then
    control=$(KVAS_ONLINE="$online" sh "$(dirname "$0")/control.sh" info 2>/dev/null | hex)
    labels=$(printf '%s' "${summary:-}" | jq -c '.online // []' 2>/dev/null | hex)
    printf '<div hidden id="control" data-labels="%s">%s</div>\n' "$labels" "$control"
fi
printf '<div hidden id="snapshot" data-metrics="%s" data-panel="%s" data-token="%s" data-base="%s" data-title="%s" data-iface="%s" data-state="%s" data-ads="%s" data-version="%s" data-time="%s" data-memory="%s" data-services="%s%s%s">%s</div>\n' "$metrics" "$panel" "$token" "$base" "$vpntitle" "$cli" "$vpnstate" "$ads" "$version" "$stamp" "$memory" "$(process dnsmasq)" "$(process dnscrypt-proxy)" "$(process ss-redir)" "$data"
cat <<'HTML'
<header><div class="row"><button id="menu" aria-label="Меню"></button><div class="brand"><svg role="img" aria-label="KVAS" viewBox="0 0 111 21" fill="currentColor"><path d="M0 1h4v8h5L20 1h7L14 11l13 9h-7L9 13H4v7H0zM26 1h5l10 15L51 1h5L43 20h-4zM50 20L64 1h4l14 19h-5L66 5l-6 8h10l3 4H57l-2 3zM85 1h25v4H86v4h21l4 3v5l-4 3H82v-4h25v-4H86l-4-3V4z"/></svg><span>WEB UI</span></div></div><div class="row"><span id="time"></span><span class="badge">Снимок</span><button id="find" aria-label="Поиск по списку" title="Поиск по списку"></button><button id="theme" aria-label="Сменить тему" title="Сменить тему"></button><button id="options" aria-label="Настройки" title="Настройки"></button></div></header>
<aside><nav></nav><footer>WebUI 1.0.0-rc4 · Только чтение</footer><button id="fold">Скрыть меню</button></aside>
<div id="shade"></div>
<main><article><h1 hidden>Системный монитор</h1>
<div id="overview" class="grid">
<section class="panel"><div class="between"><h2>VPN-соединение</h2><button class="text" data-page="2" aria-label="Подробнее о VPN"></button></div>
<div class="summary"><span id="vpnIcon"></span><div><strong id="vpnName"></strong><br><span class="tag" id="vpnStatus"></span></div></div>
<div class="metrics"><div><label>Интерфейс</label><b id="iface"></b></div><div><label>Версия КВАС</label><b id="version"></b></div><div><label>Снимок</label><b id="stamp"></b></div></div></section>
<section class="panel"><div class="between"><h2>Службы</h2><button class="text" data-page="5" aria-label="Диагностика"></button></div><div id="services"></div></section>
<section class="panel"><div class="between"><h2>Список КВАС</h2><button class="text" id="openList" aria-label="Открыть список"></button></div>
<div><b id="total"></b> <span class="muted">Всего записей</span></div>
<div class="meter" id="breakdown"></div><div class="legend" id="legend"></div>
<div class="actions"><button id="manage" data-page="1">Открыть список</button></div></section>
<section class="panel"><div class="between"><h2>Система</h2><button class="text" data-page="5" aria-label="Показать ресурсы"></button></div>
<div class="between"><span>Память роутера</span><span id="ram"></span></div><div class="meter"><i id="usage"></i></div>
<div class="metrics" id="processes"></div><div class="line"><span>Панель КВАС</span><b id="serviceState">Снимок</b></div></section>
</div>
<section class="panel" id="domains"><div class="between"><div class="row"><h2>Список КВАС</h2><span class="count"></span></div><button id="export">Экспорт TXT</button></div>
<div id="editor" hidden>
<label for="names">Домены, маски или ссылки — по одному в строке</label>
<div id="rules" hidden><label for="scope">Новые записи</label><select id="scope">
<option value="mask">Маска поддоменов</option><option value="both">Домен и поддомены</option><option value="host">Без маски</option><option value="keep">Как во вводе</option></select><small id="example"></small></div>
<textarea id="names" placeholder="example.org&#10;*.example.org" maxlength="32000"></textarea>
<div id="stats" role="status"></div><div id="changes"></div><div class="actions"><button id="add">Добавить в план</button><button class="primary" disabled id="send">Передать план в SSH</button></div>
<p id="notice" role="status">Изменения применяются только после подтверждения в SSH. Новый план заменяет предыдущий.</p></div>
<input type="search" placeholder="Найти домен, маску или IP" aria-label="Поиск">
<div id="bulk" hidden><label><input id="all" type="checkbox">Выбрать показанные</label><button id="deleteSelected" disabled>Удалить выбранные</button><button id="clearSelection" class="text" hidden>Снять выбор</button></div>
<div id="list"></div><button id="more" hidden>Показать ещё</button></section>
<section id="details" class="panel" hidden></section>
<div id="recovery" class="panel" hidden><h2>Восстановление списка</h2><p>Можно отменить последнее успешное изменение через панель, если после него список не менялся.</p><button id="restore">Вернуть предыдущий список</button></div>
<dialog id="confirm" aria-labelledby="caption"><h2 id="caption"></h2><p id="message"></p><pre id="review" hidden></pre><div class="actions"><button id="cancel">Отменить</button><button class="primary" id="accept">Применить</button></div></dialog>
<div id="toast" role="status" hidden></div>
<p id="hint">Данные на момент запуска. Для обновления запусти новый сеанс. Проверка прохождения трафика не выполнялась.</p>
</article></main>
<script>
'use strict';
const $=s=>document.querySelector(s);
const icons={
 home:'M3 3h7v7H3zM14 3h7v7h-7zM3 14h7v7H3zM14 14h7v7h-7z',
 globe:'M22 12a10 10 0 1 1-20 0 10 10 0 1 1 20 0M2 12h20M12 2q-9 10 0 20 9-10 0-20',
 vpn:'M4 7h16l-4-4M20 17H4l4 4',
 shield:'M12 2l9 4v6q-1 7-9 10-8-3-9-10V6zM8 12l3 3 5-6',
 dns:'M3 3h18v7H3zM3 14h18v7H3zM7 6h1M7 17h1',
 pulse:'M2 12h5l3-9 4 18 3-9h5',
 settings:'M4 7h9m4 0h3M4 17h3m4 0h9M17 7a2 2 0 1 1-4 0 2 2 0 1 1 4 0M11 17a2 2 0 1 1-4 0 2 2 0 1 1 4 0',
 moon:'M21 14A10 10 0 0 1 10 3 9.5 9.5 0 1 0 21 14',
 plus:'M12 5v14M5 12h14',arrow:'M5 12h14m-6-6 6 6-6 6',close:'M5 5l14 14M19 5 5 19',
 trash:'M3 6h18M9 6V3h6v3M6 6l1 15h10l1-15M10 10v7m4-7v7',menu:'M3 6h18M3 12h18M3 18h18',
 sun:'M17 12a5 5 0 1 1-10 0 5 5 0 1 1 10 0M12 1v2m0 18v2M1 12h2m18 0h2M4 4l1 1m14 14 1 1M4 20l1-1M19 5l1-1'
};
const icon=k=>'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="'+icons[k]+'"/></svg>';
const el=$('#snapshot'),info=el.dataset;
const live=info.panel==='1'&&!!info.token&&location.protocol==='https:';
const entries=decode(el.textContent).split(/\r?\n/).map(s=>s.split('#')[0].trim()).filter(Boolean);
el.remove();$('#export').disabled=!entries.length;
function decode(hex){
 const bytes=new Uint8Array(hex.length/2);
 for(let i=0;i<bytes.length;i++)bytes[i]=parseInt(hex.slice(2*i,2*i+2),16);
 return new TextDecoder().decode(bytes);
}
function make(tag,text,cls){
 const e=document.createElement(tag);e.textContent=text;if(cls)e.className=cls;return e;
}
function theme(dark){
 document.body.classList.toggle('dark',dark);
 $('#theme').innerHTML=icon(dark?'sun':'moon');
}
let dark=true;
try{dark=localStorage.getItem('kvas-theme')!=='light'}catch{}
theme(dark);
$('#theme').onclick=()=>{dark=!dark;theme(dark);try{localStorage.setItem('kvas-theme',dark?'dark':'light')}catch{}};
$('#version').textContent=decode(info.version)||'Нет данных';
function formatTime(d){
 const pad=n=>String(n).padStart(2,'0');
 if(!Number.isFinite(d.getTime()))return 'Нет данных';
 return [pad(d.getDate()),pad(d.getMonth()+1),d.getFullYear()].join('.')+' '+[d.getHours(),d.getMinutes(),d.getSeconds()].map(pad).join(':');
}
const stamp=new Date(info.time);
$('#time').textContent='Снимок · '+formatTime(stamp);
$('#stamp').textContent=formatTime(stamp).slice(-8);
const mem=info.memory.split('/').map(v=>Math.round(Number(v)/1024));
const ram=mem.length===2?mem[0]+' из '+mem[1]+' МиБ':'Нет данных';
$('#ram').textContent=mem.length===2?'Доступно '+ram:ram;
$('#usage').style.width=mem[1]?Math.max(0,Math.min(100,100-100*mem[0]/mem[1]))+'%':'0%';
const vpn=decode(info.title)||info.iface||'Нет данных';
const status=({up:'Подключено',down:'Отключено',process:'Процесс запущен'})[info.state]||'Статус неизвестен';
const processState=i=>({'1':'Запущен','0':'Не найден'})[info.services[i]]||'Нет данных';
const ad=({on:'Включена',off:'Выключена',missing:'Нет файла правил'})[info.ads]||'Нет данных';
$('#vpnName').textContent=vpn;$('#iface').textContent=info.iface||'Нет данных';
$('#vpnStatus').textContent=status;$('#vpnStatus').classList.toggle('ok',['up','process'].includes(info.state));
$('#vpnIcon').innerHTML=icon('vpn');
const metrics=info.metrics.split(',').map(Number);
const rss=n=>n>0?(n/1024).toLocaleString('ru-RU',{maximumFractionDigits:2})+' МиБ':'Нет данных';
const health=live&&metrics[0]&&metrics[1]?'Оба процесса запущены':live?'Нет данных':'Снимок';
$('#serviceState').textContent=health;
for(const [label,value] of live?[['Lighttpd · RSS',rss(metrics[0])],['Обработчик · RSS',rss(metrics[1])],['WebUI','1.0.0-rc4']]:[['WebUI','1.0.0-rc4']]){
 const item=make('div','');item.append(make('label',label),make('b',value));$('#processes').append(item);
}
const details={
 2:[['Соединение',vpn],['Интерфейс',info.iface||'Нет данных'],['Состояние',status],...(info.iface==='shadowsocks'?[['ss-redir',processState(2)]]:[])],
 3:[['Список рекламы в dnsmasq',ad],['Процесс dnsmasq',processState(0)]],
 4:[['dnscrypt-proxy',processState(1)],['dnsmasq',processState(0)]],
 5:[['Доступно памяти',ram],['Версия КВАС',decode(info.version)||'Нет данных'],['WebUI','1.0.0-rc4'],['Состояние на момент снимка',health],...(live?['Lighttpd','Обработчик'].map((s,i)=>[s+' · RSS / RssAnon',rss(metrics[i])+' / '+rss(metrics[i+2])]):[]),['Время браузера',formatTime(stamp)]],
 6:[['Режим','Только чтение'],['Версия WebUI','1.0.0-rc4']]
};
for(const [i,title,value,ok] of [[4,'DNSCrypt Proxy',processState(1),info.services[1]==='1'],[4,'DNSMasq',processState(0),info.services[0]==='1'],[3,'Блокировка рекламы',ad,info.ads==='on']]){
 const row=make('div','','line'),button=make('button',title,'text');
 button.onclick=()=>go(i);row.append(button,make('b',value,'tag'+(ok?' ok':'')));$('#services').append(row);
}
const groups=[['Домены','#62a4db'],['Маски','#22b18c'],['IP и сети','#c4ce78'],['Другие','#b491cf']];
const kindOf=v=>v.includes('*')?1:/^[\d.\/-]+$/.test(v)?2:/^[a-z\d.-]+$/i.test(v)?0:3;
const counts=[0,0,0,0];
for(const v of entries)counts[kindOf(v)]++;
$('#total').textContent=entries.length;
groups.forEach(([label,color],i)=>{
 const seg=make('i','');seg.style.background=color;seg.style.flex=counts[i];seg.hidden=!counts[i];$('#breakdown').append(seg);
 if(i===3&&!counts[i])return;
 const item=make('span',''),marker=make('i','');marker.style.background=color;item.append(marker,label+' · '+counts[i]);$('#legend').append(item);
});
function menu(open){$('aside').classList.toggle('open',open)}
$('#menu').innerHTML=icon('menu');$('#fold').insertAdjacentHTML('afterbegin',icon('arrow'));
$('#menu').onclick=()=>{document.body.classList.remove('folded');menu(true)};
$('#fold').onclick=()=>{menu(false);document.body.classList.toggle('folded',innerWidth>1040)};
$('#shade').onclick=()=>menu(false);
document.addEventListener('keydown',e=>{if(e.key==='Escape')menu(false)});
const pages=['Системный монитор','Список КВАС','VPN-соединение','Блокировка рекламы','DNS','Диагностика','Настройки панели'];
const menuGroups=[['Статус','home',[0,5]],['Интернет','globe',[2,4]],['Сетевые правила','shield',[1,3]],['Управление','settings',[6]]];
menuGroups.forEach(([name,key,ids])=>{
 const group=make('div','','group');group.innerHTML=icon(key);group.append(name);$('nav').append(group);
 for(const i of ids){const b=make('button',pages[i]);b.dataset.page=i;$('nav').append(b)}
});
if(live){
 const back=make('a','Интерфейс Keenetic ↗');back.href='https://'+location.hostname.replace(/^kvas\./,'')+'/';back.rel='noopener noreferrer';back.target='_blank';$('nav').append(back);
}
document.querySelectorAll('[data-page]').forEach(b=>{
 if(!b.textContent)b.innerHTML=icon('arrow');
 b.onclick=()=>go(Number(b.dataset.page));
});
$('#options').innerHTML=icon('settings');$('#options').onclick=()=>go(6);
$('#find').innerHTML='<svg viewBox="0 0 24 24" fill="none" stroke="currentColor"><circle cx="10" cy="10" r="7"/><path d="m15 15 6 6"/></svg>';
$('#openList').innerHTML=icon('arrow');
$('#find').onclick=$('#openList').onclick=()=>{go(1);$('input[type=search]').focus()};
let renderDevices,renderControl,renderTools;
function go(i){
 $('#recovery').hidden=!live||i!==6;
 menu(false);
 document.querySelectorAll('nav button').forEach(b=>b.classList.toggle('active',Number(b.dataset.page)===i));
 $('#overview').hidden=i!==0;$('#domains').hidden=i!==1;
 const box=$('#details');box.hidden=i<2;box.replaceChildren(make('h2',pages[i]));
 for(const [key,value] of details[i]||[]){
  const row=make('div','','line');row.append(make('span',key),make('b',value,/^(Запущен|Включена|Подключено|Оба процесса запущены)$/.test(value)?'good':/^(Отключено|Выключена|Не запущен)$/.test(value)?'inactive':''));box.append(row);
 }
 if(i===5){
  const form=make('form',''),query=make('input',''),check=make('button','Проверить домен'),out=make('p','');
  query.id='lookup';query.placeholder='Домен или ссылка';query.setAttribute('aria-label',query.placeholder);
  out.setAttribute('role','status');form.append(query,check,out);
  form.onsubmit=e=>{
   e.preventDefault();
   try{
    const host=domain(query.value);
    if(host.startsWith('*.'))throw Error();
    const found=entries.filter(v=>{
     try{
      const rule=domain(v);
      if(rule.startsWith('*.'))return host.endsWith(rule.slice(1));
      return rule===host||host.endsWith('.'+rule);
     }catch{return false}
    });
    out.textContent=host+' · '+(found.length?'Подходящие правила — '+found.join(', '):'Совпадений в доменных правилах нет.');
   }catch{out.textContent='Введи конкретный домен или ссылку.'}
  };
  box.append(form,make('p','Поиск по снимку без запроса DNS. Домен включает поддомены, маска *. — только поддомены. IP, сети и фактический маршрут не проверяются.'));
 }
 if(renderControl&&i>=2&&i<=4)renderControl(i,box);
 if(i===6){
  const b=make('button','Сменить тему');b.onclick=$('#theme').onclick;box.append(b);
  if(live){
   if(renderDevices)renderDevices(box);
   if(location.hostname.startsWith('kvas.'))box.append(make('p','HTTPS через KeenDNS · '+location.hostname));
   else {
   const ca=make('a','Скачать сертификат центра (.cer)','btn');
   ca.href='/kvas/kvas-ca.cer';ca.download='kvas-ca.cer';box.append(ca);
   box.append(make('p','Перед установкой сравни SHA-256 с результатом kvas-webui certificate в SSH.'));
   }
  }
 }
 if(renderTools&&i>=2)renderTools(i,box);
 scrollTo(0,0);
}
$('#export').onclick=()=>{
 const link=document.createElement('a');
 link.href=URL.createObjectURL(new Blob([entries.join('\n')+'\n'],{type:'text/plain'}));
 link.download='kvas-hosts.txt';link.click();setTimeout(()=>URL.revokeObjectURL(link.href),1000);
};
go(0);
const delta=new Map();
const editor=!!info.token && location.protocol==='https:';
function domain(raw){
 let s=raw.trim().toLowerCase(),mask=s.startsWith('*.');
 if(mask)s=s.slice(2);
 if(!s||/[\s@\\]/.test(s)||(!/^https?:\/\//.test(s)&&s.includes('://')))throw Error();
 const host=new URL(/^https?:\/\//.test(s)?s:'https://'+s).hostname.replace(/\.$/,'');
 if(host.includes('*')||!valid(host))throw Error();
 return (mask?'*.':'')+host;
}
function valid(s){
 const h=s.replace(/^\*\./,'');
 return h.length<=253 && h.includes('.') && /[a-z]/i.test(h.split('.').pop()) &&
   h.split('.').every(v=>/^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$/i.test(v));
}
const selected=new Set();
const scope=$('#scope');
if(live){
 $('#rules').hidden=$('#bulk').hidden=false;
 try{scope.value=localStorage.getItem('kvas-scope')||'mask'}catch{}
 if(!scope.value)scope.value='mask';
 function example(){
  $('#example').textContent='https://www.example.org/page → '+normalized('https://www.example.org/page').join(' и ')+'. Режим действует на следующие добавления и импорт TXT.';
 }
 scope.onchange=()=>{example();try{localStorage.setItem('kvas-scope',scope.value)}catch{}};
 example();
}
function normalized(raw){
 const v=domain(raw);
 if(!live||scope.value==='keep')return [v];
 const host=v.replace(/^\*\./,'').replace(/^www\.(?=[^.]+\.)/,'');
 if(host.includes('*')||!valid(host))throw Error();
 return scope.value==='both'?[host,'*.'+host]:[scope.value==='host'?host:'*.'+host];
}
function summaryText(){
 const added=[...delta.values()].filter(op=>op==='+').length;
 return 'Добавить '+added+' · Удалить '+(delta.size-added);
}
const maxChanges=live?500:50;
function fits(names){
 return delta.size+names.length<=maxChanges && [...delta.keys(),...names].reduce((n,h)=>n+h.length+2,64)<=16384;
}
function plan(stats=''){
 $('#stats').textContent=stats||(live&&delta.size?summaryText():'');
 $('#changes').replaceChildren();
 for(const [name,op] of delta){
  const item=document.createElement('div'),cancel=document.createElement('button');
  item.className='line between';item.textContent=op+' '+name;
  cancel.textContent='Отменить';cancel.onclick=()=>{delta.delete(name);plan()};
  item.append(cancel);$('#changes').append(item);
 }
 $('#send').disabled=!delta.size;
 $('#notice').textContent=live?(delta.size?'Проверь план перед применением.':'До 500 правок и 16 КиБ.'):delta.size?'Проверь изменения. До подтверждения в SSH маршруты останутся прежними.':'До 50 правок за раз. Изменения применяются только после подтверждения в SSH.';
 draw();
}
if(editor){
 $('#editor').hidden=false;
 $('footer').textContent='WebUI 1.0.0-rc4 · Правки через SSH';
 details[6][0][1]='Подтверждение в SSH';
 $('#add').onclick=()=>{
  if(!$('#names').value.trim())return;
  const raw=$('#names').value.split(/\r?\n/).map(v=>v.trim()).filter(v=>v&&!v.startsWith('#'));
  const existing=new Set(entries.map(s=>s.toLowerCase())),seen=new Set(),names=[];
  let duplicate=0,skipped=0,invalid=0;
  for(const line of raw){
   try{
    for(const h of normalized(line)){
     if(seen.has(h)){duplicate++;continue}
     seen.add(h);
     if(existing.has(h)||delta.has(h)){skipped++;continue}
     names.push(h);
    }
   }catch{invalid++}
  }
  const stats='Новых правил '+names.length+' · Уже в списке или плане '+skipped+' · Повторов '+duplicate+' · Ошибок '+invalid;
  $('#stats').textContent=stats;
  if(invalid){$('#notice').textContent='Проверь адреса. Партия целиком оставлена в поле ввода.';return}
  if(!names.length){$('#notice').textContent='Нет новых адресов.';return}
  if(!fits(names)){$('#notice').textContent='Лимит — '+maxChanges+' правок и 16 КиБ. Уменьши план.';return}
  for(const h of names)delta.set(h,'+');
  $('#names').value='';plan(stats);
 };
 $('#send').onclick=async()=>{
  const body=[info.base,...Array.from(delta,([h,op])=>op+h)].join('\n');
  $('#send').disabled=true;
  try{
   const r=await fetch('/plan',{method:'POST',headers:{'Content-Type':'text/plain','X-Kvas-Token':info.token},body});
   if(!r.ok||(await r.text()).trim()!=='QUEUED')throw Error();
   $('#notice').textContent='План передан. В SSH введи p, проверь строки и подтверди командой APPLY. Затем нажми Ctrl+F5.';
  }catch{$('#notice').textContent='Не удалось передать план. Проверь сеанс и адрес панели.';$('#send').disabled=false}
 };
}
let matches,limit;
function visible(){
 return matches.slice(0,limit).filter(v=>valid(v)&&!delta.has(v));
}
function selection(){
 const rows=visible(),num=rows.filter(v=>selected.has(v)).length;
 $('#all').disabled=!rows.length;
 $('#all').checked=!!num&&num===rows.length;
 $('#all').indeterminate=!!num&&num<rows.length;
 $('#deleteSelected').textContent='Удалить выбранные ('+selected.size+')';
 $('#deleteSelected').disabled=!selected.size;
 $('#clearSelection').hidden=!selected.size;
}
$('#all').onchange=()=>{
 for(const h of visible())if($('#all').checked)selected.add(h);else selected.delete(h);
 draw();
};
$('#clearSelection').onclick=()=>{selected.clear();draw()};
$('#deleteSelected').onclick=()=>{
 if(!fits([...selected])){$('#notice').textContent='Слишком много правок. Уменьши выбор до 500 записей и 16 КиБ.';$('#notice').scrollIntoView({block:'center'});return}
 for(const h of selected)delta.set(h,'-');
 selected.clear();plan();$('#send').scrollIntoView({block:'center'});
};
function draw(){
 const list=$('#list');list.replaceChildren();
 $('.count').textContent=matches.length+' из '+entries.length;
 for(const value of matches.slice(0,limit)){
  const row=document.createElement('div'),name=document.createElement('b'),kind=document.createElement('small');
  row.className='line between';name.textContent=value;
  kind.textContent=value.includes('*')?'Маска':/^[\d.\/-]+$/.test(value)?'IP / сеть':/^[a-z\d.-]+$/i.test(value)?'Домен':'Запись';
  const tools=document.createElement('span');tools.className='row';tools.append(kind);
  if(editor && valid(value)){
   const remove=document.createElement('button');remove.className='text';remove.innerHTML=icon('trash');
   remove.setAttribute('aria-label','Удалить '+value);remove.disabled=delta.has(value);
   remove.onclick=()=>{
    if(!fits([value])){$('#notice').textContent='Лимит — '+maxChanges+' правок и 16 КиБ. Уменьши план.';return}
    selected.delete(value);delta.set(value,'-');plan();$('#editor').scrollIntoView({block:'center'});
   };
   tools.append(remove);
  }
  if(live&&valid(value)){
   const label=make('label',''),tick=make('input','');tick.type='checkbox';tick.checked=selected.has(value);tick.disabled=delta.has(value);
   tick.onchange=()=>{if(tick.checked)selected.add(value);else selected.delete(value);selection()};
   label.append(tick,name);row.append(label);
  }else row.append(name);
  row.append(tools);list.append(row);
 }
 if(!matches.length)list.textContent=entries.length?'Совпадений нет':'Список пуст';
 $('#more').hidden=matches.length<=limit;if(live)selection();
}
function search(){
 const q=$('input[type=search]').value.trim().toLowerCase();
 matches=entries.filter(s=>s.toLowerCase().includes(q));limit=40;draw();
}
$('input[type=search]').oninput=search;$('#more').onclick=()=>{limit+=40;draw()};search();
if(live){
 $('footer').textContent='WebUI 1.0.0-rc4 · Локальная панель';
 details[6][0][1]='Правки в браузере';
 details[6].push(['Восстановление','Одна предыдущая версия списка']);
 $('#hint').textContent='Данные на момент снимка. Нажми «Обновить» для нового замера. Состояние интерфейса не гарантирует прохождение трафика.';
 $('#send').textContent='Проверить и применить';
 $('#notice').textContent='До 500 правок и 16 КиБ. Перед записью ты увидишь весь план.';
 const file=make('input',''),importButton=make('button','Импорт TXT');
 file.type='file';file.id='import';file.hidden=true;file.accept='.txt,text/plain';
 $('#add').after(importButton,file);importButton.onclick=()=>file.click();
 file.onchange=async()=>{
  const f=file.files[0];file.value='';if(!f)return;
  try{
   if(f.size>262144)throw Error();
   const text=new TextDecoder('utf-8',{fatal:true}).decode(await f.arrayBuffer());
   const lines=text.split(/\r?\n/).map(v=>v.trim()).filter(v=>v&&!v.startsWith('#'));
   if(!lines.length||$('#names').value.trim()){$('#notice').textContent='Нужен непустой TXT и свободное поле ввода.';return}
   $('#names').value=lines.join('\n');$('#add').click();
  }catch{$('#notice').textContent='Нужен TXT в UTF-8 до 256 КиБ.'}
 };
 const [revision,adsState,dnsState,...options]=decode($('#control').textContent).trim().split(/\s+/);
 let labels=[];
 try{labels=JSON.parse(decode($('#control').dataset.labels))}catch{}
 renderControl=(i,box)=>{
  function button(title,action,value,warning){
   const b=make('button',title);b.dataset.action=action;
   b.onclick=()=>{
    if(delta.size||selected.size||$('#names').value.trim()){
     accept.hidden=true;cancel.hidden=false;cancel.textContent='Закрыть';
     show('Есть черновик','Заверши работу со списком доменов перед переключением.');return;
    }
    cancel.hidden=accept.hidden=false;cancel.textContent='Отменить';accept.textContent='Подтвердить';
    show(title+'?',warning+' Возможен краткий перерыв DNS или VPN. Восстановление списка доменов эти настройки не отменяет.');
    accept.onclick=()=>run(action,revision+'.'+value);cancel.focus();
   };
   return b;
  }
  if(i===2){
   const active=make('div','','vpnChoice active');active.append(make('strong',vpn),make('span','Выбран для КВАС','tag ok'));
   box.replaceChildren(make('h2',pages[i]),active,make('p',(info.iface||'Интерфейс неизвестен')+' · '+status),make('h3','Другие подключения'));
   box.append(make('p','Выбери подключённый интерфейс для списка КВАС. Сканирование и переподключение остальных туннелей не выполняются.'));
   for(const id of options){
    const name=labels.find(x=>x.id===id)?.description;
    const row=make('div','','vpnChoice'),label=make('strong',name||id);
    if(name)label.append(make('small',id));
    const pick=button('Переключить на '+(name?name+' ('+id+')':id),'vpn',id,'Трафик КВАС изменит маршрут. Проверь зависимости каскада VPN.');
    pick.textContent='Выбрать';pick.setAttribute('aria-label','Выбрать '+(name||id));row.append(label,pick);box.append(row);
   }
   if(!options.length)box.append(make('p','Нет доступных альтернатив WireGuard / AWG в списке КВАС. Обнови снимок после подключения.'));
   return;
  }
  if(i===3){
   const count=make('button','Посчитать записи'),out=make('output','');
   count.id='adcount';out.id='adtotal';
   count.onclick=()=>run('adcount','');
   box.append(make('h3','Список блокировки'),make('p','Подсчёт выполняется по запросу. Число записей в файле может отличаться от числа уникальных доменов.'),count,out);
  }
  const state=i===3?adsState:dnsState;
  if(!['on','off'].includes(state)){box.append(make('p','Только просмотр. Не подтверждена совместимость конфигурации КВАС с переключением.'));return}
  const want=state==='on'?'off':'on';
  const toggle=button((want==='on'?'Включить ':'Отключить ')+(i===3?'блокировку рекламы':'DNSCrypt'),(i===3?'ads':'dns')+want,want,
   i===3?'Будет перезапущен dnsmasq. Файл рекламы и источники сохранятся.':want==='off'?'DNS-запросы могут передаваться без шифрования.':'КВАС перенастроит DNS и перезапустит службы.');
  const row=make('div','','serviceSetting'),name=i===3?'Блокировка рекламы':'Шифрование DNS';
  toggle.className='switch';toggle.setAttribute('role','switch');toggle.setAttribute('aria-label',name);toggle.setAttribute('aria-checked',String(state==='on'));
  toggle.replaceChildren(make('span',state==='on'?'Вкл':'Выкл'),make('i',''));
  row.append(make('strong',name),toggle);box.querySelector('h2').after(row);
 };
 const dialog=$('#confirm'),accept=$('#accept'),cancel=$('#cancel'),title=$('#caption'),message=$('#message'),review=$('#review');
 const refresh=document.createElement('button');
 refresh.id='refresh';refresh.title='Обновить снимок';refresh.setAttribute('aria-label','Обновить снимок');
 refresh.innerHTML='<svg viewBox="0 0 24 24" fill="none" stroke="currentColor"><path d="M20 11a8 8 0 1 0-2 7M20 4v7h-7"/></svg><span class="wide">Обновить</span>';
 $('.badge').replaceWith(refresh);
 let busy=false;
 dialog.oncancel=e=>{if(busy)e.preventDefault()};
 cancel.onclick=()=>dialog.close();
 function show(head,text,lines=''){
  title.textContent=head;message.textContent=text;
  review.hidden=!lines;review.textContent=lines;
  if(!dialog.open)dialog.showModal();
 }
 async function call(body){
  const ctrl=new AbortController(),timer=setTimeout(()=>ctrl.abort(),10000);
  let r;
  try{r=await fetch('/kvas/api',{method:'POST',cache:'no-store',headers:{'Content-Type':'text/plain','X-Kvas-Token':info.token},body,signal:ctrl.signal})}finally{clearTimeout(timer)}
  if(r.status===401){location.replace('/kvas/');throw Error('Сеанс завершён.')}
  if(r.status===409)throw Error('Другая операция уже выполняется. Обнови снимок чуть позже.');
  if(r.status===403)throw Error('Сеанс изменился. Перезагрузи страницу.');
  if(!r.ok)throw Error('Запрос отклонён. Проверь состояние панели.');
  return (await r.text()).trim();
 }
 async function devices(box){
  const area=make('section','');
  area.id='devices';
  box.append(area);
  async function change(command,question){
   if(!confirm(question))return;
   try{
    await call(command);
    if(command==='logout'||command==='revoke-all')location.replace('/kvas/');
    else{area.remove();devices(box)}
   }catch(e){area.append(make('p',e.message))}
  }
  area.append(make('h2','Устройства и сеансы'));
  const loading=make('p','Загрузка…');area.append(loading);
  try{
   const lines=(await call('devices')).split('\n');
   loading.remove();
   for(const line of lines){
    const [id,client,issued,until,type,here]=line.split(' ');
    const row=make('div','','line'),text=make('div','');
    const title=client.replace('/',' · ')+(here==='here'?' · Этот браузер':'');
    const date=n=>formatTime(new Date(Number(n)*1000));
    text.append(make('b',title),make('p',(type==='trusted'?'Доверенный браузер':'Разовый вход')+' · '+id.slice(0,6)),
      make('small','Вход '+date(issued)+' · До '+date(until)));
    const btn=make('button',here==='here'?'Выйти':'Отозвать');
    btn.onclick=()=>here==='here'?change('logout','Завершить сеанс на этом устройстве?'):change('revoke '+id,'Отозвать доступ для '+title+' ('+id.slice(0,6)+')?');
    row.append(text,btn);area.append(row);
   }
   const all=make('button','Выйти на всех устройствах');
   all.onclick=()=>change('revoke-all','Завершить все сеансы КВАС, включая текущий?');
   area.append(all,make('p','Выход из Keenetic не завершает сеанс КВАС.'));
  }catch(e){loading.textContent=e.message}
 }
 renderDevices=devices;
 window.addEventListener('pageshow',e=>{if(e.persisted)location.reload()});
 function notice(head,text){
  accept.hidden=true;cancel.hidden=false;cancel.textContent='Закрыть';show(head,text);
 }
 function task(action,data,done,warning){
  if(!warning)return run(action,data,done);
  if(delta.size||selected.size||$('#names').value.trim())return notice('Есть черновик','Сначала заверши работу со списком КВАС.');
  cancel.hidden=accept.hidden=false;cancel.textContent='Отменить';accept.textContent='Подтвердить';
  show('Подтвердить действие?',warning);
  accept.onclick=()=>run(action,data,done);cancel.focus();
 }
 renderTools=(i,box)=>{
  function button(label,fn){
   const b=make('button',label);b.type='button';b.onclick=fn;return b;
  }
  function section(label,desc){
   const area=make('div','','tools'),result=make('div','');
   area.append(make('h3',label),make('p',desc),result);box.append(area);
   return (label,fn)=>{area.insertBefore(button(label,fn),result);return result};
  }
  const reload=()=>location.reload();
  function host(input){
   const h=domain(input.value);if(h.startsWith('*.'))throw Error();return h;
  }
  if(i===3){
   const area=section('Источники и исключения','Изменения сохраняются сразу после подтверждения. Пересобери список, чтобы применить их. Добавляй только доверенные hosts-файлы.');
   const result=area('Показать списки',()=>task('filters','',filters));
   const names=v=>{
    const parts=v.split('/'),file=parts[parts.length-1];
    return ({'add.2o7Net':'Трекеры 2o7','add.Dead':'Неактивные адреса','add.Risk':'Опасные сайты','add.Spam':'Спам'})[parts[6]]||
      (parts[3]==='StevenBlack'?'StevenBlack · '+parts.slice(6,-1).join(' / '):parts[3]+' · '+({porn:'Контент 18+',ads:'Реклама'}[file]||file));
   };
   function filters(d){
    const checks=new Map();
    result.replaceChildren();
    for(const [key,label,items,hint] of [['source','Источники',d.sources,'https://raw.githubusercontent.com/…'],['allow','Разрешённые домены и их поддомены',d.exceptions,'example.org']]){
     const input=make('input','');input.placeholder=hint;input.setAttribute('aria-label',label);
     function change(op,v){task(key+op,d.rev+'\n'+v,filters,(op==='add'?'Добавить запись? ':'Удалить запись? ')+v)}
     result.append(make('h3',label+' · '+items.length));
     if(key==='source')result.append(button('Проверить источники',()=>task('probe','',rows=>{
      for(const r of rows){
       const el=checks.get(r.url);if(!el)continue;
       el.textContent=r.code==='200'?'Доступен':'Нет подтверждения · '+(r.code||'тайм-аут');
       el.className=r.code==='200'?'good':'inactive';
      }
     })));
     for(const v of items){
      const row=make('div','','toolrow'),cell=make('span',v);
      if(key==='source'){
       const detail=make('details','','source'),status=make('small','');
       detail.append(make('summary',names(v)),make('div',v));cell.replaceChildren(detail,status);checks.set(v,status);
      }
      row.append(cell,button('Удалить',()=>change('del',v)));result.append(row);
     }
     const row=make('div','','toolrow');
     row.append(input,button('Добавить',()=>{
      try{
       const v=key==='allow'?host(input):input.value.trim();
       if(!v||key==='source'&&!/^https:\/\/raw\.githubusercontent\.com\/[\w./-]+$/.test(v))throw Error();
       change('add',v);
      }catch{notice('Проверь запись',hint)}
     }));result.append(row);
    }
    result.append(button('Пересобрать список',()=>task('rebuild',d.rev,reload,'Загрузить все источники и заменить список блокировки? Это может занять несколько минут. При включённой блокировке перезапустится dnsmasq.')));
   }
  }
  if(i===5){
   const check=section('DNS и маршрут','Введи домен в поле выше. Роутер запросит DNS и проверит до 6 адресов IPv4. Расчёт маршрута по ipset не учитывает все политики клиента.');
   const out=check('Проверить на роутере',()=>{
    let h;try{h=host($('#lookup'))}catch{return notice('Укажи домен','Введи конкретный домен или ссылку без маски.')}
    task('lookup',h,d=>{
     out.replaceChildren(make('p',d.host+' · В файле блокировки — '+({yes:'есть',no:'нет'}[d.ads]||'неизвестно')+'. Наличие записи не гарантирует блокировку.'));
     if(!d.addresses.length)out.append(make('p','Нет ответа IPv4 или kdig недоступен.'));
     for(const a of d.addresses)out.append(make('p',a.ip+' · ipset unblock — '+({yes:'есть',no:'нет'}[a.set]||'неизвестно')+' · Интерфейс — '+(a.iface||'не определён')));
    });
   });
   const internet=section('Интернет и внешний IP','По кнопке роутер обратится к www.gstatic.com и api.ipify.org. Сервисы увидят внешние IP. TCP — время установки соединения с api.ipify.org с роутера.');
   const geo=section('Страна и провайдер','Запрос к ipwho.is через оба интерфейса. Сервис увидит IP. Геолокация приблизительная.');
   const locationOut=geo('Определить страну и провайдера',()=>task('geo','',d=>locationOut.replaceChildren(make('p','Основной маршрут · '+(d.direct||'Нет данных')),make('p','VPN · '+(d.tunnel||'Нет данных')))));
   const net=internet('Проверить интернет',()=>task('internet','',d=>net.replaceChildren(make('p','Проверка HTTPS · '+(d.web==='204'?'Успешно':'Нет подтверждения ('+d.web+')')),make('p','Основной маршрут '+d.wan+' · '+(d.direct||'Нет данных')),make('p','VPN '+d.vpn+' · '+(d.tunnel||'Нет данных')))));
  }
  if(i===2||i===6){
   const area=i===2?section('Маршрутизация КВАС','Пауза действует до возобновления или пересоздания правил КВАС. Состояние туннелей не меняется.'):section('Копия настроек КВАС','Три последних архива, включая автоматические. Копия 0.9.0 хранится отдельно. Время показано в часовом поясе браузера.');
   const inspect=()=>task('info','',display);
   const result=area(i===2?'Проверить правило':'Показать копии и версию для отката',inspect);
   function display(d){
    result.replaceChildren();
    if(i===2){
     const active=d.route==='active';
     result.append(make('p',active?'Правило КВАС активно':d.route==='paused'?'Маршрутизация приостановлена':'Штатное правило WireGuard не определено. Управление недоступно.'));
     if(d.route==='unknown')return;
     result.append(button(active?'Приостановить':'Возобновить',()=>task(active?'pause':'resume',d.rev,inspect,active?'Трафик из списка КВАС может пойти напрямую, в обход VPN. Приостановить маршрутизацию?':'Вернуть правило маршрутизации КВАС?')));
     if(active)result.append(button('Обновить маршруты',()=>task('routes',d.rev,reload,'Обновить правила КВАС и перезапустить службы DNS? Возможен перерыв связи.')));
    }else{
     result.append(make('p','Локальный сертификат порта 8787 действителен до '+(d.expires?formatTime(new Date(d.expires)):'дата неизвестна')),button('Создать копию',()=>task('backup',d.rev,inspect,'Сохранить настройки? При наличии трёх архивов самый старый будет удалён.')));
     for(const item of d.points){
      const row=make('section','','point'),desc=make('details',''),body=d.rev+'\n'+item.id;
      const date=formatTime(new Date(item.date.replace(' UTC','Z').replace(' ','T')));
      const name=({auto:'Автоматическая',legacy:'Из версии 0.9.0',backup:'Ручная'})[item.reason];
      row.append(make('strong',date),make('p',name+' · '+(Number(item.size)/1048576).toFixed(2).replace('.',',')+' МиБ'));
      const list=item.files.split('\n').filter(Boolean);
      desc.append(make('summary','Состав копии · '+list.length));
      for(const f of list)desc.append(make('div',f.replace(/^\.\//,'').replace(/\.absent$/,' — отсутствует')));
      const checked=make('p','');
      row.append(desc,button('Проверить',()=>task('verify',body,()=>{checked.textContent='✓ Целостность подтверждена';checked.className='good'})),
       button('Скачать',()=>task('export',body,()=>{},'Скачать архив настроек? Он содержит конфиденциальные данные. Храни его в защищённом месте.')),
       button('Восстановить',()=>task('recover',body,reload,'Восстановить настройки от '+date+'? Возможен перерыв DNS и VPN. Нужны тот же интерфейс и DNS-сервер. Перед восстановлением создаётся автоматическая копия.')),checked);
      result.append(row);
     }
     if(d.previous)result.append(button('Вернуть WebUI '+d.previous,()=>task('rollback','',reload,'Перезапустить панель с версией '+d.previous+'? Настройки КВАС сохранятся.')));
    }
   }
  }
  if(i===6){
   const history=section('Последние операции','До 30 записей с запуска панели. Домены и пароли в журнал не попадают.');
   const actions={apply:'Правки списка',restore:'Возврат списка',backup:'Копия настроек',recover:'Восстановление',routes:'Обновление маршрутов',verify:'Проверка копии',export:'Подготовка архива',rebuild:'Пересборка фильтров',vpn:'Смена VPN',adson:'Включение блокировки',adsoff:'Отключение блокировки',dnson:'Включение DNSCrypt',dnsoff:'Отключение DNSCrypt',pause:'Пауза КВАС',resume:'Возобновление КВАС',sourceadd:'Добавление источника',sourcedel:'Удаление источника',allowadd:'Добавление исключения',allowdel:'Удаление исключения',upgrade:'Обновление панели',rollback:'Откат панели',backupfailed:'Ошибка автокопии'};
   const log=history('Показать журнал',()=>task('journal','',rows=>{
    log.replaceChildren();if(!rows.length)log.append(make('p','Пока нет записей'));
    for(const [ts,action,outcome] of rows){
     const row=make('div','','toolrow'),ok=['ok','saved','data'].includes(outcome);
     row.append(make('span',formatTime(new Date(+ts*1000))+' · '+(actions[action]||action)),make('b',ok?'Готово':outcome==='restarting'?'Запрошено':'Проверь результат',ok?'good':'inactive'));log.append(row);
    }
   }));
   const area=section('Обновление WebUI','Установлена версия 1.0.0-rc4. Проверка обращается к GitHub только по кнопке.');
   const out=area('Проверить обновления',()=>task('checkui','',d=>{
    out.replaceChildren(make('p','Версия на GitHub · '+d.version));
    const [base,rc]=d.version.split('-rc'),parts=[...base.split('.').map(Number),rc?Number(rc):Infinity],current=[1,0,0,4],idx=parts.findIndex((v,j)=>v!==current[j]);
    if(idx<0||parts[idx]<current[idx])return;
    const link=make('a','Открыть README на GitHub');link.href='https://github.com/roblencheg/KVAS_webui#readme';link.target='_blank';link.rel='noopener noreferrer';
    out.append(link,button('Установить '+d.version,()=>{
     const pin=prompt('Вставь SHA-256 установщика из README для этой версии');
     if(pin===null)return;
     if(pin.trim().toLowerCase()!==d.digest)return notice('SHA-256 не совпал','Установка отменена.');
     task('upgrade',d.digest,reload,'Обновить WebUI до '+d.version+'? Служба панели перезапустится.');
    }));
   }));
  }
 };
 async function run(action,data,done){
  if(busy)return;
  busy=true;accept.hidden=cancel.hidden=true;
  show(done?(action==='rebuild'?'Загружаем источники':'Выполняем запрос'):action==='adcount'?'Считаем записи':action==='refresh'?'Обновляем снимок':'Применяем изменения','Дождись ответа роутера.');
  try{
   const id=Array.from(crypto.getRandomValues(new Uint8Array(16)),x=>x.toString(16).padStart(2,'0')).join('');
   if(await call(id+' '+action+'\n'+data)!==id)throw Error();
   for(let i=0;i<(action==='rebuild'?340:66);i++){
    await new Promise(resolve=>setTimeout(resolve,i<3?450:i<12?2000:5000));
    const [current,status]= (await call('status')).split(' ');
    if(current!==id)continue;
    if(done&&status.startsWith('data-')){
     const obj=JSON.parse(new TextDecoder().decode(Uint8Array.from(atob(status.slice(5)),c=>c.charCodeAt(0))));
     if(action==='export'){
      const r=await fetch('/kvas/api',{method:'POST',cache:'no-store',headers:{'Content-Type':'text/plain','X-Kvas-Token':info.token},body:'download '+id});
      if(!r.ok)throw Error('Архив недоступен. Повтори скачивание.');
      const bytes=await r.arrayBuffer();
      const sum=Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256',bytes)),x=>x.toString(16).padStart(2,'0')).join('');
      if(sum!==obj.sha)throw Error('Контрольная сумма не совпала.');
      const a=make('a','');a.href=URL.createObjectURL(new Blob([bytes],{type:'application/gzip'}));a.download='kvas-'+sum.slice(0,12)+'.tar.gz';a.click();setTimeout(()=>URL.revokeObjectURL(a.href),30000);
     }
     dialog.close();busy=false;done(obj);return;
    }
    if(status==='restarting')return notice('Запрос принят','Панель будет перезапущена. Через минуту обнови вкладку и проверь версию. Журнал в SSH — /opt/etc/kvas-webui/state/activation.log');
    if(action==='adcount'){
     if(!/^count-\d+$/.test(status))throw Error('Не удалось прочитать список рекламы.');
     $('#adtotal').textContent='Записей в файле — '+Number(status.slice(6)).toLocaleString('ru-RU');
     dialog.close();return;
    }
    if(status==='ok'||status==='saved'){
     try{sessionStorage.setItem('kvas-feedback',action)}catch{}
     location.reload();return;
    }
    const errors={
     backupfailed:'Не удалось создать автоматическую копию. Изменения отменены. Проверь свободное место на /opt.',
     taskfailed:'Операция не подтверждена. Проверь состояние служб и /tmp/kvas-webui-service/private/task.log через SSH.',
     changed:'Состояние изменилось или операция недоступна. Обнови снимок.',
     adsrollback:'Не удалось переключить блокировку. Конфигурация dnsmasq восстановлена.',
     unverified:'Результат не подтверждён. Возможны частичные изменения. Проверь DNS и VPN в SSH, затем обнови снимок.',
     stale:'Список уже изменился. Обнови снимок и составь план заново.',
     missing:'Нет резервной копии, которая соответствует текущему списку.',
     reverted:'KVAS вернул ошибку. Предыдущий список восстановлен. Проверь DNS и VPN.',
     invalid:'Проверь записи, комментарии и дубли. Список не изменён.',
     'saved-snapshot':'Список записан, но снимок устарел. Нажми «Обновить».'
    };
    throw Error(errors[status]||'Проверь список, DNS и VPN перед следующей операцией. Журнал доступен через SSH.');
   }
   throw Error();
  }catch(e){
   show('Проверь результат',e.name==='Error'&&e.message?e.message:'Ответ не получен. Обнови снимок перед повторной попыткой.');
   cancel.hidden=false;cancel.textContent='Закрыть';
  }finally{busy=false}
 }
 function ask(action){
  const restore=action==='restore',update=action==='refresh';
  const lines=action==='apply'?Array.from(delta,([h,op])=>op+h).join('\n'):'';
  if(action==='apply'&&entries.length+[...delta.values()].reduce((n,op)=>n+(op==='+'?1:-1),0)<1){
   accept.hidden=true;cancel.hidden=false;cancel.textContent='Закрыть';
   show('Нельзя удалить весь список','Оставь хотя бы одну запись или добавь новую в план.');return;
  }
  if(action==='apply'&&($('#names').value.trim()||selected.size)){
   accept.hidden=true;cancel.hidden=false;cancel.textContent='Закрыть';
   show('План не завершён','Добавь введённые адреса в план или очисти поле. Для отмеченных строк нажми «Удалить выбранные» или сними выбор.');return;
  }
  if(update&&!selected.size&&!delta.size&&!$('#names').value.trim())return run(action,'');
  cancel.hidden=accept.hidden=false;cancel.textContent='Отменить';
  accept.textContent=restore?'Восстановить':update?'Обновить':'Применить';
  show(restore?'Вернуть предыдущий список?':update?'Сбросить черновик?':'Применить план?',
    update?'При обновлении несохранённые правки исчезнут.':
    (restore?'Текущий список заменится предыдущей версией. ':summaryText()+'. Перед записью панель сохранит копию списка. ')+
    'Обновление KVAS может временно прервать DNS и VPN.',lines);
  accept.onclick=()=>run(action,update?'':info.base+(lines?'\n'+lines:''));
  cancel.focus();
 }
 refresh.onclick=()=>ask('refresh');
 $('#send').onclick=()=>ask('apply');
 $('#restore').onclick=()=>ask('restore');
 try{
  const result=sessionStorage.getItem('kvas-feedback');
  sessionStorage.removeItem('kvas-feedback');
  if(result){
   const page={apply:1,vpn:2,adson:3,adsoff:3,dnson:4,dnsoff:4}[result];if(page)go(page);
   $('#toast').textContent=({apply:'Список обновлён. Проверь VPN и DNS.',refresh:'Снимок обновлён',restore:'Предыдущий список восстановлен'})[result]||'Настройка изменена. Проверь соединение.';
   $('#toast').hidden=false;setTimeout(()=>$('#toast').hidden=true,5000);
  }
 }catch{}
}
</script></html>
HTML
