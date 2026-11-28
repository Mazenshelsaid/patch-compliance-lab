#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

NAME=patch-lab
IMAGE=patch-lab-image

echo "lab-up: building the image (first time takes a few minutes)"
if ! docker build -t "$IMAGE" lab > .build.log 2>&1; then
    tail -n 30 .build.log >&2
    echo "lab-up: image build failed, full log in .build.log" >&2
    exit 1
fi

docker rm -f "$NAME" >/dev/null 2>&1 || true
docker run -d --name "$NAME" --hostname "$NAME" \
    --privileged --cgroupns=host \
    --tmpfs /tmp --tmpfs /run --tmpfs /run/lock \
    -v /sys/fs/cgroup:/sys/fs/cgroup:rw \
    "$IMAGE" >/dev/null

state=
for _ in $(seq 1 60); do
    state=$(docker exec "$NAME" systemctl is-system-running 2>/dev/null || true)
    case $state in running | degraded) break ;; esac
    sleep 1
done
case $state in
    running | degraded) ;;
    *) echo "lab-up: systemd did not come up (state: ${state:-none})" >&2; exit 1 ;;
esac

# keep the daily apt timers quiet until the unattended-upgrades step
docker exec "$NAME" systemctl stop apt-daily.timer apt-daily-upgrade.timer apt-daily.service apt-daily-upgrade.service >/dev/null 2>&1 || true
docker exec "$NAME" systemctl start nginx

echo "lab-up: $NAME is ready (systemd: $state)"
