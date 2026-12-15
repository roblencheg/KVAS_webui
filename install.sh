#!/bin/sh
# KVAS WebUI 0.6.1 preview. Run from an interactive Entware shell.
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
base=https://raw.githubusercontent.com/roblencheg/KVAS_webui/d3ebddaee7da654af20e618c9c95beabae22c1ea/scripts
cat > hashes <<'SUM'
3e9f59a088d03a9cc534faaa6e1a2b013c4fb3e38f4aa0a581e9656b6365fb46  edit.sh
30f2255c3c49719e4c9e583f9e9022dc2b1c29573030dc86e8ead8bd599849bc  trial.sh
cd1e122e977e52a2c7b04ae668bc85b4ddb76be1bdc2c7eea3678a38f67d4122  snapshot.sh
8d15cf4a6bf09f0eb05130a0755f20c4c8c4e6ab7c9c11c997bbd32f8db4a7ec  worker.sh
e22fc2e77ecce35a2cc87c1c4caf2c241c1e026145d0fe8d9ff9673707ce540a  api.lua
2a73da5f232e95cda6d0cc282efaa3791fe446ae05a74bdac994a60a0b830406  service.sh
81317b19fe513ba27587724e50b4b5bbca054d195da36548d721ebc8c38b3704  menu.sh
6fafa5524b57b46ab340a8877854694a79709461704788079c4c19190029ef0b  login.html
8a17ddceb57b287f745d14102aec6d5bbcf9ef9fbb37f6f160ff1b9dd284017d  login-response.lua
SUM
while read -r digest file; do
    curl -q -fsSL --proto '=https' --proto-redir '=https' --connect-timeout 12 --max-time 60 "$base/$file" -o "$file"
done < hashes
sha256sum -c hashes
sh "$dir/service.sh" "${1:-install}" "${2:-192.168.1.1}"
