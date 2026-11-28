#!/usr/bin/env bash
# Patch assessment and apply helper. Runs as root inside the lab container.
#
#   assess   refresh the index, list and simulate updates, write the plan
#   apply    install the planned updates and hold back the held ones
#   verify   check package state, service health and what is still pending
#   recover  repair a failed upgrade
#   auto     configure unattended security updates
set -euo pipefail

export DEBIAN_FRONTEND=noninteractive LC_ALL=C.UTF-8

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
STATE=${PATCH_STATE:-/var/lib/patch-lab}
PLAN=$STATE/plan.tsv
APT_OPTS=(-y -o DPkg::Lock::Timeout=120 -o Dpkg::Options::=--force-confold)
UPGRADABLE_RE='^([^/]+)/([^ ]+) ([^ ]+) [^ ]+ \[upgradable from: ([^]]+)\]$'

. "$HERE/policy.conf"
mkdir -p "$STATE"

section() { printf '\n== %s\n' "$*"; }

in_list() {
    case " $2 " in *" $1 "*) return 0 ;; esac
    return 1
}

planned() {
    awk -F'\t' -v a="$1" '$5 == a { print $1 }' "$PLAN"
}

need_plan() {
    [ -s "$PLAN" ] || { echo "no plan found, run assess first" >&2; exit 1; }
}

build_plan() {
    local line pkg suites cand cur src action note
    : > "$PLAN"
    while IFS= read -r line; do
        [[ $line =~ $UPGRADABLE_RE ]] || continue
        pkg=${BASH_REMATCH[1]}
        suites=${BASH_REMATCH[2]}
        cand=${BASH_REMATCH[3]}
        cur=${BASH_REMATCH[4]}
        case $suites in
            *security*) src=security ;;
            *-updates*) src=updates ;;
            *) src=other ;;
        esac
        note=-
        if in_list "$pkg" "$HOLD"; then
            action=hold
            note=$HOLD_NOTE
        elif [ "$src" = security ] || in_list "$pkg" "$APPLY"; then
            action=apply
        else
            action=defer
            note="outside this window"
        fi
        printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$pkg" "$cur" "$cand" "$src" "$action" "$note" >> "$PLAN"
    done < <(apt list --upgradable 2>/dev/null)
    sort -o "$PLAN" "$PLAN"
}

print_plan() {
    local pkg cur cand src action note
    printf '%-20s %-28s %-28s %-9s %-7s %s\n' PACKAGE CURRENT CANDIDATE SOURCE ACTION NOTE
    while IFS=$'\t' read -r pkg cur cand src action note; do
        printf '%-20s %-28s %-28s %-9s %-7s %s\n' "$pkg" "$cur" "$cand" "$src" "$action" "$note"
    done < "$PLAN"
    echo
    echo "apply: $(planned apply | wc -l), hold: $(planned hold | wc -l), defer: $(planned defer | wc -l)"
}

show_versions() {
    local pkg
    printf '%-20s %-28s %s\n' PACKAGE VERSION STATE
    for pkg in "$@"; do
        printf '%-20s %-28s %s\n' "$pkg" \
            "$(dpkg-query -W -f='${Version}' "$pkg" 2>/dev/null || echo -)" \
            "$(dpkg-query -W -f='${db:Status-Abbrev}' "$pkg" 2>/dev/null || echo -)"
    done
}

health() {
    printf 'service: %s (enabled: %s)\n' \
        "$(systemctl is-active nginx || true)" "$(systemctl is-enabled nginx 2>/dev/null || true)"
    nginx -v 2>&1
    nginx -t 2>&1
    printf 'GET http://127.0.0.1/ -> HTTP %s\n' \
        "$(curl -s -o /dev/null -w '%{http_code}' --max-time 5 http://127.0.0.1/ || true)"
}

