#!/bin/sh
# zpoolmon: log one line per run with the state of every ZFS pool, for the Zabbix
# "OPNsense by REST API" template (reads it back through diagnostics/log/core/system).
# Read only: zpool list / zpool status. Installed as /usr/local/sbin/zpoolmon.sh,
# run hourly by an OPNsense cron job through the configd action "zpoolmon status".
# Usage: zpoolmon.sh [-n]   (-n prints the line instead of logging it)
PATH=/sbin:/bin:/usr/sbin:/usr/bin
mode=$1
now=$(date +%s)
pools=""
for p in $(zpool list -H -o name 2>/dev/null); do
    set -- $(zpool list -Hp -o health,frag,cap "$p")
    health=$1; frag=$2; cap=$3
    [ "$frag" = "-" ] && frag=null
    st=$(zpool status -p "$p")
    # sum READ/WRITE/CKSUM over every line of the config section
    errs=$(echo "$st" | awk '/^config:/{c=1;next} /^errors:/{c=0} c && NF>=5 && $3 ~ /^[0-9]+$/ && $1 != "NAME" {s+=$3+$4+$5} END{print s+0}')
    derr=$(echo "$st" | awk '/^errors:/{ if ($2 ~ /^[0-9]+$/) print $2; else print 0; f=1 } END{ if (!f) print 0 }')
    scan=$(echo "$st" | awk '/^ *scan:/{sub(/^ *scan: */,""); print; exit}')
    running=0; stype=none; sfin=0; serr=null; srep=null
    case "$scan" in
        *"scrub in progress"*) running=1; stype=scrub ;;
        *"resilver in progress"*) running=1; stype=resilver ;;
        "scrub repaired"*|"resilvered"*)
            case "$scan" in scrub*) stype=scrub ;; *) stype=resilver ;; esac
            serr=$(echo "$scan" | sed -nE 's/.* with ([0-9]+) errors on .*/\1/p')
            rep=$(echo "$scan" | sed -nE 's/^(scrub repaired|resilvered) ([0-9.]+)([KMGTP]?)B? .*/\2 \3/p')
            srep=$(echo "$rep" | awk '{m=1; u=$2; if(u=="K")m=1024; if(u=="M")m=1048576; if(u=="G")m=1073741824; if(u=="T")m=1099511627776; if(u=="P")m=1125899906842624; printf "%d", $1*m}')
            when=$(echo "$scan" | sed -nE 's/.* errors on (.*)$/\1/p' | tr -s ' ')
            sfin=$(date -j -f "%a %b %d %T %Y" "$when" +%s 2>/dev/null || echo 0)
            [ -z "$serr" ] && serr=null; [ -z "$srep" ] && srep=null ;;
    esac
    j=$(printf '{"name":"%s","health":"%s","frag":%s,"cap":%s,"errors":%s,"data_errors":%s,"scan_type":"%s","scan_running":%s,"scan_end":%s,"scan_errors":%s,"scan_repaired":%s}' \
        "$p" "$health" "$frag" "$cap" "$errs" "$derr" "$stype" "$running" "$sfin" "$serr" "$srep")
    pools="${pools:+$pools,}$j"
done
line="ZPOOLSTATUS {\"time\":$now,\"pools\":[$pools]}"
if [ "$mode" = "-n" ]; then echo "$line"; else logger -t zpoolmon "$line"; fi
