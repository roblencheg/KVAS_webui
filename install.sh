#!/bin/sh
# KVAS WebUI 0.6.0 preview. Run from an interactive Entware shell.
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
base=https://raw.githubusercontent.com/roblencheg/KVAS_webui/c276f41a5321dfc4516a11aa1c340f793e87ccfa/scripts
cat > hashes <<'SUM'
3e9f59a088d03a9cc534faaa6e1a2b013c4fb3e38f4aa0a581e9656b6365fb46  edit.sh
30f2255c3c49719e4c9e583f9e9022dc2b1c29573030dc86e8ead8bd599849bc  trial.sh
fa3156f77f3aa80ce54f7510f81e70024a2a655429d623bf1f41dbeb71ec4769  snapshot.sh
8d15cf4a6bf09f0eb05130a0755f20c4c8c4e6ab7c9c11c997bbd32f8db4a7ec  worker.sh
e22fc2e77ecce35a2cc87c1c4caf2c241c1e026145d0fe8d9ff9673707ce540a  api.lua
ced964d3df0e94470c1ca221c0b31d8d8b58e479b32182a3e01858dfeb09c6ae  service.sh
81317b19fe513ba27587724e50b4b5bbca054d195da36548d721ebc8c38b3704  menu.sh
32d75e5eeae4266a68e1ceb55eee97a825e3abf4b2ee0caf100502f0a0442a58  login.html
SUM
while read -r digest file; do
    curl -q -fsSL --proto '=https' --proto-redir '=https' --connect-timeout 12 --max-time 60 "$base/$file" -o "$file"
done < hashes
sha256sum -c hashes
sh "$dir/service.sh" "${1:-install}" "${2:-192.168.1.1}"
