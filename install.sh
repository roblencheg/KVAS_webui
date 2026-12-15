#!/bin/sh
# KVAS WebUI 0.5.0 preview. Run from an interactive Entware shell.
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
base=https://raw.githubusercontent.com/roblencheg/KVAS_webui/2cd91086726e6ba2e07f6466e558a06c9a29f306/scripts
cat > hashes <<'SUM'
3e9f59a088d03a9cc534faaa6e1a2b013c4fb3e38f4aa0a581e9656b6365fb46  edit.sh
30f2255c3c49719e4c9e583f9e9022dc2b1c29573030dc86e8ead8bd599849bc  trial.sh
2e2f626bf5cc6341805b683ee5b23237392d4809f8aaee51b7c3ac418d2bab43  snapshot.sh
f3ce196333c5581d67deea0f02bc048e3f81baf8e3b71dbb0ee094c24ccd7d5c  worker.sh
fa95d9fbc7ded36e7760a3a811ac7e4b6fa6b75bb5eacc32c2def5138a3209c7  api.lua
b550b0874dde4f4f6e5501966e2e87e0b131ea6b23e4cf653193db2d16610cf0  service.sh
81317b19fe513ba27587724e50b4b5bbca054d195da36548d721ebc8c38b3704  menu.sh
SUM
while read -r digest file; do
    curl -q -fsSL --proto '=https' --proto-redir '=https' --connect-timeout 12 --max-time 60 "$base/$file" -o "$file"
done < hashes
sha256sum -c hashes
sh "$dir/service.sh" "${1:-install}" "${2:-192.168.1.1}"
