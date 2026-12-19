#!/bin/sh
# Optional local menu for Giga KN-1011, KeeneticOS 5.2.x.
set -eu
PATH=/opt/bin:/opt/sbin:/usr/bin:/usr/sbin:/bin:/sbin
export PATH
umask 077
web=/usr/share/htdocs_
page=$web/index.html
icons=$web/assets/images/favicon
info=/proc/self/mountinfo
lock=/tmp/kvas-menu
fail(){ echo "ERROR: $*" >&2; exit 1; }
[ "$(id -u)" = 0 ] || fail 'Run in Entware as root'
pref=/opt/etc/kvas-webui/state/menu.sha256
action=${1:-status}
# Only remove bind mounts with the expected tmpfs device, root and target.
owner(){
    awk -v src="/kvas-menu/$1" -v dst="$2" '
    $5=="/tmp"{dev=$3}
    $5==dst{n++; d=$3; r=$4}
    END{print n==0?"free":(n==1 && d==dev && r==src?"ours":"unknown")}' "$info"
}
detach(){
    [ -e "$lock" ] || return 0
    [ -d "$lock" ] && [ ! -L "$lock" ] && ls -ldn "$lock" | awk '$3=="0" && ($1=="drwx--x--x" || $1=="drwx------"){ok=1} END{exit !ok}' || fail 'Unsafe menu directory'
    [ -f "$lock/.kvas-webui-menu" ] || fail 'Unrecognized directory, leaving intact'
    for item in index.html icons; do
        target=$page
        [ "$item" = index.html ] || target=$icons
        case "$(owner "$item" "$target")" in
            free) continue ;;
            ours) umount "$target" || { sleep 1; umount "$target" || fail "Rollback failed: $target"; } ;;
            *) fail "Unexpected mount at $target. Check mountinfo" ;;
        esac
        [ "$(owner "$item" "$target")" = free ] || fail "Check $target"
    done
    [ "$(owner index.html "$page")" = free ] && [ "$(owner icons "$icons")" = free ] || fail 'Unexpected mount, check mountinfo'
    rm -rf "$lock"
}
case "$action" in
    status)
        enabled=no
        [ ! -f "$pref" ] || enabled=yes
        echo "Menu enabled=$enabled index=$(owner index.html "$page") assets=$(owner icons "$icons")"
        exit ;;
    enable|disable|start|stop) ;;
    *) fail 'Use kvas-webui menu enable|disable|status' ;;
esac
guard=/tmp/kvas-menu-operation
mkdir "$guard" || fail 'Menu operation already in progress'
building=no
cleanup(){
    trap - EXIT
    trap '' HUP INT TERM PIPE
    if [ "$building" = yes ]; then
        (detach) || { rmdir "$guard"; exit 1; }
    fi
    rmdir "$guard"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM PIPE
case "$action" in
    disable) rm -f "$pref"; detach; echo 'Menu disabled. Reload Keenetic.'; exit ;;
    stop) detach; exit ;;
    start) [ -f "$pref" ] || exit 0 ;;
esac
if [ -f "$pref" ] && [ "$(owner index.html "$page")" = ours ] && [ "$(owner icons "$icons")" = ours ]; then
    echo 'Menu already active'
    exit 0
fi
detach
[ "$(cat /opt/etc/kvas-webui/state/ip)" = 192.168.1.1 ] || fail 'Expected LAN address 192.168.1.1'
sh /opt/etc/kvas-webui/current/service.sh status >/dev/null || fail 'KVAS WebUI stopped'
[ -r "$info" ] && awk '$5=="/tmp" && / - tmpfs / && $4=="/"{ok=1} END{exit !ok}' "$info" || fail 'Expected /tmp tmpfs'
[ -f "$page" ] && [ ! -L "$page" ] && [ -d "$icons" ] && [ ! -L "$icons" ] || fail 'Unexpected web root'
awk -v w="$web" '$5==w || index($5,w"/")==1{bad=1} END{exit bad}' "$info" || fail 'Another overlay exists'
digest=$(sha256sum "$page" | awk '{print $1}')
[ "${#digest}" = 64 ] || fail 'Cannot hash original page'
# Trust exact stock pages. A new asset ID is compatible only if restoring
# the four asset references reproduces the known page byte for byte.
old_ui=1b281443e47f5fdb07c18903433472e8d5c1dab8e9e94b34f1b04f795b7906a8
new_ui=cbf3d7fba1a30522462d25a56b044a5c601c212b187851f219a74e72139e173b
case "$digest" in
    "$old_ui"|"$new_ui") ;;
    *)
        [ "$(wc -c < "$page" | awk '{print $1}')" = 4756 ] || fail 'Unexpected UI size'
        id=$(sed -n 's/.*src="main-\([A-F0-9]*\)\.js".*/\1/p' "$page")
        [ "${#id}" = 7 ] && grep -Fq "polyfills-$id.js" "$page" &&
            grep -Fq "styles-$id.css" "$page" || fail 'Unexpected UI assets'
        normalized=$(sed "s/main-$id[.]js/main-266A497.js/g;s/polyfills-$id[.]js/polyfills-266A497.js/g;s/styles-$id[.]css/styles-266A497.css/g" "$page" | sha256sum | awk '{print $1}')
        [ "$normalized" = "$new_ui" ] || fail 'Unexpected UI build. Menu skipped' ;;
