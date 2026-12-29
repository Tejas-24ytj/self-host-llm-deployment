# Run a small chatbot on your Mac

This project puts a chat page at http://localhost:8080. You type a question and a language model running on your own Mac answers it. No account or API key is needed.

![The chat page answering two questions](docs/chat-ui.png)

The model is tiny, so expect wrong answers. The point is to learn how a model gets deployed on Kubernetes.

## Words you'll see

| Word | What it means here |
| --- | --- |
| Model | The file that produces the answers. This one is `Qwen2.5-0.5B-Instruct`, about 1 GB. |
| vLLM | The program that loads the model and serves it over HTTP. |
| VM | A virtual machine, which is a second computer simulated inside your Mac. |
| Lima | The tool that creates the VMs. Its command is `limactl`. |
| Kubernetes | Software that starts your programs, restarts them if they crash and connects them. |
| k3s | A small version of Kubernetes. |
| Node | One machine in the cluster. Here, each VM is a node. |
| Pod | A running program inside Kubernetes. |
| Service | A fixed name that other pods use to reach a pod. |

## Before you start

You need:

- A Mac with Apple silicon (M1 or newer) and 16 GB of memory. The VMs can use up to 10 GB of it. This was tested on macOS 27.
- About 20 GB of free disk. The finished setup takes about 12 GB.
- [Homebrew](https://brew.sh).
- An internet connection for the first run, which downloads a bit over 3 GB.

## Set it up

1. Open Terminal and go to this project's folder.

2. Install the two tools.

   ```bash
   brew install lima kubectl
   ```

3. Create the cluster and start everything.

   ```bash
   ./scripts/up.sh
   ```

   Lines starting with `==>` show which step it's on. It can sit silent for many minutes while downloading. At 5 MB/s, the downloads alone take about 10 minutes.

4. When you see `Ready at http://localhost:8080`, open that address. A green dot next to the model name means you can ask questions.

If the script ends with an error before that, see [If something goes wrong](#if-something-goes-wrong).

## Stop and start

```bash
./scripts/down.sh            # stop the VMs and free their memory
./scripts/up.sh              # start them again, also after restarting your Mac
./scripts/down.sh --delete   # remove the VMs, including the downloaded model
```

`up.sh` needs internet each time. Offline, start the VMs directly and wait a minute or two.

```bash
limactl start k3s-server && limactl start k3s-worker
```

## Check that it's running

Run these from the project folder. The first line tells `kubectl` which cluster to talk to, and you need it once in every new Terminal window.

```bash
export KUBECONFIG="$PWD/kubeconfig"
kubectl get nodes
kubectl -n llm get pods
```

You should see two nodes marked `Ready`, and two pods with `1/1` under `READY` and `Running` under `STATUS`. `-n llm` means "look in the `llm` namespace", the folder-like group this project uses.

To watch what vLLM is doing, follow its log. Press Ctrl+C to stop watching.

```bash
kubectl -n llm logs deployment/vllm -f
```

## If something goes wrong

**The page says "Model is not reachable yet".** vLLM isn't ready. Run `kubectl -n llm get pods` and look at the `vllm` line.

| What you see | What it means |
| --- | --- |
| `ContainerCreating` | Still downloading the vLLM program. Wait. |
| `Running` and `0/1` | Downloading or loading the model. Wait, or check the log. |
| `Pending` | No node can fit it. Run `kubectl -n llm describe pod -l app=vllm` and read the last lines. |
| `OOMKilled` | It ran out of memory. Lower `--max-model-len` in `k8s/vllm.yaml`, then run `kubectl apply -k k8s`. |

**`up.sh` stopped with a timeout.** It waits 30 minutes for vLLM. The downloads carry on inside the cluster, so run `./scripts/up.sh` again to keep waiting.

**The model download is very slow.** Downloads inside a VM can be much slower than on the Mac itself. Wait until the `vllm` pod shows `Running`, press Ctrl+C if `up.sh` is still waiting, then run this. It downloads on the Mac and copies the file in.

```bash
./scripts/load-model.sh
```

**Port 8080 is already taken.** Find the program using it with `lsof -i :8080` and close it. Or pick another port, which means rebuilding:

```bash
./scripts/down.sh --delete
UI_PORT=9090 ./scripts/up.sh
```

**`kubectl` says it can't connect.** Run the `export KUBECONFIG` line above, then `limactl list`. Both VMs should say `Running`.

**The second node never appears.** Read its log.

```bash
limactl shell k3s-worker sudo journalctl -u k3s-agent -n 50
```

## How it works

```mermaid
flowchart LR
    browser["Your browser"] -->|"localhost:8080"| page["nginx pod<br/>chat page"]
    page -->|"your question"| vllm["vLLM pod<br/>runs the model"]
    vllm --- disk[("disk<br/>model file")]
```

nginx sends the web page to your browser and passes your questions to vLLM. The answer streams back word by word. Only your Mac can open the page, and your messages don't leave it.

There are two VMs. `k3s-server` manages the cluster (4 CPUs, 4 GB). `k3s-worker` runs the model (4 CPUs, 6 GB). The chat page can run on either one.

`up.sh` does this, in order:

1. Creates the two VMs, or starts them if they exist.
2. Installs k3s on the first one and joins the second to it.
3. Saves the cluster password file as `./kubeconfig`. Don't share it. Your `~/.kube/config` is left alone.
4. Deploys vLLM and the chat page from the `k8s` folder.

## What each file does

| File | Purpose |
| --- | --- |
| `scripts/up.sh` | Builds and starts everything |
| `scripts/down.sh` | Stops or deletes the VMs |
| `scripts/load-model.sh` | Backup way to download the model |
| `lima/node.yaml` | Size and operating system of the VMs |
| `k8s/vllm.yaml` | How vLLM runs, including model settings and disk |
| `k8s/ui.yaml` | How the chat page runs |
| `k8s/ui/index.html` | The chat page itself |
| `k8s/ui/default.conf` | Tells nginx where to send questions |
| `k8s/namespace.yaml` | Creates the `llm` namespace |
| `k8s/kustomization.yaml` | Lists what `kubectl apply -k` should apply |

## Change things

After editing anything in `k8s/`, apply it with `kubectl apply -k k8s`.

The main model settings are in `k8s/vllm.yaml`:

| Setting | What it controls |
| --- | --- |
| `--model` and `--revision` | Which model, and which exact version of it |
| `--max-model-len=4096` | How long a question plus answer can be, in tokens (pieces of words) |
| `--max-num-seqs=4` | How many questions it works on at once |
| `--kv-cache-memory-bytes` | Memory for keeping track of the conversation, 512 MB here |

A bigger model needs a bigger worker VM and higher memory limits. `load-model.sh` and the text on the chat page name the current model, so update those too.

To change the VM memory, set it when the VMs are created. `WORKER_MEMORY=8 ./scripts/up.sh` gives the worker 8 GB, and `SERVER_MEMORY` does the same for the server. Existing VMs ignore these, so delete them first.

## Ask the model from Terminal

```bash
curl http://localhost:8080/v1/chat/completions \
  -H 'Content-Type: application/json' \
  -d '{"model":"qwen2.5-0.5b-instruct","messages":[{"role":"user","content":"What is a pod?"}]}'
```

The request format is the same one OpenAI's API uses.

## Don't use this in production

There's no password, no HTTPS and only one copy of each part. The vLLM container also runs with some Linux protections turned off (`seccomp: Unconfined` and `SYS_NICE`), as vLLM's CPU instructions ask.
