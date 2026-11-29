#!/bin/sh
# No-internet indicator for Xiaomi Redmi AX5400 (OpenWrt)
# Behavior:
#   - Internet OK   -> yellow:power LED OFF (all LEDs off)
#   - Internet DOWN -> yellow:power LED ON (steady)
# Runs as a procd service (see /etc/init.d/netcheck-led).
# Loop interval: 15 seconds.

LED=/sys/class/leds/yellow:power
BLUE_POWER=/sys/class/leds/blue:power
TARGETS="1.1.1.1 8.8.8.8"
INTERVAL=15

check_internet() {
  for t in $TARGETS; do
    if ping -c 1 -W 3 -I wan "$t" >/dev/null 2>&1; then
      return 0
    fi
  done
  return 1
}

while true; do
  # Make sure the blue power LED never lights up
  echo none > "$BLUE_POWER/trigger" 2>/dev/null
  echo 0 > "$BLUE_POWER/brightness"

  if check_internet; then
    # Internet OK: LED off
    echo none > "$LED/trigger" 2>/dev/null
    echo 0 > "$LED/brightness"
  else
    # Internet down: LED steady on
    echo none > "$LED/trigger" 2>/dev/null
    echo 1 > "$LED/brightness"
  fi

  sleep "$INTERVAL"
done