esac
if [ "$action" = start ]; then
    saved=$(cat "$pref")
    case "$saved:$digest" in
        "$old_ui:$new_ui"|"$new_ui:$old_ui") ;; # verified stock upgrade or rollback
        *) [ "$saved" = "$digest" ] || fail 'Keenetic UI changed. Check build before running kvas-webui menu enable' ;;
    esac
fi
mkdir "$lock"
: > "$lock/.kvas-webui-menu"
building=yes
mkdir "$lock/icons"
for file in "$icons"/* "$icons"/.[!.]* "$icons"/..?*; do
    [ ! -L "$file" ] || fail 'Unexpected symbolic link'
    [ -e "$file" ] || continue
    [ -f "$file" ] || fail 'Unexpected favicon subdirectory'
    cp "$file" "$lock/icons/"
done
[ -f "$lock/icons/favicon.ico" ] || fail 'Missing favicon'
cat > "$lock/icons/kvas-menu-050.js" <<'JS'
(() => {
  'use strict';
  if (self !== top || location.port || !['192.168.1.1','my.keenetic.net'].includes(location.hostname)) return;
  const root = document.querySelector('ndw-root');
  if (!root || document.getElementById('kvas-menu-link')) return;
  const link = document.createElement('a');
  link.id = 'kvas-menu-link';
  link.href = 'https://192.168.1.1:8787/';
  link.target = '_blank';
  link.rel = 'noopener noreferrer';
  link.textContent = 'КВАС';
  link.title = 'Открыть KVAS WebUI в новой вкладке';
  link.onmouseenter = () => link.style.background = '#009bd526';
  link.onmouseleave = () => link.style.background = '';
  let queued = false, nextScan = 0;
  const style = document.createElement('style');
  style.textContent = '#kvas-menu-link:focus-visible{outline:2px solid #009bd5;outline-offset:-2px}';
  document.head.append(style);
  function place() {
    queued = false;
    nextScan = performance.now() + 750;
    if (link.isConnected || root.querySelector('input[type=password]')) return;
    const walker = document.createTreeWalker(root,NodeFilter.SHOW_TEXT);
    let node;
    while ((node = walker.nextNode())) {
      if (!/^(Маршрутизация|Routing)$/i.test(node.data.trim())) continue;
      const label = node.parentElement;
      let row = label, best;
      while (row && row !== root && !row.matches("nav,aside,ul,ol,[role=menu]")) {
        const r = row.getBoundingClientRect();
        if (r.height > 76 || r.width > 460) break;
        if (r.height >= 28 && r.width >= 150 && r.left >= -2 && r.left < 85) best = row;
        row = row.parentElement;
      }
      if (!best || best.closest('form') || best.parentElement.closest('a,button')) continue;
      const rect = best.getBoundingClientRect(), css = getComputedStyle(label);
      const range = document.createRange();
      range.selectNodeContents(node);
      const offset = Math.round(range.getBoundingClientRect().left - rect.left);
      link.style.cssText = 'display:flex;align-items:center;box-sizing:border-box;width:100%;text-decoration:none;cursor:pointer';
      Object.assign(link.style,{height:rect.height+'px',paddingLeft:(offset>0 && offset<95?offset:26)+'px',
        color:css.color,fontFamily:css.fontFamily,fontSize:css.fontSize,fontWeight:css.fontWeight});
      best.after(link);
      break;
    }
  }
  function schedule(){
    if (queued || link.isConnected) return;
    queued = true;
    setTimeout(() => requestAnimationFrame(place), Math.max(0,nextScan-performance.now()));
  }
  const observer = new MutationObserver(records => {
    if (!link.isConnected && records.some(r => r.removedNodes.length || Array.from(r.addedNodes).some(n => n.nodeType===1))) schedule();
  });
  observer.observe(root,{childList:true,subtree:true});
  window.addEventListener('resize',schedule);
  root.addEventListener('transitionend',schedule);
  place();
})();
JS
endpoint=/opt/etc/kvas-webui/state/keendns
if [ -s "$endpoint" ]; then
    read -r mode host < "$endpoint"
    case "$host" in ''|*[!a-z0-9.-]*) fail 'Invalid menu host';; esac
    sed "s|https://192.168.1.1:8787/|https://$host/kvas/|" "$lock/icons/kvas-menu-050.js" > "$lock/link"
    mv "$lock/link" "$lock/icons/kvas-menu-050.js"
fi
sed 's|</body>|<script defer src="/assets/images/favicon/kvas-menu-050.js"></script></body>|' "$page" > "$lock/index.html"
grep -Fq 'kvas-menu-050.js' "$lock/index.html" || fail 'Missing link'
chmod 711 "$lock"
chmod 755 "$lock/icons"
chmod 644 "$lock/index.html" "$lock/icons/"*
mount -o bind "$lock/icons" "$icons"
[ "$(owner icons "$icons")" = ours ] && [ -r "$icons/kvas-menu-050.js" ] || fail 'Asset mount check failed'
mount -o bind "$lock/index.html" "$page"
[ "$(owner index.html "$page")" = ours ] && grep -Fq kvas-menu-050.js "$page" || fail 'Page mount check failed'
if [ "$action" = enable ] || [ "$saved" != "$digest" ]; then
    echo "$digest" > "$pref.new"
    mv "$pref.new" "$pref"
fi
building=no
echo 'Menu active. Reload Keenetic (Ctrl+F5).'
