#!/bin/sh
# KVAS WebUI 1.0.0-rc4 preview. Run from an interactive Entware shell.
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
base=https://raw.githubusercontent.com/roblencheg/KVAS_webui/57f04af16e26e639e659ef593678e05fc1dd5a9e/scripts
cat > hashes <<'SUM'
b9b01881e6f72440b1a091b9966eb4bb35c0fc21f1e85e1282a43169c8b5f3ff  edit.sh
d0face8a20dcd878b47d2ba61b273e676d8e75ba599b41de96d9fb154f2765f2  trial.sh
3e9cd18c9c3c909515ab11d471ddb6b7d800c0b507c1a598220a7480ef1de927  snapshot.sh
6dc9ccbbef89719ef811a9d8ac8d7a112c4ffd0b0c373574c2b2af23cffeb45f  worker.sh
cff9aa04f34e15eebe6b0d63bc20caec70f906cdff3c99a98267a662bd36cd56  api.lua
c061b424a565b624307fbb001190a5d83c9d79b738f8cc2fc8180037552d460f  service.sh
ea87959eb4d0405454cc4103566a9362fefe0e237f47942fd030754dd256c7b5  menu.sh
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
