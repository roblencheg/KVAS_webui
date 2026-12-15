#!/bin/sh
# Optional local-only trial for Giga KN-1011, KeeneticOS 5.2.0.
set -eu
PATH=/opt/bin:/opt/sbin:/usr/bin:/usr/sbin:/bin:/sbin
export PATH
umask 077
web=/usr/share/htdocs_
page=$web/index.html
icons=$web/assets/images/favicon
info=/proc/self/mountinfo
lock=/tmp/kvas-menu-trial
fail(){ echo "ERROR: $*" >&2; exit 1; }
[ "$(id -u)" = 0 ] || fail 'Run in Entware as root'
[ "$(cat /opt/etc/kvas-webui/state/ip)" = 192.168.1.1 ] || fail 'Expected LAN address 192.168.1.1'
/opt/etc/init.d/S99kvaswebui status >/dev/null || fail 'KVAS WebUI stopped'
[ -r "$info" ] && awk '$5=="/tmp" && / - tmpfs / && $4=="/"{ok=1} END{exit !ok}' "$info" || fail 'Expected /tmp tmpfs'
[ -f "$page" ] && [ ! -L "$page" ] && [ -d "$icons" ] && [ ! -L "$icons" ] || fail 'Unexpected web root'
[ "$(wc -c < "$page" | awk '{print $1}')" = 4756 ] && grep -Fq 'main-738F99F.js' "$page" && grep -Fq '</body>' "$page" || fail 'Unexpected UI build'
awk -v w="$web" '$5==w || index($5,w"/")==1{bad=1} END{exit bad}' "$info" || fail 'Another overlay exists'
mkdir "$lock" || fail 'Trial directory already exists'
# Only remove bind mounts with the expected tmpfs device, root and target.
owner(){
    awk -v src="/kvas-menu-trial/$1" -v dst="$2" '
    $5=="/tmp"{dev=$3}
    $5==dst{n++; d=$3; r=$4}
    END{print n==0?"free":(n==1 && d==dev && r==src?"ours":"unknown")}' "$info"
}
rollback(){
    trap - EXIT
    trap '' HUP INT TERM PIPE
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
    rm -rf "$lock"
    echo 'ROLLBACK OK: both trial mounts absent. Reload Keenetic.'
}
trap rollback EXIT
trap '' HUP
trap 'exit 1' INT TERM PIPE
mkdir "$lock/icons"
for file in "$icons"/* "$icons"/.[!.]* "$icons"/..?*; do
    [ ! -L "$file" ] || fail 'Unexpected symbolic link'
    [ -e "$file" ] || continue
    [ -f "$file" ] || fail 'Unexpected favicon subdirectory'
    cp "$file" "$lock/icons/"
done
[ -f "$lock/icons/favicon.ico" ] || fail 'Missing favicon'
cat > "$lock/icons/kvas-trial.js" <<'JS'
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
  link.textContent = 'КВАС ↗';
  link.title = 'Открыть KVAS WebUI в новой вкладке';
  link.onmouseenter = () => link.style.background = '#009bd526';
  link.onmouseleave = () => link.style.background = '';
  let queued = false;
  function place() {
    queued = false;
    if (link.isConnected || root.querySelector('input[type=password]')) return;
    const walker = document.createTreeWalker(root,NodeFilter.SHOW_TEXT);
    let node;
    while ((node = walker.nextNode())) {
      if (!/^(Межсетевой экран|Firewall|Интернет-фильтры|Internet filters)$/i.test(node.data.trim())) continue;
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
    if (!queued && !link.isConnected) { queued=true; requestAnimationFrame(place); }
  }
  const observer = new MutationObserver(records => {
    if (!link.isConnected && records.some(r => r.removedNodes.length || Array.from(r.addedNodes).some(n => n.nodeType===1))) schedule();
  });
  observer.observe(root,{childList:true,subtree:true});
  window.addEventListener('resize',schedule);
  root.addEventListener('transitionend',schedule);
  place();
  setTimeout(() => {
    observer.disconnect();
    window.removeEventListener('resize',schedule);
    root.removeEventListener('transitionend',schedule);
    link.remove();
  },120000);
})();
JS
sed 's|</body>|<script defer src="/assets/images/favicon/kvas-trial.js"></script></body>|' "$page" > "$lock/index.html"
grep -Fq 'kvas-trial.js' "$lock/index.html" || fail 'Missing link'
chmod 711 "$lock"
chmod 755 "$lock/icons"
chmod 644 "$lock/index.html" "$lock/icons/"*
mount -o bind "$lock/icons" "$icons"
[ "$(owner icons "$icons")" = ours ] && [ -r "$icons/kvas-trial.js" ] || fail 'Asset mount check failed'
mount -o bind "$lock/index.html" "$page"
[ "$(owner index.html "$page")" = ours ] && grep -Fq kvas-trial.js "$page" || fail 'Page mount check failed'
echo 'ACTIVE 120s: Ctrl+F5 in Keenetic, see Network rules. Ctrl+C to finish early.'
sleep 120 &
wait "$!"
