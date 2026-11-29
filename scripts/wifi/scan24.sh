#!/bin/sh
echo "== vizinhos 2.4GHz (por canal) =="
iw dev phy0-ap0 scan 2>/dev/null | grep -E "^BSS|freq:|signal:" | awk '
/^BSS/ { bss=$2 }
/freq:/ { f=$2 }
/signal:/ { sig=$2 }
/^BSS/ { }
' 
iw dev phy0-ap0 scan 2>/dev/null | awk '/^BSS/{b=1} b&&/freq:/{f=$NF-2407; ch=(f/5)} b&&/signal:/{print ch}' | sort -n | uniq -c | awk '{printf "canal %s: %d redes vizinhas\n", $2, $1}'
echo "== info 2.4G =="
iw dev phy0-ap0 info | grep -E "channel|txpower"
echo "== info 5G =="
iw dev phy1-ap0 info | grep -E "channel|txpower"
