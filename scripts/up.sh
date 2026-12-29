#!/usr/bin/env bash
# Creates the two VMs, installs k3s, and deploys vLLM and the chat UI. Safe to run again.
set -euo pipefail
cd "$(dirname "$0")/.."

K3S_VERSION="v1.37.4+k3s1"
SERVER="k3s-server"
WORKER="k3s-worker"
SERVER_MEMORY="${SERVER_MEMORY:-4}"
WORKER_MEMORY="${WORKER_MEMORY:-6}"
UI_PORT="${UI_PORT:-8080}"

# Always use this project's kubeconfig, never the one in ~/.kube.
export KUBECONFIG="$PWD/kubeconfig"

log() { printf '\n==> %s\n' "$*"; }
in_vm() { local vm="$1"; shift; limactl shell --workdir / "$vm" "$@"; }

start_vm() {
  local name="$1" memory="$2"; shift 2
  if limactl list --quiet | grep -qx "$name"; then
    [ "$(limactl list --format '{{.Status}}' "$name")" = "Running" ] || limactl start --tty=false "$name"
  else
    limactl start --tty=false --name="$name" --cpus=4 --memory="$memory" "$@" lima/node.yaml
  fi
}

log "Starting VMs"
start_vm "$SERVER" "$SERVER_MEMORY" \
  --set ".portForwards += [{\"guestPort\": 30080, \"hostPort\": ${UI_PORT}, \"static\": true}]"
start_vm "$WORKER" "$WORKER_MEMORY"

log "Installing k3s server"
in_vm "$SERVER" sudo sh -c "curl -sfL https://get.k3s.io | INSTALL_K3S_VERSION='$K3S_VERSION' sh -s - server \
  --disable traefik --disable servicelb"

log "Joining worker"
TOKEN="$(in_vm "$SERVER" sudo cat /var/lib/rancher/k3s/server/node-token)"
in_vm "$WORKER" sudo sh -c "curl -sfL https://get.k3s.io | INSTALL_K3S_VERSION='$K3S_VERSION' \
  K3S_URL='https://lima-$SERVER.internal:6443' K3S_TOKEN='$TOKEN' sh -s - agent --node-label workload=inference"

log "Writing $KUBECONFIG"
(umask 077; in_vm "$SERVER" sudo cat /etc/rancher/k3s/k3s.yaml > "$KUBECONFIG")

log "Waiting for both nodes"
for _ in $(seq 60); do
  [ "$(kubectl get nodes --no-headers 2>/dev/null | wc -l)" -ge 2 ] && break
  sleep 2
done
kubectl wait --for=condition=Ready node --all --timeout=180s
kubectl get nodes -o wide

log "Deploying vLLM and the UI (the first run downloads the image and the model)"
kubectl apply -k k8s
kubectl -n llm rollout status deployment/chat-ui --timeout=5m
kubectl -n llm rollout status deployment/vllm --timeout=30m

log "Ready at http://localhost:${UI_PORT}"
