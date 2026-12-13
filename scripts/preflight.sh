#!/bin/sh
# Read-only inventory. Do not start HTTP servers or invoke KVAS.
PATH=/opt/bin:/opt/sbin:/usr/bin:/usr/sbin:/bin:/sbin
export PATH
uname -m
if command -v opkg >/dev/null; then
    opkg list-installed | grep -E '^(kvas|busybox[^ ]*|lighttpd[^ ]*|uhttpd[^ ]*) '
fi
for cmd in busybox lighttpd uhttpd; do
    command -v "$cmd" || echo "$cmd: unavailable"
done
if command -v busybox >/dev/null; then
    busybox --list 2>/dev/null | grep -x httpd || echo 'BusyBox httpd: unconfirmed'
fi
[ -r /opt/etc/hosts.list ] && echo 'hosts.list: readable'
awk 'FNR>1 && $2 ~ /:2253$/ && $4=="0A" {used=1}
END {print "TCP 8787:", used ? "listening":"no listener observed"}' /proc/net/tcp /proc/net/tcp6 2>/dev/null || echo 'Port check incomplete'
awk '/^(MemTotal|MemFree|MemAvailable|Cached):/' /proc/meminfo
sample_cpu() {
    awk '/^cpu / {print $2+$3+$4+$5+$6+$7+$8+$9, $5+$6;exit}' /proc/stat
}
echo 'Sampling CPU for 5 seconds'
first=$(sample_cpu)
sleep 5
second=$(sample_cpu)
echo "$first $second" | awk 'NF==4 && $3>$1 {printf "CPU busy: %.1f%%\n",100*(1-($4-$2)/($3-$1))}'
