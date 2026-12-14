#!/bin/sh
# KVAS WebUI 0.4.0 preview. Run from an interactive Entware shell.
set -eu
umask 077
PATH=/opt/bin:/opt/sbin:/usr/bin:/usr/sbin:/bin:/sbin
export PATH
case "${1:-install}" in install|update) ;; *) echo 'Use install or update' >&2; exit 1;; esac
[ -t 0 ] || { echo 'Use an interactive SSH session' >&2; exit 1; }
dir=$(mktemp -d /tmp/kvas-installer.XXXXXX)
trap 'rm -rf "$dir"' EXIT
trap 'exit 1' HUP INT TERM
cd "$dir"
base=https://raw.githubusercontent.com/roblencheg/KVAS_webui/644614bb74c42187dee4836ae7c7f59ca4fe04ec/scripts
cat > hashes <<'SUM'
3e9f59a088d03a9cc534faaa6e1a2b013c4fb3e38f4aa0a581e9656b6365fb46  edit.sh
30f2255c3c49719e4c9e583f9e9022dc2b1c29573030dc86e8ead8bd599849bc  trial.sh
18d634b1419a588eb8606d004fa21190313fcde69b3d0435daed562619c0d57b  snapshot.sh
f3ce196333c5581d67deea0f02bc048e3f81baf8e3b71dbb0ee094c24ccd7d5c  worker.sh
fa95d9fbc7ded36e7760a3a811ac7e4b6fa6b75bb5eacc32c2def5138a3209c7  api.lua
44a05ea901dbe8394fcb0d4b48ed811733d1d95ad5f79ff3720826d2162ae02f  service.sh
SUM
while read -r digest file; do
    curl -q -fsSL --proto '=https' --proto-redir '=https' --connect-timeout 12 --max-time 60 "$base/$file" -o "$file"
done < hashes
sha256sum -c hashes
sh "$dir/service.sh" "${1:-install}" "${2:-192.168.1.1}"
