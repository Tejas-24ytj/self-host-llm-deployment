#!/usr/bin/env bash
# Stops the VMs and keeps their disks. Pass --delete to remove the VMs and everything on them.
set -euo pipefail
cd "$(dirname "$0")/.."

for vm in k3s-worker k3s-server; do
  limactl list --quiet | grep -qx "$vm" || continue
  if [ "${1:-}" = "--delete" ]; then
    limactl delete --force "$vm"
  elif [ "$(limactl list --format '{{.Status}}' "$vm")" = "Running" ]; then
    limactl stop "$vm"
  fi
done
if [ "${1:-}" = "--delete" ]; then rm -f kubeconfig; fi
