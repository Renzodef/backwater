#!/bin/sh
# Starts the finished Linux app again and again, four at a time, each with a screen and a bus of its own.
# What goes wrong only now and then shows up here. A start that gets stuck prints where.
#
#   start-often.sh <program> <folder> <times> <song>
set -eu
export program=$1 folder=$2 song=$4
mkdir -p "$folder"
seq "$3" | xargs -P 4 -I{} sh -c '
    log="$folder/{}.log"
    export DBUS_SESSION_BUS_ADDRESS="unix:path=$folder/{}.bus"
    dbus-daemon --session --nofork --nopidfile --address="$DBUS_SESSION_BUS_ADDRESS" >/dev/null 2>&1 &
    bus=$!
    sleep 1
    status=0
    xvfb-run -n $((200 + {})) -s "-screen 0 1400x1000x24" "$program" --check "$folder/{}" "$song" >"$log" 2>&1 || status=$?
    kill $bus
    if [ $status -ne 0 ]; then echo "== start {} ended with $status"; cat "$log" "$folder/{}/report.txt" 2>/dev/null; exit 1; fi
'
echo "$3 starts went well"
