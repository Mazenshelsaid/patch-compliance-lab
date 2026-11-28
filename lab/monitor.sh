#!/usr/bin/env bash
# Patch health check. Exit 0 when clean, 1 when something needs attention.
# Meant to be run from cron or a monitoring agent.
set -u

problems=0
ok() { echo "[ok]   $*"; }
warn() { echo "[warn] $*"; }
fail() { echo "[FAIL] $*"; problems=$((problems + 1)); }

audit=$(dpkg --audit 2>&1 || true)
if [ -n "$audit" ]; then
    fail "dpkg reports packages in a bad state:"
    echo "$audit" | sed 's/^/         /'
else
    ok "dpkg audit is clean"
fi

if [ -f /var/run/reboot-required ]; then
    fail "reboot required: $(tr '\n' ' ' < /var/run/reboot-required.pkgs 2>/dev/null)"
else
    ok "no reboot flag (/var/run/reboot-required)"
fi

if systemctl is-active --quiet nginx; then
    ok "nginx is active"
else
    fail "nginx is not active"
fi

failed=$(systemctl --failed --no-legend --plain 2>/dev/null | awk '{ print $1 }' | tr '\n' ' ')
if [ -n "$failed" ]; then
    warn "failed units: $failed"
fi

for timer in apt-daily.timer apt-daily-upgrade.timer; do
    if systemctl is-active --quiet "$timer"; then
        ok "$timer is active"
    else
        warn "$timer is not active"
    fi
done

log=/var/log/unattended-upgrades/unattended-upgrades.log
if [ -f "$log" ]; then
    if grep -qE 'ERROR|Installing the upgrades failed|dpkg returned an error' "$log"; then
        fail "unattended-upgrades logged errors, see $log"
        grep -E 'ERROR|Installing the upgrades failed|dpkg returned an error' "$log" | tail -n 3 | sed 's/^/         /'
    else
        ok "unattended-upgrades log has no errors"
    fi
else
    warn "no unattended-upgrades log yet"
fi

if [ -z "$audit" ]; then
    pending=$(apt list --upgradable 2>/dev/null | grep -- '-security' || true)
    if [ -n "$pending" ]; then
        fail "pending security updates:"
        echo "$pending" | sed 's/^/         /'
    else
        ok "no pending security updates"
    fi
else
    warn "pending update check skipped while dpkg is in a bad state"
fi

stale=0
for maps in /proc/[0-9]*/maps; do
    grep -qE '\.so[^ ]* \(deleted\)' "$maps" 2>/dev/null || continue
    pid=${maps#/proc/}
    pid=${pid%/maps}
    warn "pid $pid ($(cat "/proc/$pid/comm" 2>/dev/null)) uses a replaced library, restart the service"
    stale=1
done
[ "$stale" -eq 0 ] && ok "no process uses a replaced library"

echo
if [ "$problems" -eq 0 ]; then
    echo "result: healthy"
else
    echo "result: $problems problem(s) need attention"
fi
[ "$problems" -eq 0 ]
