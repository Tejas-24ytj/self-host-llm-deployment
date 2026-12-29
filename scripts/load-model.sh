#!/usr/bin/env bash
# Downloads the model weights on the Mac and copies them into the cluster's model volume.
# Use it when the download inside the VM is slow. Run up.sh first so the volume exists.
set -euo pipefail
cd "$(dirname "$0")/.."
export KUBECONFIG="$PWD/kubeconfig"

REPO="Qwen/Qwen2.5-0.5B-Instruct"
REVISION="7ae557604adf67be50417f59c2c2f167def9a775" # Same as --revision in k8s/vllm.yaml.
SHA256="fdf756fa7fcbe7404d5c60e26bff1a0c8b8aa1f72ced49e7dd0210fe288fb7fe"
FILE="$HOME/Library/Caches/vllm-model/$SHA256"

check() { [ -f "$FILE" ] && echo "$SHA256  $FILE" | shasum -a 256 -c - >/dev/null 2>&1; }

# Stop here, before touching anything, if vLLM hasn't created its download folder yet.
limactl shell --workdir / k3s-worker sudo sh -c \
  'test -d /var/lib/rancher/k3s/storage/*_llm_model-cache/hub/models--Qwen--Qwen2.5-0.5B-Instruct/blobs' ||
  { echo "vLLM hasn't started downloading yet. Wait until its pod shows Running, then try again." >&2; exit 1; }

mkdir -p "$(dirname "$FILE")"
for _ in $(seq 20); do
  check && break
  curl -fL -C - --speed-limit 10000 --speed-time 60 -o "$FILE" \
    "https://huggingface.co/$REPO/resolve/$REVISION/model.safetensors" || sleep 5
done
check || { echo "Download failed or checksum mismatch. Delete $FILE and retry." >&2; exit 1; }

echo "==> Copying into the model volume"
kubectl -n llm scale deployment/vllm --replicas=0
kubectl -n llm wait --for=delete pod -l app=vllm --timeout=120s
limactl copy "$FILE" k3s-worker:/tmp/model.blob
limactl shell --workdir / k3s-worker sudo sh -c '
  set -e
  blobs=$(echo /var/lib/rancher/k3s/storage/*_llm_model-cache/hub/models--Qwen--Qwen2.5-0.5B-Instruct/blobs)
  test -d "$blobs"
  rm -f "$blobs"/*.incomplete
  mv /tmp/model.blob "$blobs/'"$SHA256"'"
'

echo "==> Starting vLLM"
kubectl -n llm scale deployment/vllm --replicas=1
kubectl -n llm rollout status deployment/vllm --timeout=15m
