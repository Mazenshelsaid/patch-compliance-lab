#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")"

die() { echo "[setup] error: $*" >&2; exit 1; }

command -v docker >/dev/null || die "docker is not installed"
docker info >/dev/null 2>&1 || die "cannot reach the docker daemon (is it running, is your user in the docker group?)"

chmod +x scripts/*.sh lab/*.sh
bash scripts/demo.sh

echo
echo "[setup] final patch table:"
cat docs/patch-table.md
