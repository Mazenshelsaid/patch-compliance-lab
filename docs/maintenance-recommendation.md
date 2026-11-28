# Maintenance recommendation

Based on the lab run. Exact versions and results are in `docs/patch-table.md`
and the numbered outputs next to it.

## Schedule

- Security updates: install within a few days of release. Unattended upgrades
  cover this (see `automatic-updates.md`).
- Other updates: one monthly maintenance window, staging first, then production.
- Run the same flow every window: refresh, list, simulate, write the plan,
  apply, verify.

## Before a window

1. `apt-get update`, `apt list --upgradable`, and a simulated upgrade
   (`apt-get -s upgrade`). Read the proposed changes, not only the count.
2. Take a snapshot or backup of anything stateful.
3. Write the plan: apply, hold or defer for every package, with a reason for
   each hold and a date to review it.

## During a window

- Install only the planned packages (`apt-get install --only-upgrade ...`)
  instead of a blanket upgrade, so the change matches the plan.
- Check package versions, `dpkg --audit`, the service (`systemctl`, a real
  request) and the logs (`/var/log/apt/history.log`, `/var/log/dpkg.log`,
  `journalctl -u <service>`).

## Held-back and deferred packages

- A hold is a decision with an owner and an expiry. In this run `jq` and
  `libjq1` are held to show the mechanism. A held package that carries a
  security fix is a risk, so it needs a short deadline.
- Deferred packages stay pending and go into the next window. Run
  `apt-mark showhold` and `apt list --upgradable` at the start of every window.

## If an update fails

1. `dpkg --audit` shows packages left half-configured. Read `/var/log/dpkg.log`
   and `/var/log/apt/term.log` for the real error.
2. Fix the cause, then `dpkg --configure -a` and `apt-get -f install`.
   `05-recover.txt` shows this for the `labtool` failure.
3. If the cause cannot be fixed quickly, roll back to the previous version with
   `apt-get install <package>=<old version>` (versions are listed by
   `apt-cache policy <package>`), or restore the snapshot.
4. Confirm the service and `dpkg --audit` are clean, then write down what
   happened and what changes in the plan next time.

## Reboots

After kernel, libc or systemd updates, check `/var/run/reboot-required` and
restart services that still use replaced libraries. Schedule the reboot inside
the window. A container shares the host kernel, so kernel updates and reboots
do not apply to this lab.

## What this run showed

- nginx was upgraded and stayed healthy: service active, `nginx -t` clean,
  HTTP 200 before and after.
- `labtool` was failed on purpose and left half-configured. The monitoring
  check flagged it, and the recovery steps fixed it.
- Held and deferred packages stayed at their old versions, as planned.
