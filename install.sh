#!/bin/sh
# KVAS WebUI 1.0.0 stable. Run from an interactive Entware shell.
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
base=https://raw.githubusercontent.com/roblencheg/KVAS_webui/af9ec9516a846cf6c5ec06ca9508fdf38c260664/scripts
cat > hashes <<'SUM'
b9b01881e6f72440b1a091b9966eb4bb35c0fc21f1e85e1282a43169c8b5f3ff  edit.sh
a310c04700dedb36bc4e9e74555fa6832a5bdd5338dc4743a1a55a9a3ca8bab9  trial.sh
2079c163a23e98e869b1e6f2d2cfc4d56d8ad54729d8adecb6d85979a965b8f0  snapshot.sh
6dc9ccbbef89719ef811a9d8ac8d7a112c4ffd0b0c373574c2b2af23cffeb45f  worker.sh
cff9aa04f34e15eebe6b0d63bc20caec70f906cdff3c99a98267a662bd36cd56  api.lua
c84f01d347b41ad171214e737c8bc56e71f58b61c3519c6a865b32fe90298795  service.sh
3002a929f3cf4075e13687f51c7a2054a13fbbe9bcef1f0c0c107a3ac95bb5a3  menu.sh
6fafa5524b57b46ab340a8877854694a79709461704788079c4c19190029ef0b  login.html
8a17ddceb57b287f745d14102aec6d5bbcf9ef9fbb37f6f160ff1b9dd284017d  login-response.lua
07ec74c9489e5f54a7edeb513bab52dc1ca0b9c1be45fad6bbe6a8f14c477a97  control.sh
f3f154e3eeb9ca41921305ff7dae7268d47fce7183975d9dfef93744f9fcfb3e  tasks.sh
SUM
while read -r digest file; do
    curl -q -fsSL --proto '=https' --proto-redir '=https' --connect-timeout 30 --max-time 120 --retry 3 --retry-delay 2 "$base/$file" -o "$file"
done < hashes
sha256sum -c hashes
sh "$dir/service.sh" "${1:-install}" "${2:-192.168.1.1}"
