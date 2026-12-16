#!/bin/sh
# KVAS WebUI 0.8.0 preview. Run from an interactive Entware shell.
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
base=https://raw.githubusercontent.com/roblencheg/KVAS_webui/c0778974eef50eeba648c52cc82eb27da913d473/scripts
cat > hashes <<'SUM'
878efe186a4383939d89e254eac0268d355247af45afa596fcd8be32ba27b591  edit.sh
30f2255c3c49719e4c9e583f9e9022dc2b1c29573030dc86e8ead8bd599849bc  trial.sh
54e1dfca1ef26d60434472149e9f106d66224c681aa6803d2d8faf687cfca9f8  snapshot.sh
858ff8881282e614a6dff43ed5ffd97a21ee41e9d3234e07eca521a5f077941e  worker.sh
eabd233a2401c74b8dafb75281137649342153039467b9811a5c897471754217  api.lua
d489d4df777eb80af4db5a64b3f1ccec25d718d778c4a9acec38bbe84e27bf03  service.sh
81317b19fe513ba27587724e50b4b5bbca054d195da36548d721ebc8c38b3704  menu.sh
6fafa5524b57b46ab340a8877854694a79709461704788079c4c19190029ef0b  login.html
8a17ddceb57b287f745d14102aec6d5bbcf9ef9fbb37f6f160ff1b9dd284017d  login-response.lua
df81aa05886d59afe80ad101a80dcde0955b86365282bb0435be099d279c8787  control.sh
SUM
while read -r digest file; do
    curl -q -fsSL --proto '=https' --proto-redir '=https' --connect-timeout 12 --max-time 60 "$base/$file" -o "$file"
done < hashes
sha256sum -c hashes
sh "$dir/service.sh" "${1:-install}" "${2:-192.168.1.1}"
