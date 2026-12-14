#!/bin/sh
# KVAS WebUI 0.3.0 preview. Run from an interactive Entware shell.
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
base=https://raw.githubusercontent.com/roblencheg/KVAS_webui/57c54aae5ac5703589eedffa62af977d163389b4/scripts
cat > hashes <<'SUM'
3e9f59a088d03a9cc534faaa6e1a2b013c4fb3e38f4aa0a581e9656b6365fb46  edit.sh
bb1a720949b7d1661289f084a1aa82026836bd0d65cb6d3ad3639ba036270d4b  trial.sh
b30c6c4be4a2636ac859c0d9dba9d1fe1da1e56a44f9a2489ab12c9114b46fef  snapshot.sh
328cef639c444a9b5ed0aca64a4a163748ecaeffc36cb7a9f3d7722a8eb58e63  worker.sh
fa95d9fbc7ded36e7760a3a811ac7e4b6fa6b75bb5eacc32c2def5138a3209c7  api.lua
36ac63ee696137d59b1bff002f846ff590b166c54a9141d63849f71055b92164  service.sh
SUM
while read -r digest file; do
    curl -q -fsSL --proto '=https' --proto-redir '=https' --connect-timeout 12 --max-time 60 "$base/$file" -o "$file"
done < hashes
sha256sum -c hashes
sh "$dir/service.sh" "${1:-install}" "${2:-192.168.1.1}"
