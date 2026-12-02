#!/bin/sh
# Upstream DNS resolvers (in order): 9.9.9.9, 185.228.168.16
uci -q delete dhcp.@dnsmasq[0].server
uci add_list dhcp.@dnsmasq[0].server='9.9.9.9'
uci add_list dhcp.@dnsmasq[0].server='185.228.168.16'
# keep the order strictly (primary first, secondary only as fallback)
uci set dhcp.@dnsmasq[0].strictorder='1'
uci commit dhcp
/etc/init.d/dnsmasq restart
sleep 2
echo "== forwarders =="
uci get dhcp.@dnsmasq[0].server
echo "== dnsmasq running =="
pgrep -x dnsmasq >/dev/null && echo OK
