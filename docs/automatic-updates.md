# Automatic security updates

## Configuration

`unattended-upgrades` is configured in the lab by two files:

- `/etc/apt/apt.conf.d/20auto-upgrades` refreshes the package lists daily,
  downloads upgrades, and runs unattended-upgrade daily.
- `/etc/apt/apt.conf.d/52lab-unattended-upgrades` blacklists `jq` and `libjq1`
  (the held packages), removes unused dependencies, and turns automatic
  reboot off.

The allowed origins come from the stock `50unattended-upgrades` file, which
covers the release and `-security` pockets but not `-updates`. So only
security fixes install by themselves, and everything else waits for the
maintenance window.

`06-auto-updates.txt` shows the effective settings, a dry run, a real run, the
timers and the log.

## Monitoring failures

- Log: `/var/log/unattended-upgrades/unattended-upgrades.log` records every
  run, the packages upgraded and any error. `dpkg` errors also land in
  `/var/log/dpkg.log`.
- Journal: `journalctl -u apt-daily-upgrade.service` and
  `journalctl -u apt-daily.service`.
- Timers: `systemctl list-timers 'apt-daily*'` should show a next run.
- Packages: `dpkg --audit` should print nothing. A half-configured package
  means an upgrade failed.
- Pending security updates: `apt list --upgradable | grep -- -security` should
  be empty shortly after the daily run.
- `lab/monitor.sh` combines these checks and exits non-zero when something is
  wrong, so a cron job or a monitoring agent can alert on it.
  `04-monitor-while-broken.txt` and `07-monitor-after.txt` show it failing and
  then passing. On a real server, set `Unattended-Upgrade::Mail` to get a mail
  after each run, or ship the log to a central place.

## Monitoring reboots

- Automatic reboot is off here (`Automatic-Reboot "false"`), so nothing
  restarts the machine by surprise.
- Updates that need a reboot create `/var/run/reboot-required`, and the package
  names go to `/var/run/reboot-required.pkgs`. The monitor reports this as a
  failure so it does not sit unnoticed.
- To restart only services after library updates, use `needrestart`, or check
  for processes mapping deleted libraries as the lab scripts do.
- On production, either reboot in the maintenance window, or enable
  `Automatic-Reboot` together with `Automatic-Reboot-Time` for a quiet hour,
  and only on hosts that can tolerate it.
- A container shares the host kernel, so this lab never needs a reboot. Kernel
  updates only matter on a real VM or server.
