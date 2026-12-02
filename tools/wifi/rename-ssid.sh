#!/bin/sh
# Rename 2.4G SSID to "ctOS 2.4G" (with space)
uci set wireless.default_radio0.ssid='ctOS 2.4G'
uci commit wireless
wifi reload
sleep 10
echo "=== 2.4G ==="
iw dev phy0-ap0 info | grep -E "ssid|channel"
echo "=== 5G ==="
iw dev phy1-ap0 info | grep -E "ssid|channel"
