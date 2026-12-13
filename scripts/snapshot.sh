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
data=$(head -c 262145 "$file" | hex) || fail "Cannot encode hosts.list"
[ "${#data}" -eq "$((bytes * 2))" ] || fail 'List changed or unable to encode it. Retry.'
memory=$(awk '/^MemTotal:/ {t=$2} /^MemAvailable:/ {a=$2} END {if(t && a!="") printf "%d/%d",a,t}' /proc/meminfo)
version=$(awk '/^Version: /{print $2;exit}' /opt/lib/opkg/info/kvas.control 2>/dev/null | hex)
case "$data$version" in *[!0-9a-fA-F]*) fail 'Unexpected encoder output';; esac
stamp=$(date -u '+%Y-%m-%dT%H:%M:%SZ')
process(){
    if ! command -v pidof >/dev/null; then printf '?'
    elif pidof "$1" >/dev/null 2>&1; then printf 1
    else printf 0; fi
}
cat <<'HTML'
<!doctype html>
<html lang="ru"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; base-uri 'none'; form-action 'none'">
<title>KVAS WebUI · Снимок</title>
<style>
*{box-sizing:border-box}
:root{--bg:#f4f6f4;--card:white;--ink:#19241f;--soft:#64716b;--line:#e3e8e5;--accent:#c0f678;--ok:#14784e;--mint:#e6f7ed;--nav:#13211e}
.dark{--bg:#101715;--card:#1c2623;--ink:#eff6f1;--soft:#a1b3ac;--line:#32413b;--mint:#223f30;--ok:#91ecac;color-scheme:dark}
body{margin:0;background:var(--bg);color:var(--ink);font:15px/1.45 -apple-system,BlinkMacSystemFont,"Segoe UI",Arial,sans-serif}
button,input{font:inherit;color:inherit;border:1px solid var(--line);background:var(--card);border-radius:10px;padding:10px 14px;min-width:0}
button{cursor:pointer;display:inline-flex;align-items:center;justify-content:center;gap:8px;font-size:14px;font-weight:550;transition:.15s}
button:hover,.btn:hover{filter:brightness(.94);box-shadow:0 0 0 2px #82998d30}
svg{width:20px;height:20px;flex:none;vertical-align:middle}
.brand{display:flex;align-items:center;gap:10px;margin:0 12px 46px;color:white;font-size:24px;font-weight:750;letter-spacing:-1px}
.brand svg{width:36px;height:36px}
.brand small{font-size:11px;letter-spacing:0;color:var(--accent);margin-left:-3px}
main{margin-left:234px;padding:32px clamp(22px,4vw,74px) 60px}
header,.row,.between,.actions{display:flex;align-items:center;gap:12px}
header,.between{justify-content:space-between}
header{margin-bottom:26px}
h1,h2,h3,p{margin:0}
h1{font-size:30px;letter-spacing:-1px}
h2{font-size:20px;letter-spacing:-.5px}
p,small,.muted{color:var(--soft);font-size:14px}
.badge{border-radius:30px;display:inline-flex;gap:7px;align-items:center;font-size:12px;font-weight:600;padding:6px 11px;background:var(--mint);color:var(--ok)}
.hero{isolation:isolate;position:relative;background:linear-gradient(110deg,#15392f,#15533e);border-radius:20px;padding:28px 32px;color:white;overflow:hidden}
.hero>svg{position:absolute;inset:0 0 0 auto;width:68%;height:100%;z-index:-1}
.hero .row{color:#c1e0d5;font-size:14px;gap:9px}
.dot{width:8px;height:8px;background:var(--accent);border-radius:50%;box-shadow:0 0 0 5px #bafb7319;margin:0 5px}
.hero h2{font-size:30px;margin:9px 0 4px;letter-spacing:-1px}
.hero p{color:#c6dfd7}
.hero button{margin-top:23px}
.grid{display:grid;grid-template-columns:repeat(3,1fr);gap:16px;margin:20px 0}
.grid strong{display:block;font-size:20px;letter-spacing:-.5px;margin:14px 0 3px}
.panel{background:var(--card);border-radius:17px;border:1px solid var(--line);padding:22px 24px;margin-bottom:18px}
.panel>h2{margin-bottom:10px}
.line{padding:14px 0;border-bottom:1px solid var(--line);overflow-wrap:anywhere}
.line:last-child{border:none;padding-bottom:0}
.line b{font-weight:550;min-width:0}
.count{font-size:13px;color:var(--soft);background:var(--bg);border-radius:7px;padding:3px 8px}
input,textarea{width:100%}
textarea{resize:vertical}
label{display:block;margin:14px 0 6px}

@media(max-width:720px){
main{padding:16px 14px 35px}header{margin-bottom:16px}h1{font-size:21px}.row,.between,header{gap:8px}
.grid{grid-template-columns:1fr;gap:8px;margin:12px 0}.grid strong{margin:0;font-size:16px}.panel{padding:16px 14px}h2{font-size:17px}.wide{display:none}.line{font-size:14px}.actions{gap:6px}.actions button{padding:9px}.line select{max-width:49%}}
main{margin:auto;max-width:1200px}header{flex-wrap:wrap}.brand{color:inherit;margin:0}.brand small{color:var(--ok)}
.grid section{margin:0}.grid strong{margin-top:6px}.line{gap:10px}.line small{flex:none}
#summary{margin:14px 0}.hero p{max-width:68%}#more{margin-top:16px}input{margin:14px 0 0}
@media(max-width:720px){.grid section{display:flex;align-items:center;justify-content:space-between}.hero p{max-width:100%}.grid strong{margin:0}.hero>svg{opacity:.18}.hero h2{font-size:23px}}
</style>
HTML
printf '<div hidden id="snapshot" data-version="%s" data-time="%s" data-memory="%s" data-services="%s%s%s">%s</div>\n' "$version" "$stamp" "$memory" "$(process dnsmasq)" "$(process dnscrypt-proxy)" "$(process ss-redir)" "$data"
cat <<'HTML'
<main><header><div class="brand"><svg viewBox="0 0 36 36"><rect width="36" height="36" rx="10" fill="#c0f678"/><path d="M9 8h5v20H9zm6 10L22 8h6l-7 10 7 10h-6z" fill="#13211e"/></svg>KVAS <small>WebUI 0.1.0</small></div>
<div class="row"><span class="badge">Только чтение</span><button id="theme">Тема</button></div></header>
<section class="hero"><div class="row" id="version"></div><h2>Снимок Keenetic</h2><p id="time"></p><p id="mem"></p></section>
<div class="grid"></div><p id="summary">Показаны процессы на момент снимка. Доступность VPN и DNS не проверялась.</p>
<section class="panel"><div class="between"><h2>Список КВАС</h2><span class="count"></span></div>
<input type="search" placeholder="Найти домен, маску или IP" aria-label="Поиск">
<div id="list"></div><button id="more" hidden>Показать ещё</button></section>
<p>Чтобы обновить данные, создай новый снимок через SSH. Файл содержит адреса из hosts.list. Храни его локально.</p>
</main><script>
'use strict';
const $=s=>document.querySelector(s);
function waves(){
 let paths='';
 for(let i=0;i<38;i++){
 const y=104+i*4;
 paths+='<path d="M0 '+y+' C150 '+(y+120)+' 240 '+(y-171+i*3)+' 408 '+(y-54+i*2)+' S594 '+(y-105)+' 750 '+(y-145)+'" opacity="'+(.82-i*.016)+'"/>';
 }
 return '<svg viewBox="0 0 700 230" preserveAspectRatio="none" fill="none" stroke="url(#wave)" stroke-width="1.15"><defs><linearGradient id="wave"><stop stop-color="#aaf470" stop-opacity="0"/><stop offset=".6" stop-color="#b4fa83"/><stop offset="1" stop-color="#72dfaf"/></linearGradient></defs>'+paths+'</svg>';
}
$('.hero').insertAdjacentHTML('afterbegin',waves());
document.body.classList.toggle('dark',matchMedia('(prefers-color-scheme:dark)').matches);
$('#theme').onclick=()=>document.body.classList.toggle('dark');
const el=$('#snapshot'), info=el.dataset;
function decode(hex){
 const bytes=new Uint8Array(hex.length/2);
 for(let i=0;i<bytes.length;i++)bytes[i]=parseInt(hex.slice(2*i,2*i+2),16);
 return new TextDecoder().decode(bytes);
}
$('#version').textContent='KVAS · '+(decode(info.version)||'версия неизвестна');
$('#time').textContent=new Date(info.time).toLocaleString('ru-RU')+' · время браузера';
const mem=info.memory.split('/').map(v=>Math.round(Number(v)/1024));
$('#mem').textContent=mem.length===2?'Доступно '+mem[0]+' из '+mem[1]+' МиБ памяти':'Нет данных о памяти';
['dnsmasq','dnscrypt-proxy','ss-redir'].forEach((name,i)=>{
 const card=document.createElement('section'),label=document.createElement('p'),state=document.createElement('strong');
 card.className='panel';label.textContent=name;
 state.textContent=({'1':'Запущен','0':'Не найден'})[info.services[i]]||'Неизвестно';
 card.append(label,state);$('.grid').append(card);
});
const entries=decode(el.textContent).split(/\r?\n/).map(s=>s.split('#')[0].trim()).filter(Boolean);
el.remove();
let matches,limit;
function draw(){
 const list=$('#list');list.replaceChildren();
 $('.count').textContent=matches.length+' из '+entries.length;
 for(const value of matches.slice(0,limit)){
  const row=document.createElement('div'),name=document.createElement('b'),kind=document.createElement('small');
  row.className='line between';name.textContent=value;
  kind.textContent=value.includes('*')?'Маска':/^[\d.\/-]+$/.test(value)?'IP / сеть':/^[a-z\d.-]+$/i.test(value)?'Домен':'Запись';
  row.append(name,kind);list.append(row);
 }
 if(!matches.length)list.textContent=entries.length?'Совпадений нет':'Список пуст';
 $('#more').style.display=matches.length>limit?'inline-flex':'none';
}
function search(){
 const q=$('input').value.trim().toLowerCase();
 matches=entries.filter(s=>s.toLowerCase().includes(q));limit=40;draw();
}
$('input').oninput=search;$('#more').onclick=()=>{limit+=40;draw()};search();
</script></html>
HTML
