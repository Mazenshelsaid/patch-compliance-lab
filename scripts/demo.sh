#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
mkdir -p docs

NAME=patch-lab
STATE=/var/lib/patch-lab

say() { echo "[demo] $*"; }
sanitize() { sed -e "s#${HOME}#~#g" -e 's/\x1b\[[0-9;]*[A-Za-z]//g' -e 's/\r$//'; }

# stage <script> <argument> <output file>
stage() {
    local rc
    set +e
    docker exec "$NAME" "/opt/patch/$1" $2 2>&1 | sanitize | tee "docs/$3"
    rc=${PIPESTATUS[0]}
    set -e
    return "$rc"
}

say "starting the disposable lab"
bash scripts/lab-up.sh

say "1/7 assess: refresh index, list and simulate updates"
stage patchctl.sh assess 01-assess.txt

say "2/7 apply the selected updates"
stage patchctl.sh apply 02-apply.txt

say "3/7 verify state and service health"
stage patchctl.sh verify 03-verify.txt

say "4/7 monitoring check while a package is broken"
stage monitor.sh "" 04-monitor-while-broken.txt || true

say "5/7 recover the failed upgrade"
stage patchctl.sh recover 05-recover.txt

say "6/7 configure automatic security updates"
stage patchctl.sh auto 06-auto-updates.txt

say "7/7 monitoring check after recovery"
stage monitor.sh "" 07-monitor-after.txt || true

docker cp "$NAME:$STATE/patch-table-after-apply.md" docs/patch-table-after-apply.md
docker cp "$NAME:$STATE/patch-table-final.md" docs/patch-table.md
docker cp "$NAME:$STATE/patch-table-final.csv" docs/patch-table.csv

say "done, outputs are in docs/"
say "the lab is still running: docker exec -it $NAME bash   (remove it with scripts/lab-down.sh)"