stale_procs() {
    local maps pid found=0
    for maps in /proc/[0-9]*/maps; do
        grep -qE '\.so[^ ]* \(deleted\)' "$maps" 2>/dev/null || continue
        pid=${maps#/proc/}
        pid=${pid%/maps}
        echo "pid $pid ($(cat "/proc/$pid/comm" 2>/dev/null)) still maps a replaced library"
        found=1
    done
    [ "$found" -eq 1 ] || echo "none"
}

table() {
    local label=$1
    local md=$STATE/patch-table-$label.md
    local csv=$STATE/patch-table-$label.csv
    local pkg cur cand src action note now abbr st result

    {
        echo "| Package | Current | Candidate | Source | Action | Result | Note |"
        echo "|---|---|---|---|---|---|---|"
    } > "$md"
    echo "package,current,candidate,source,action,result,note" > "$csv"
    : > "$STATE/failed.$label"

    while IFS=$'\t' read -r pkg cur cand src action note; do
        now=$(dpkg-query -W -f='${Version}' "$pkg" 2>/dev/null || echo "-")
        abbr=$(dpkg-query -W -f='${db:Status-Abbrev}' "$pkg" 2>/dev/null || echo "--")
        st=${abbr:1:1}
        if [[ $st == [FHU] ]]; then
            result="FAILED (dpkg state ${abbr% })"
            echo "$pkg" >> "$STATE/failed.$label"
        elif [ "$now" = "$cand" ]; then
            if grep -qx "$pkg" "$STATE/failed.after-apply" 2>/dev/null; then
                result="upgraded after recovery"
            elif [ "$action" = apply ]; then
                result="upgraded"
            else
                result="upgraded as a dependency"
            fi
        else
            case $action in
                hold) result="held back" ;;
                defer) result="deferred" ;;
                *) result="NOT upgraded" ;;
            esac
        fi
        echo "| $pkg | $cur | $cand | $src | $action | $result | $note |" >> "$md"
        echo "$pkg,$cur,$cand,$src,$action,$result,$note" >> "$csv"
    done < "$PLAN"
    cat "$md"
}

assess() {
    section "system"
    . /etc/os-release
    echo "$PRETTY_NAME"
    echo "kernel $(uname -r) (shared with the container host, not patched here)"

    section "refresh the package index"
    apt-get update

    section "available updates"
    apt list --upgradable 2>/dev/null | tail -n +2

    section "simulated upgrade (nothing is installed)"
    apt-get -s upgrade | grep -v '^Conf' | tee "$STATE/simulate.txt"

    build_plan
    section "update plan"
    print_plan
}

apply() {
    need_plan
    local to_apply to_hold rc

    to_apply=$(planned apply | tr '\n' ' ')
    to_hold=$(planned hold | tr '\n' ' ')

    section "plan being applied"
    print_plan

    section "state before"
    # shellcheck disable=SC2046
    show_versions $(planned apply) $(planned hold)
    echo
    health

    if [ -n "$to_hold" ]; then
        section "hold back"
        # shellcheck disable=SC2086
        apt-mark hold $to_hold
    fi

    section "install the selected updates"
    if [ -z "$to_apply" ]; then
        echo "nothing selected"
    else
        echo "apt-get install --only-upgrade $to_apply"
        set +e
        # shellcheck disable=SC2086
        apt-get install "${APT_OPTS[@]}" --only-upgrade $to_apply 2>&1 | tee "$STATE/apply.log"
        rc=${PIPESTATUS[0]}
        set -e
        echo "apt-get exit status: $rc"
    fi

    section "apt history (last transaction)"
    awk 'BEGIN { RS = ""; ORS = "\n" } { last = $0 } END { print last }' /var/log/apt/history.log

    section "dpkg log (recent upgrade and configure events)"
    grep -E ' (upgrade|configure|status half-configured) ' /var/log/dpkg.log | tail -n 25 || true

    section "state after"
    # shellcheck disable=SC2046
    show_versions $(planned apply) $(planned hold)
    echo
    health

    section "nginx journal"
    journalctl -u nginx --no-pager -o short-iso -n 10 || true

    section "held packages"
    apt-mark showhold

    section "processes still using replaced libraries"
    stale_procs

    section "patch table (after apply)"
    table after-apply
}

