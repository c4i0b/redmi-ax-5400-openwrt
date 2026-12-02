#!/bin/sh
echo "== interfaces =="
iw dev | grep -E "Interface|ssid|channel"
echo "== ubus =="
ubus call network.wireless status | grep -E '"ssid"|"up"|ifname' | head -12
