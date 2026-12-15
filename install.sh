#!/bin/sh
# KVAS WebUI 0.7.0 preview. Run from an interactive Entware shell.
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
base=https://raw.githubusercontent.com/roblencheg/KVAS_webui/e8b628e9177e3e4b64836b898e13a241bf2f7b64/scripts
cat > hashes <<'SUM'
878efe186a4383939d89e254eac0268d355247af45afa596fcd8be32ba27b591  edit.sh
30f2255c3c49719e4c9e583f9e9022dc2b1c29573030dc86e8ead8bd599849bc  trial.sh
000e89426def50a3f6ce6d081c1c9d6a453173434498c6f90953ac15e631e740  snapshot.sh
7d252bf337a7345cf6ed9f5e488ad8f38255570846365998d583a063bee10924  worker.sh
a47767c673f42994c543137611f169ccfd7ea1488a4783843cd7264b11ce58a6  api.lua
7c9048c2fc35e82dafe84b005e6b7bf4b0e789d5f1b08b0035b1ec133461c9a6  service.sh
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