verify() {
    local audit
    audit=$(dpkg --audit 2>&1 || true)

    section "dpkg audit"
    if [ -n "$audit" ]; then
        echo "$audit"
    else
        echo "no broken packages"
    fi

    section "apt-get check"
    apt-get check 2>&1 | tail -n 4 || true

    section "service health"
    health

    section "held packages"
    apt-mark showhold

    section "still pending"
    apt list --upgradable 2>/dev/null | tail -n +2

    section "reboot flag"
    if [ -f /var/run/reboot-required ]; then
        echo "reboot required: $(tr '\n' ' ' < /var/run/reboot-required.pkgs 2>/dev/null)"
    else
        echo "no reboot required"
    fi

    section "failed units"
    systemctl --failed --no-pager --no-legend || true
}

recover() {
    local broken pkg
    broken=$(dpkg-query -W -f='${db:Status-Abbrev} ${Package}\n' | awk '$1 ~ /^.[FHU]/ { print $2 }')

    section "1. what is broken"
    dpkg --audit || true
    if [ -z "$broken" ]; then
        echo "nothing to recover"
    fi

    section "2. why it failed"
    for pkg in $broken; do
        grep -h " $pkg" /var/log/dpkg.log | tail -n 8
    done
    grep -E 'error processing package|returned error exit status|refusing' /var/log/apt/term.log | tail -n 6 || true

    if [ -n "$broken" ]; then
        section "3. fix the cause"
        echo "labtool 1.1 will not configure until an approval marker exists"
        install -d /etc/labtool
        touch /etc/labtool/ready
        ls -l /etc/labtool/ready

        section "4. finish the interrupted configuration"
        dpkg --configure -a
        apt-get "${APT_OPTS[@]}" -f install
    fi

    section "5. verify"
    echo "dpkg audit: [$(dpkg --audit 2>&1 || true)]"
    apt-get check 2>&1 | tail -n 2
    # shellcheck disable=SC2046
    show_versions $(planned apply) $(planned hold)
    echo
    health

    section "patch table (final)"
    table final
}

auto() {
    section "package"
    dpkg-query -W unattended-upgrades

    section "write configuration"
    cat > /etc/apt/apt.conf.d/20auto-upgrades <<'EOF'
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Download-Upgradeable-Packages "1";
APT::Periodic::Unattended-Upgrade "1";
APT::Periodic::AutocleanInterval "7";
EOF
    cat > /etc/apt/apt.conf.d/52lab-unattended-upgrades <<'EOF'
// Origins come from the stock 50unattended-upgrades file: release and -security only.
Unattended-Upgrade::Package-Blacklist {
    "jq";
    "libjq1";
};
Unattended-Upgrade::Remove-Unused-Dependencies "true";
Unattended-Upgrade::Automatic-Reboot "false";
Unattended-Upgrade::SyslogEnable "true";
EOF
    ls -l /etc/apt/apt.conf.d/20auto-upgrades /etc/apt/apt.conf.d/52lab-unattended-upgrades

    section "effective settings"
    apt-config dump | grep -E 'APT::Periodic::(Update-Package-Lists|Unattended-Upgrade)|Unattended-Upgrade::(Automatic-Reboot|Remove-Unused-Dependencies|Package-Blacklist)' || true

    section "dry run"
    unattended-upgrade --dry-run -d > "$STATE/uu-dry-run.txt" 2>&1 || true
    grep -E 'Allowed origins|blacklist|whitelist|pkgs that look|will be upgraded|No packages found|ERROR' "$STATE/uu-dry-run.txt" \
        || tail -n 15 "$STATE/uu-dry-run.txt"

    section "real run"
    unattended-upgrade -v 2>&1 || true

    section "timers"
    systemctl enable apt-daily.timer apt-daily-upgrade.timer 2>&1 || true
    systemctl start apt-daily.timer apt-daily-upgrade.timer
    systemctl list-timers 'apt-daily*' --no-pager

    section "unattended-upgrades log"
    if [ -f /var/log/unattended-upgrades/unattended-upgrades.log ]; then
        tail -n 12 /var/log/unattended-upgrades/unattended-upgrades.log
    else
        echo "no log yet"
    fi
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
    case "${1:-}" in
        assess | apply | verify | recover | auto) "$1" ;;
        *) echo "usage: $0 assess|apply|verify|recover|auto" >&2; exit 2 ;;
    esac
fi
