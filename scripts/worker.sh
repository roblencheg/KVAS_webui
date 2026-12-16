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
    case "$signal" in
        clear*) if [ "$signal" = "clear$(awk 'NR==1{print $1}' result)" ]; then rm -f archive; fi; continue ;;
    esac
    [ "$signal" = 1 ] || continue
    head -c 16460 request > private/input
    id=$(head -n1 private/input)
    case "$id" in *[!a-f0-9]*) continue;; esac
    [ "${#id}" = 32 ] || continue
    [ "$id" != "$(awk 'NR==1 {print $1}' result)" ] || continue
    action=$(sed -n '2p' private/input)
    outcome=ok
    rm -f archive
    case "$action" in
        refresh) ;;
        upgrade|rollback)
            outcome=failed
            digest=$(sed -n '3p' private/input)
            if [ "$action" = rollback ] && [ -s "$app/../previous/service.sh" ]; then
                outcome=restarting
            elif [ "$action" = upgrade ] && [ -s private/installer ] &&
                 [ "$digest" = "$(sha256sum private/installer | awk '{print $1}')" ]; then
                if cp private/installer "$state/update.sh.new" && mv "$state/update.sh.new" "$state/update.sh"; then outcome=restarting; fi
            fi ;;
        geo|probe|verify|export|journal|info|filters|lookup|internet|checkui|sourceadd|sourcedel|allowadd|allowdel|rebuild|backup|recover|routes|pause|resume)
            if sh "$app/tasks.sh" "$action" "$state" > private/data 2> private/task.log; then
                if [ "$action" = export ]; then
                    chown "$uid" private/archive && chmod 400 private/archive && mv private/archive archive || rm -f private/archive
                fi
                outcome="data-$(openssl base64 -A -in private/data)"
            else
                case $? in 2) outcome=changed;; *) outcome=taskfailed;; esac
            fi ;;
        adcount)
            ads=/opt/etc/adblock/ads.hosts.list
            outcome=unavailable
            if [ -f "$ads" ] && [ ! -L "$ads" ] && count=$(grep -cE '^[[:space:]]*[^#[:space:]]+[[:space:]]+[^#[:space:]]+' "$ads" || [ "$?" = 1 ]); then
                case "$count" in ''|*[!0-9]*) ;; *) outcome=count-$count;; esac
            fi ;;
        adson|adsoff|dnson|dnsoff|vpn)
            if KVAS_AUTO="$app/tasks.sh" KVAS_STATE="$state" sh "$app/control.sh" "$action" private/input > private/log 2>&1; then
                outcome=ok
            else
                case $? in 4) outcome=backupfailed;; 2) outcome=changed;; 3) outcome=adsrollback;; *) outcome=unverified;; esac
            fi ;;
        apply|restore)
            mode=review
            [ "$action" != restore ] || mode=restore
            tail -n +3 private/input > private/pending
            if (cd "$run/private" && printf 'APPLY\n' | KVAS_AUTO="$app/tasks.sh" sh "$app/edit.sh" "$mode" "$state") > private/log 2>&1; then
                outcome=saved
            else
                outcome=failed
                if grep -q 'Automatic backup failed' private/log; then outcome=backupfailed
                elif grep -q 'List has changed\|Stale snapshot' private/log; then outcome=stale
                elif grep -q 'No matching restore point' private/log; then outcome=missing
                elif grep -q 'Previous list restored' private/log; then outcome=reverted
                elif grep -q 'Invalid, conflicting\|Invalid characters\|Manual review' private/log; then outcome=invalid
                fi
            fi ;;
        *) outcome=invalid ;;
    esac
    case "$action" in
        refresh|apply|restore|adson|adsoff|dnson|dnsoff|vpn|recover|routes|rebuild)
            if ! snapshot; then outcome="${outcome}-snapshot"; fi ;;
    esac
    case "$action" in
        apply|restore|adson|adsoff|dnson|dnsoff|vpn|backupfailed|sourceadd|sourcedel|allowadd|allowdel|rebuild|backup|recover|routes|pause|resume|upgrade|rollback|verify|export)
            (jq -nc --arg ts "$(date +%s)" --arg a "$action" --arg r "$(printf '%.32s' "$outcome"|cut -d- -f1)" '[$ts,$a,$r]' >>private/history &&
                tail -n 30 private/history >private/last && mv private/last private/history) || : ;;
    esac
    printf '%s %s\n' "$id" "$outcome" > private/reply
    chmod 444 private/reply
    mv -f private/reply result
    if [ "$outcome" = restarting ]; then
        (
            cd /
            sleep 3
            if [ "$action" = rollback ]; then sh "$app/service.sh" rollback
            else sh "$state/update.sh" update; fi || :
            if [ "$(cat "$run/result" 2>/dev/null)" = "$id restarting" ]; then
                printf "%s taskfailed\n" "$id" > "$run/private/activation"
                chmod 444 "$run/private/activation"
                mv -f "$run/private/activation" "$run/result"
            fi
        ) 3>&- </dev/null >"$state/activation.log" 2>&1 &
    fi
done
