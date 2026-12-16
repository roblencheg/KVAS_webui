#!/bin/sh
# Private working directory. Never source files or execute text from the web user.
set -eu
umask 077
app=$1
state=$2
uid=$3
run=$PWD
memory(){
    if read -r pid born 2>/dev/null < "private/$1.pid" && [ -r "/proc/$pid/status" ]; then
        awk '/^VmRSS:/{r=$2}/^RssAnon:/{a=$2}END{print r+0,a+0}' "/proc/$pid/status"
    else
        echo 0 0
    fi
}
snapshot(){
    set -- $(memory web) $(memory worker)
    KVAS_METRICS="$1,$3,$2,$4" KVAS_EDIT_TOKEN=$(cat token) KVAS_PANEL=1 sh "$app/snapshot.sh" > private/page &&
    chown "$uid" private/page && chmod 400 private/page &&
    mv -f private/page panel.html
}
snapshot
exec 3<>wake
echo ready > private/ready
while IFS= read -r signal <&3; do
    [ "$signal" = 1 ] || continue
    head -c 16460 request > private/input
    id=$(head -n1 private/input)
    case "$id" in *[!a-f0-9]*) continue;; esac
    [ "${#id}" = 32 ] || continue
    [ "$id" != "$(awk 'NR==1 {print $1}' result)" ] || continue
    action=$(sed -n '2p' private/input)
    outcome=ok
    case "$action" in
        refresh) ;;
        adcount)
            ads=/opt/etc/adblock/ads.hosts.list
            outcome=unavailable
            if [ -f "$ads" ] && [ ! -L "$ads" ] && count=$(grep -cE '^[[:space:]]*[^#[:space:]]+[[:space:]]+[^#[:space:]]+' "$ads" || [ "$?" = 1 ]); then
                case "$count" in ''|*[!0-9]*) ;; *) outcome=count-$count;; esac
            fi ;;
        adson|adsoff|dnson|dnsoff|vpn)
            if sh "$app/control.sh" "$action" private/input > private/log 2>&1; then
                outcome=ok
            else
                case $? in 2) outcome=changed;; 3) outcome=adsrollback;; *) outcome=unverified;; esac
            fi ;;
        apply|restore)
            mode=review
            [ "$action" != restore ] || mode=restore
            tail -n +3 private/input > private/pending
            if (cd "$run/private" && printf 'APPLY\n' | sh "$app/edit.sh" "$mode" "$state") > private/log 2>&1; then
                outcome=saved
            else
                outcome=failed
                if grep -q 'List has changed\|Stale snapshot' private/log; then outcome=stale
                elif grep -q 'No matching restore point' private/log; then outcome=missing
                elif grep -q 'Previous list restored' private/log; then outcome=reverted
                elif grep -q 'Invalid, conflicting\|Invalid characters\|Manual review' private/log; then outcome=invalid
                fi
            fi ;;
        *) outcome=invalid ;;
    esac
    if [ "$action" != adcount ] && ! snapshot; then outcome="${outcome}-snapshot"; fi
    printf '%s %s\n' "$id" "$outcome" > private/reply
    chmod 444 private/reply
    mv -f private/reply result
done
