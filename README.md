# patch-compliance-lab

Assess and apply pending updates in a disposable Ubuntu 22.04 container, record
what changed, and show how a failed upgrade is recovered. Nothing touches the
host's own packages.

## Run

    bash setup.sh

Needs Docker and a user that can run it. The first run builds the image, which
takes a few minutes. The script then runs seven stages and saves each output in
`docs/`:

1. `01-assess.txt`: refresh the index, list updates, simulate the upgrade, write the plan
2. `02-apply.txt`: apply the plan, hold some packages, show package manager history and service health
3. `03-verify.txt`: package state, held packages, what is still pending
4. `04-monitor-while-broken.txt`: the monitoring check flags the failed package
5. `05-recover.txt`: diagnose and repair the failed upgrade
6. `06-auto-updates.txt`: unattended security updates, timers, log
7. `07-monitor-after.txt`: the monitoring check after recovery

`docs/patch-table.md` (and `.csv`) lists each package with current and
candidate version, source, action taken, and result.

## How the lab works

The image installs nginx, curl, openssl and a few other packages while only the
release pocket is enabled, so they start at their original versions. Then the
`-updates` and `-security` pockets are turned back on, which gives real pending
updates from the Ubuntu archive. The image build fails if nginx has no pending
update.

`labtool` comes from a tiny local repository. Version 1.1 refuses to configure
until `/etc/labtool/ready` exists. It is there only to give the run a failed
upgrade that can be repeated on demand, and it is called out as such in the
output.

`lab/policy.conf` decides what is applied, held, or deferred. Security updates
are always applied unless the package is on the hold list.

## Layout

    lab/Dockerfile        image build
    lab/patchctl.sh       assess, apply, verify, recover, auto
    lab/monitor.sh        health check, exits 1 on problems
    lab/policy.conf       apply and hold lists
    lab/make-labrepo.sh   builds the labtool repository
    scripts/              lab-up, lab-down, demo
    docs/                 outputs, recommendation, automatic updates notes

## Cleanup

    bash scripts/lab-down.sh

## Notes

The container runs with `--privileged` so systemd works. Use this on a
disposable machine only. Kernel updates and reboots do not apply inside a
container, see `docs/automatic-updates.md`.
