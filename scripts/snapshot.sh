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
description=
if [ "$cli" = shadowsocks ]; then
    description=Shadowsocks
    if [ "$(process ss-redir)" = 1 ]; then vpnstate=process; fi
elif [ -n "$cli" ] && command -v jq >/dev/null && command -v curl >/dev/null; then
    summary=$(curl -q -fs --noproxy '*' --max-time 3 http://127.0.0.1:79/rci/show/interface 2>/dev/null |
      jq -c --arg iface "$cli" 'first(.[] | select(.id==$iface) | {state,description})' 2>/dev/null || :)
    vpnstate=$(printf '%s' "$summary" | jq -r '.state // empty' 2>/dev/null || :)
    description=$(printf '%s' "$summary" | jq -r '.description // empty' 2>/dev/null | head -c 160)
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
:root{--bg:#f4f6f4;--card:white;--ink:#19241f;--soft:#64716b;--line:#e3e8e5;--accent:#c0f678;--ok:#14784e;--mint:#e6f7ed;--nav:#13211e}
.dark{--bg:#101715;--card:#1c2623;--ink:#eff6f1;--soft:#a1b3ac;--line:#32413b;--mint:#223f30;--ok:#91ecac;color-scheme:dark}
body{margin:0;background:var(--bg);color:var(--ink);font:15px/1.45 -apple-system,BlinkMacSystemFont,"Segoe UI",Arial,sans-serif}
button,input,select,textarea,.btn{font:inherit;color:inherit;border:1px solid var(--line);background:var(--card);border-radius:10px;padding:10px 14px;min-width:0}
button,.btn{cursor:pointer;display:inline-flex;align-items:center;justify-content:center;gap:8px;font-size:14px;font-weight:550;transition:.15s}
button:hover,.btn:hover{filter:brightness(.94);box-shadow:0 0 0 2px #82998d30}
svg{width:20px;height:20px;flex:none;vertical-align:middle}
aside{position:fixed;inset:0 auto 0 0;width:234px;background:var(--nav);padding:31px 16px 22px;color:#adc0b9;display:flex;flex-direction:column;overflow:auto;z-index:3}
.brand{display:flex;align-items:center;gap:10px;margin:0 12px 46px;color:white;font-size:24px;font-weight:750;letter-spacing:-1px}
.brand svg{width:36px;height:36px}
.brand small{font-size:11px;letter-spacing:0;color:var(--accent);margin-left:-3px}
nav button,aside>button{background:none;border:none;color:inherit;width:100%;justify-content:start;padding:13px 15px;gap:10px;margin:2px 0;font-weight:500;font-size:14px}
nav button:hover,aside>button:hover{background:#ffffff10}
nav .active,.primary{background:var(--accent);color:#14251b;border-color:transparent;font-weight:600}
nav .active:hover{background:var(--accent)}
hr{border:0;border-top:1px solid #ffffff21;margin:19px 10px}
footer{margin-top:auto;padding:25px 13px 0;font-size:12px;color:#98aba4}
main{margin-left:234px;padding:32px clamp(22px,4vw,74px) 60px}
article{max-width:1180px;margin:auto}
header,.row,.between,.actions{display:flex;align-items:center;gap:12px}
header,.between{justify-content:space-between}
header{margin-bottom:26px}
h1,h2,h3,p{margin:0}
h1{font-size:30px;letter-spacing:-1px}
h2{font-size:20px;letter-spacing:-.5px}
p,small,.muted{color:var(--soft);font-size:14px}
.demo,.badge{border-radius:30px;display:inline-flex;gap:7px;align-items:center;font-size:12px;font-weight:600;padding:6px 11px;background:var(--mint);color:var(--ok)}
.demo{background:#fceecf;color:#825710}
.icon{padding:10px}
.hero{isolation:isolate;position:relative;background:linear-gradient(110deg,#15392f,#15533e);border-radius:20px;padding:28px 32px;color:white;overflow:hidden}
.hero>svg{position:absolute;inset:0 0 0 auto;width:68%;height:100%;z-index:-1}
.hero .row{color:#c1e0d5;font-size:14px;gap:9px}
.dot{width:8px;height:8px;background:var(--accent);border-radius:50%;box-shadow:0 0 0 5px #bafb7319;margin:0 5px}
.hero h2{font-size:30px;margin:9px 0 4px;letter-spacing:-1px}
.hero p{color:#c6dfd7}
.hero button{margin-top:23px}
.grid{display:grid;grid-template-columns:repeat(3,1fr);gap:16px;margin:20px 0}
.grid button{padding:20px;display:block;text-align:left;border-radius:16px;font-weight:400}
.grid strong{display:block;font-size:20px;letter-spacing:-.5px;margin:14px 0 3px}
.tile{display:grid;place-items:center;width:38px;height:38px;border-radius:11px;color:#25805a;background:#dff6e9}
.grid button:nth-child(2) .tile{background:#e8eeff;color:#4264d0}
.grid button:nth-child(3) .tile{background:#f1eaff;color:#8050cf}
.panel{background:var(--card);border-radius:17px;border:1px solid var(--line);padding:22px 24px;margin-bottom:18px}
.panel>h2{margin-bottom:10px}
.line{padding:14px 0;border-bottom:1px solid var(--line);overflow-wrap:anywhere}
.line:last-child{border:none;padding-bottom:0}
.line b{font-weight:550;min-width:0}
.text{border:none;background:transparent;padding:7px;color:var(--soft)}
.count{font-size:13px;color:var(--soft);background:var(--bg);border-radius:7px;padding:3px 8px}
.mark{display:grid;place-items:center;flex:none;width:32px;height:32px;border-radius:9px;font-weight:bold;font-size:16px;background:#315d55;color:white}
.actions{flex-wrap:wrap;margin:16px 0}
input,textarea{width:100%}
textarea{resize:vertical}
label{display:block;margin:14px 0 6px}
dialog{width:min(460px,94vw);border:none;border-radius:18px;background:var(--card);color:var(--ink);padding:25px}
dialog::backdrop{background:#051c1766;backdrop-filter:blur(3px)}
dialog p{margin:12px 0;overflow-wrap:anywhere}
dialog .actions{justify-content:end;margin-bottom:0}
.error{color:#d54838}
#toast{position:fixed;bottom:26px;left:50%;transform:translateX(-50%);background:#222d27;color:white;padding:13px 22px;border-radius:12px;z-index:5;width:max-content;max-width:92%}
#menu,#shade{display:none}
@media(max-width:1040px){
aside{display:none}aside.open{display:flex}aside.open+#shade{display:block;position:fixed;inset:0;background:#0006;z-index:2}main{margin:0}#menu{display:flex}}
@media(max-width:720px){
main{padding:16px 14px 35px}header{margin-bottom:16px}h1{font-size:21px}.row,.between,header{gap:8px}
.demo{font-size:11px;padding:5px 8px}.icon{padding:8px}.hero{padding:22px}.hero h2{font-size:25px}.hero>svg{opacity:.38;width:80%}
.grid{grid-template-columns:1fr;gap:8px;margin:12px 0}.grid button{display:grid;grid-template-columns:1fr auto;align-items:center;padding:12px 14px;gap:0 5px}.grid .between{display:contents}.grid .tile{grid-row:1/3;grid-column:2}.grid .between>svg{display:none}.grid strong{margin:0;font-size:16px}.panel{padding:16px 14px}h2{font-size:17px}.wide{display:none}.line{font-size:14px}.actions{gap:6px}.actions button{padding:9px}.line select{max-width:49%}}
@media(max-width:420px){.demo{font-size:0;gap:0}.demo:after{content:"Демо";font-size:11px}}
[hidden]{display:none!important}
input{margin-top:14px}.hero h2,.line{overflow-wrap:anywhere}
#details b{text-align:right}#details button,#more{margin-top:16px}
#time{margin-top:6px;font-size:13px}
@media(max-width:600px){#export{padding:8px;font-size:12px}.count{white-space:nowrap}#domains h2{font-size:15px}#domains>.between{flex-wrap:wrap}.hero>svg{opacity:.16}}
#editor{margin-top:16px;padding:14px;background:var(--bg);border-radius:12px}
#names{min-height:74px}#notice{margin-top:10px}button:disabled{opacity:.5;cursor:default}
#list .row{flex-shrink:0}#list .text{padding:6px}
@media(max-width:600px){#list small{display:none}#editor .actions{align-items:stretch;flex-direction:column}}
#review{max-height:42vh;overflow:auto;white-space:pre-wrap;overflow-wrap:anywhere;background:var(--bg);padding:14px;border-radius:10px}
#refresh{font-size:13px;padding:8px 11px}
#toast{max-width:92vw}
@media(max-width:480px){header{flex-wrap:wrap}#refresh{padding:7px}}
</style>
HTML
printf '<div hidden id="snapshot" data-panel="%s" data-token="%s" data-base="%s" data-title="%s" data-iface="%s" data-state="%s" data-ads="%s" data-version="%s" data-time="%s" data-memory="%s" data-services="%s%s%s">%s</div>\n' "$panel" "$token" "$base" "$vpntitle" "$cli" "$vpnstate" "$ads" "$version" "$stamp" "$memory" "$(process dnsmasq)" "$(process dnscrypt-proxy)" "$(process ss-redir)" "$data"
cat <<'HTML'
<aside><div class="brand"><svg viewBox="0 0 36 36"><rect width="36" height="36" rx="10" fill="#c0f678"/><path d="M9 8h5v20H9zm6 10L22 8h6l-7 10 7 10h-6z" fill="#13211e"/></svg>KVAS <small>WebUI</small></div><nav></nav><footer>WebUI 0.2.3<br>Только чтение</footer></aside>
<div id="shade"></div>
<main><article><header><div class="row"><button id="menu" aria-label="Меню"></button><h1>Обзор</h1></div><div class="row"><span class="badge">Снимок</span><button id="theme" aria-label="Сменить тему"></button></div></header>
<div id="overview"><section class="hero"><div class="row" id="version"></div><h2 id="vpnName"></h2><p id="vpnStatus"></p><p id="time"></p><button class="primary" id="openList">Открыть список</button></section>
<div class="grid"></div></div>
<section class="panel" id="domains"><div class="between"><div class="row"><h2>Список КВАС</h2><span class="count"></span></div><button id="export">Экспорт TXT</button></div>
<div id="editor" hidden>
<label for="names">Домены, маски или ссылки — по одному в строке</label>
<textarea id="names" placeholder="example.org&#10;*.example.org" maxlength="32000"></textarea>
<div id="changes"></div><div class="actions"><button id="add">Добавить в план</button><button class="primary" disabled id="send">Передать план в SSH</button></div>
<p id="notice" role="status">Изменения применяются только после подтверждения в SSH. Новый план заменяет предыдущий.</p></div>
<input type="search" placeholder="Найти домен, маску или IP" aria-label="Поиск">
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
const pages=['Обзор','Домены','VPN','Блокировка рекламы','DNS','Диагностика','Настройки'];
const keys=['home','globe','vpn','shield','dns','pulse','settings'];
function waves(){
 let paths='';
 for(let i=0;i<38;i++){
 const y=104+i*4;
 paths+='<path d="M0 '+y+' C150 '+(y+120)+' 240 '+(y-171+i*3)+' 408 '+(y-54+i*2)+' S594 '+(y-105)+' 750 '+(y-145)+'" opacity="'+(.82-i*.016)+'"/>';
 }
 return '<svg viewBox="0 0 700 230" preserveAspectRatio="none" fill="none" stroke="url(#wave)" stroke-width="1.15"><defs><linearGradient id="wave"><stop stop-color="#aaf470" stop-opacity="0"/><stop offset=".6" stop-color="#b4fa83"/><stop offset="1" stop-color="#72dfaf"/></linearGradient></defs>'+paths+'</svg>';
}
$('.hero').insertAdjacentHTML('afterbegin',waves());
const el=$('#snapshot'), info=el.dataset;
function decode(hex){
 const bytes=new Uint8Array(hex.length/2);
 for(let i=0;i<bytes.length;i++)bytes[i]=parseInt(hex.slice(2*i,2*i+2),16);
 return new TextDecoder().decode(bytes);
}
$('#version').textContent='KVAS · '+(decode(info.version)||'версия неизвестна');
$('#time').textContent=new Date(info.time).toLocaleString('ru-RU')+' · время браузера';
const mem=info.memory.split('/').map(v=>Math.round(Number(v)/1024));
function theme(dark){
 document.body.classList.toggle('dark',dark);
 $('#theme').innerHTML=icon(dark?'sun':'moon');
}
theme(matchMedia('(prefers-color-scheme:dark)').matches);
$('#theme').onclick=()=>theme(!document.body.classList.contains('dark'));
const vpn=decode(info.title)||info.iface||'Нет данных';
const status=({up:'Подключено',down:'Отключено',process:'Процесс запущен'})[info.state]||'Статус неизвестен';
const processState=i=>({'1':'Запущен','0':'Не найден'})[info.services[i]]||'Нет данных';
const ad=({on:'Включена',off:'Выключена',missing:'Нет файла правил'})[info.ads]||'Нет данных';
$('#vpnName').textContent=vpn;
$('#vpnStatus').textContent=[info.iface,status].filter(Boolean).join(' · ');
const ram=mem.length===2?mem[0]+' из '+mem[1]+' МиБ':'Нет данных';
const details={
 2:[['Соединение',vpn],['Интерфейс',info.iface||'Нет данных'],['Состояние',status],...(info.iface==='shadowsocks'?[['ss-redir',processState(2)]]:[])],
 3:[['Список рекламы в dnsmasq',ad],['Процесс dnsmasq',processState(0)]],
 4:[['dnscrypt-proxy',processState(1)],['dnsmasq',processState(0)]],
 5:[['Доступно памяти',ram],['Версия',decode(info.version)||'Нет данных'],['Снимок',$('#time').textContent]],
 6:[['Режим','Только чтение']]
};
const items=[[2,'Интерфейс VPN',status],[4,'DNSCrypt Proxy',processState(1)],[3,'Блокировка рекламы',ad]];
for(const [i,title,value] of items){
 const button=document.createElement('button');
 button.innerHTML='<span class="between"><span class="tile">'+icon(keys[i])+'</span>'+icon('arrow')+'</span><strong></strong><span class="muted"></span>';
 button.querySelector('strong').textContent=value;
 button.querySelector('.muted').textContent=title;
 button.onclick=()=>go(i);
 $('.grid').append(button);
}
function menu(open){$('aside').classList.toggle('open',open)}
$('#menu').innerHTML=icon('menu');
$('#menu').onclick=()=>menu(true);$('#shade').onclick=()=>menu(false);
document.addEventListener('keydown',e=>{if(e.key==='Escape')menu(false)});
pages.forEach((name,i)=>{
 const button=document.createElement('button');
 button.innerHTML=icon(keys[i]);button.append(name);button.onclick=()=>go(i);
 if(i===5)$('nav').append(document.createElement('hr'));
 $('nav').append(button);
});
const live=info.panel==='1' && !!info.token && location.protocol==='https:';
function go(i){
 $('#recovery').hidden=!live||i!==6;
 menu(false);
 document.querySelectorAll('nav button').forEach((b,j)=>b.classList.toggle('active',i===j));
 $('h1').textContent=pages[i];
 $('#overview').hidden=i!==0; $('#domains').hidden=i>1;
 const box=$('#details');box.hidden=i<2;box.replaceChildren();
 for(const [key,value] of details[i]||[]){
  const row=document.createElement('div'),label=document.createElement('span'),b=document.createElement('b');
  row.className='line between';label.textContent=key;b.textContent=value;
  row.append(label,b);box.append(row);
 }
 if(i===6){
  const button=document.createElement('button');button.textContent='Сменить тему';
  button.onclick=$('#theme').onclick;box.append(button);
 }
 scrollTo(0,0);
}
$('#openList').onclick=()=>{go(1);$('input').focus()};
$('#export').onclick=()=>{
 const link=document.createElement('a');
 link.href=URL.createObjectURL(new Blob([entries.join('\n')+'\n'],{type:'text/plain'}));
 link.download='kvas-hosts.txt';link.click();setTimeout(()=>URL.revokeObjectURL(link.href),1000);
};
go(0);
const entries=decode(el.textContent).split(/\r?\n/).map(s=>s.split('#')[0].trim()).filter(Boolean);
el.remove();$('#export').disabled=!entries.length;
const delta=new Map();
const editor=!!info.token && location.protocol==='https:';
function domain(raw){
 let s=raw.trim().toLowerCase(),mask=s.startsWith('*.');
 if(mask)s=s.slice(2);
 if(!s||/[\s@\\]/.test(s)||(!/^https?:\/\//.test(s)&&s.includes('://')))throw Error();
 const host=new URL(/^https?:\/\//.test(s)?s:'https://'+s).hostname.replace(/\.$/,'');
 if(!valid(host))throw Error();
 return (mask?'*.':'')+host;
}
function valid(s){
 const h=s.replace(/^\*\./,'');
 return h.length<=253 && h.includes('.') && /[a-z]/i.test(h.split('.').pop()) &&
   h.split('.').every(v=>/^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$/i.test(v));
}
function plan(){
 $('#changes').replaceChildren();
 for(const [name,op] of delta){
  const item=document.createElement('div'),cancel=document.createElement('button');
  item.className='line between';item.textContent=op+' '+name;
  cancel.textContent='Отменить';cancel.onclick=()=>{delta.delete(name);plan()};
  item.append(cancel);$('#changes').append(item);
 }
 $('#send').disabled=!delta.size;
 $('#notice').textContent=live?(delta.size?'Проверь план перед применением.':'До 50 правок за раз.'):delta.size?'Проверь изменения. До подтверждения в SSH маршруты останутся прежними.':'До 50 правок за раз. Изменения применяются только после подтверждения в SSH.';
 draw();
}
if(editor){
 $('#editor').hidden=false;
 $('footer').textContent='WebUI 0.2.3 · Правки через SSH';
 details[6][0][1]='Подтверждение в SSH';
 $('#add').onclick=()=>{
  const raw=$('#names').value.split(/\r?\n/).filter(s=>s.trim());
  try{
   const existing=new Set(entries.map(s=>s.toLowerCase()));
   const names=[...new Set(raw.map(domain))].filter(s=>!existing.has(s)&&!delta.has(s));
   if(!names.length){$('#notice').textContent='Нет новых адресов.';return}
   if(names.length+delta.size>50){$('#notice').textContent='Лимит — 50 изменений.';return}
   for(const h of names)delta.set(h,'+');
   $('#names').value='';plan();
  }catch{$('#notice').textContent='Проверь адреса. Весь ввод оставлен без изменений.'}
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
    if(delta.size>=50){$('#notice').textContent='Лимит — 50 изменений.';return}
    delta.set(value,'-');plan();$('#editor').scrollIntoView({block:'center'});
   };
   tools.append(remove);
  }
  row.append(name,tools);list.append(row);
 }
 if(!matches.length)list.textContent=entries.length?'Совпадений нет':'Список пуст';
 $('#more').hidden=matches.length<=limit;
}
function search(){
 const q=$('input').value.trim().toLowerCase();
 matches=entries.filter(s=>s.toLowerCase().includes(q));limit=40;draw();
}
$('input').oninput=search;$('#more').onclick=()=>{limit+=40;draw()};search();
if(live){
 $('footer').textContent='WebUI 0.3.0 · Локальная панель';
 details[6][0][1]='Правки в браузере';
 details[6].push(['Восстановление','Одна предыдущая версия списка']);
 $('#hint').textContent='Данные обновляются по кнопке. Состояние интерфейса не гарантирует прохождение трафика.';
 $('#send').textContent='Проверить и применить';
 $('#notice').textContent='До 50 правок за раз. Перед записью ты увидишь весь план.';
 const dialog=$('#confirm'),accept=$('#accept'),cancel=$('#cancel'),title=$('#caption'),message=$('#message'),review=$('#review');
 const refresh=document.createElement('button');
 refresh.textContent='Обновить';refresh.id='refresh';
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
  try{r=await fetch('/api',{method:'POST',cache:'no-store',headers:{'Content-Type':'text/plain','X-Kvas-Token':info.token},body,signal:ctrl.signal})}finally{clearTimeout(timer)}
  if(r.status===409)throw Error('Другая операция уже выполняется. Обнови снимок чуть позже.');
  if(r.status===403)throw Error('Сеанс изменился. Перезагрузи страницу.');
  if(!r.ok)throw Error('Запрос отклонён. Проверь состояние панели.');
  return (await r.text()).trim();
 }
 async function run(action,data){
  if(busy)return;
  busy=true;accept.hidden=cancel.hidden=true;
  show(action==='refresh'?'Обновляем снимок':'Применяем изменения','Дождись ответа роутера.');
  try{
   const id=Array.from(crypto.getRandomValues(new Uint8Array(16)),x=>x.toString(16).padStart(2,'0')).join('');
   if(await call(id+' '+action+'\n'+data)!==id)throw Error();
   for(let i=0;i<32;i++){
    await new Promise(resolve=>setTimeout(resolve,i<3?450:2000));
    const [current,status]= (await call('status')).split(' ');
    if(current!==id)continue;
    if(status==='ok'||status==='saved'){
     try{sessionStorage.setItem('kvas-feedback',action)}catch{}
     location.reload();return;
    }
    const errors={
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
  if(update&&!delta.size&&!$('#names').value.trim())return run(action,'');
  cancel.hidden=accept.hidden=false;cancel.textContent='Отменить';
  accept.textContent=restore?'Восстановить':update?'Обновить':'Применить';
  show(restore?'Вернуть предыдущий список?':update?'Сбросить черновик?':'Применить план?',
    update?'При обновлении несохранённые правки исчезнут.':
    (restore?'Текущий список заменится предыдущей версией. ':'Перед записью панель сохранит копию списка. ')+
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
   if(result==='apply')go(1);
   $('#toast').textContent=({apply:'Список обновлён. Проверь VPN и DNS.',refresh:'Снимок обновлён',restore:'Предыдущий список восстановлен'})[result];
   $('#toast').hidden=false;setTimeout(()=>$('#toast').hidden=true,5000);
  }
 }catch{}
}
</script></html>
HTML
