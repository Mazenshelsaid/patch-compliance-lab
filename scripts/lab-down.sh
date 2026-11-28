#!/usr/bin/env bash
set -euo pipefail

docker rm -f patch-lab >/dev/null 2>&1 || true
echo "patch-lab container removed"
