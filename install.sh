#!/bin/sh
# KVAS WebUI 1.0.0-rc3 preview. Run from an interactive Entware shell.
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
base=https://raw.githubusercontent.com/roblencheg/KVAS_webui/2d44095cac1fa597e0c1b6a4fc857963ad15ac82/scripts
cat > hashes <<'SUM'
b9b01881e6f72440b1a091b9966eb4bb35c0fc21f1e85e1282a43169c8b5f3ff  edit.sh
30f2255c3c49719e4c9e583f9e9022dc2b1c29573030dc86e8ead8bd599849bc  trial.sh
4e23b806ae0cb069511f24cd983967ecfa8881c8b438d401c13ebb45d8bd1770  snapshot.sh
6dc9ccbbef89719ef811a9d8ac8d7a112c4ffd0b0c373574c2b2af23cffeb45f  worker.sh
b0dbcf95f5d984a19c4e48b15059fd818db801e9cf1e3157f9bac5c3878677fc  api.lua
daff62dab395e1c7cefcfddceabd836636254a42c4dfc64de1b200d171680e69  service.sh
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
