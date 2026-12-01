#!/bin/sh
# disable-for-test.sh — neutralize the v4 WAN workaround + watchcat for the
# at803x backport test (docs/at803x-backport-test-plan.md §3 step 4).
# Runs ON THE ROUTER. Reversible (hints at the bottom).
#
# Layers disabled:
#   1. /etc/hotplug.d/iface/09-wan-fix  (primary MDIO-fix + rebind)
#   2. /etc/rc.local                    (fallback rebind — whole file is it)
#   3. watchcat (ping_reboot would inject fake reboots if WAN stays down)
# /root/wan-rebind.sh is KEPT — manual rescue only, never runs alone.

TS=$(date +%Y%m%d-%H%M%S)

# 1. hotplug layer
if [ -f /etc/hotplug.d/iface/09-wan-fix ]; then
  mv /etc/hotplug.d/iface/09-wan-fix /root/disabled-09-wan-fix
  echo "hotplug: moved to /root/disabled-09-wan-fix"
else
  echo "hotplug: already disabled"
fi

# 2. rc.local fallback layer
if grep -q wanfix /etc/rc.local 2>/dev/null; then
  cp /etc/rc.local "/root/disabled-rc.local.$TS"
  cat > /etc/rc.local <<'EOF'
#!/bin/sh

exit 0
EOF
  echo "rc.local: neutralized (backup /root/disabled-rc.local.$TS)"
else
  echo "rc.local: already neutral"
fi

# 3. watchcat
/etc/init.d/watchcat stop 2>/dev/null
/etc/init.d/watchcat disable 2>/dev/null
echo "watchcat: stopped + disabled (config untouched)"

echo "=== status ==="
[ -f /etc/hotplug.d/iface/09-wan-fix ] && echo "hotplug: STILL PRESENT" || echo "hotplug: GONE"
grep -q wanfix /etc/rc.local 2>/dev/null && echo "rc.local: STILL PRESENT" || echo "rc.local: GONE"
pgrep -f watchcat >/dev/null && echo "watchcat: STILL RUNNING" || echo "watchcat: not running"

echo "=== restore hints ==="
echo "mv /root/disabled-09-wan-fix /etc/hotplug.d/iface/09-wan-fix"
echo "cp /root/disabled-rc.local.$TS /etc/rc.local"
echo "/etc/init.d/watchcat enable && /etc/init.d/watchcat start"
