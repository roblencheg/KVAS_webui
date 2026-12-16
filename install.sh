#!/bin/sh
# KVAS WebUI 1.0.0-rc1 preview. Run from an interactive Entware shell.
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
base=https://raw.githubusercontent.com/roblencheg/KVAS_webui/e6dcd4637d17c9cd02f8145b28b7876d583540b1/scripts
cat > hashes <<'SUM'
b9b01881e6f72440b1a091b9966eb4bb35c0fc21f1e85e1282a43169c8b5f3ff  edit.sh
30f2255c3c49719e4c9e583f9e9022dc2b1c29573030dc86e8ead8bd599849bc  trial.sh
d95314ec74947ea1f841d32d5c52aea36aa6722a6bbb32feba5a5d0d881b8272  snapshot.sh
6dc9ccbbef89719ef811a9d8ac8d7a112c4ffd0b0c373574c2b2af23cffeb45f  worker.sh
f5b608eda0455f53475a02493d2be9a73970501608de4c22dc75ba472b271131  api.lua
b25d126f5163ce04975bfa468353d9ae5d16a16a8d83d342671d03cdf723d5d2  service.sh
81317b19fe513ba27587724e50b4b5bbca054d195da36548d721ebc8c38b3704  menu.sh
6fafa5524b57b46ab340a8877854694a79709461704788079c4c19190029ef0b  login.html
8a17ddceb57b287f745d14102aec6d5bbcf9ef9fbb37f6f160ff1b9dd284017d  login-response.lua
07ec74c9489e5f54a7edeb513bab52dc1ca0b9c1be45fad6bbe6a8f14c477a97  control.sh
f3f154e3eeb9ca41921305ff7dae7268d47fce7183975d9dfef93744f9fcfb3e  tasks.sh
SUM
while read -r digest file; do
    curl -q -fsSL --proto '=https' --proto-redir '=https' --connect-timeout 12 --max-time 60 "$base/$file" -o "$file"
done < hashes
sha256sum -c hashes
sh "$dir/service.sh" "${1:-install}" "${2:-192.168.1.1}"
