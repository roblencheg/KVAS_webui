#!/bin/sh
# KVAS WebUI 0.9.0 preview. Run from an interactive Entware shell.
set -eu
umask 077
PATH=/opt/bin:/opt/sbin:/usr/bin:/usr/sbin:/bin:/sbin
export PATH
case "${1:-install}" in install|update) ;; *) echo 'Use install or update' >&2; exit 1;; esac
[ "${1:-install}" = update ] || [ -t 0 ] || { echo 'Use an interactive SSH session' >&2; exit 1; }
dir=$(mktemp -d /tmp/kvas-installer.XXXXXX)
trap 'rm -rf "$dir"' EXIT
trap 'exit 1' HUP INT TERM
cd "$dir"
base=https://raw.githubusercontent.com/roblencheg/KVAS_webui/e63fc42edcfb59bc83c6c89698acff7515c8522e/scripts
cat > hashes <<'SUM'
878efe186a4383939d89e254eac0268d355247af45afa596fcd8be32ba27b591  edit.sh
30f2255c3c49719e4c9e583f9e9022dc2b1c29573030dc86e8ead8bd599849bc  trial.sh
eb1608584060e2491e156aedc188e4f8919c26e2765a3ba2ec3f8391eb2e5b4a  snapshot.sh
d4741f387ce7e8a31a4984a6dda58968f7e46537b21b78f0a8c237b5fcb88c35  worker.sh
7ecb297f044cdb179dd9f2e9b247074515a1ad937922a2c2d3b319fd19397c09  api.lua
97718507d4457f821ff29e20b6d13f6690fc0fb54812833c3272adfba9e74f75  service.sh
81317b19fe513ba27587724e50b4b5bbca054d195da36548d721ebc8c38b3704  menu.sh
6fafa5524b57b46ab340a8877854694a79709461704788079c4c19190029ef0b  login.html
8a17ddceb57b287f745d14102aec6d5bbcf9ef9fbb37f6f160ff1b9dd284017d  login-response.lua
df81aa05886d59afe80ad101a80dcde0955b86365282bb0435be099d279c8787  control.sh
f79cc25a007d3cd0233288e6cc58c66a6b01830d1276d9f2644eed17f616eaf7  tasks.sh
SUM
while read -r digest file; do
    curl -q -fsSL --proto '=https' --proto-redir '=https' --connect-timeout 12 --max-time 60 "$base/$file" -o "$file"
done < hashes
sha256sum -c hashes
sh "$dir/service.sh" "${1:-install}" "${2:-192.168.1.1}"
