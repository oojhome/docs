# Kubernetes and Flux

Three k3s servers with embedded etcd: `kube-1/2/3`, running as QEMU VMs on `homelab-wsl`. Node facts live in `guests/kube-1.nix`, `kube-2.nix`, and `kube-3.nix`. Shared guest config is `guests/kube.nix` and `modules/vm.nix`. Gateway, prefix, and DNS come from `network.nix`. No `inventory.nix`.

Each guest runs comin. Memory is capped with `MemoryHigh`, which throttles rather than hard-kills.

`just kubeconfig` writes `~/.kube/homelab.yaml` using the bootstrap guest from the flake config (currently `kube-1`). If you move the bootstrap guest or its IP, update the other guests' `serverAddr` values.

```sh
export KUBECONFIG="$HOME/.kube/homelab.yaml"
just status
```

## Flux

`oojhome/k8s` has Flux v2.10.2 (`gotk-components.yaml`, source + kustomize controllers only) and the sync objects under `clusters/homelab/flux-system/`.

Apps are raw YAML under `clusters/homelab/apps`. No `kustomization.yaml`. Flux's Kustomization path is `./clusters/homelab/apps`, so it picks up every YAML under there recursively. `flux-system/` sits outside that path, otherwise Flux would try to manage itself.

`gitops` pins `k8s` as a flake input. `kube-1` applies the pinned manifests via k3s (`gotk-components.yaml` and `gotk-sync.yaml`), and a sops template renders `flux-system/sops-age` as `01-sops-age.yaml`. No manual `kubectl apply`, no bootstrap service.

k3s owns `flux-system`; Flux owns apps. Flux watches the public `k8s` repo over HTTPS and reconciles every minute.

### Upgrading Flux

Regenerate, merge, then bump `k8s` in `gitops` (`just update-k8s`). `comin` on `kube-1` applies it; no host switch.

```sh
cd ~/k8s
nix develop --command flux install --export \
  --version=v2.10.2 \
  --components=source-controller,kustomize-controller \
  > clusters/homelab/flux-system/gotk-components.yaml
```

Trimming controllers doesn't delete old cluster resources. Cleanup list is in the `k8s` README.

## Apps

Images live in `containers`, built with Nix, pushed to GHCR as `:latest` and `:sha-<short>`. Manifests in `k8s` pin `ghcr.io/oojhome/<app>-public:latest@sha256:...`. Renovate handles digests and Actions updates.

`hello` is the smoke-test app. Port-forward it with:

```sh
export KUBECONFIG="$HOME/.kube/homelab.yaml"
kubectl -n hello port-forward svc/hello 8080:80
```

See [Adding an application](adding-an-application.md) and [Secrets and backups](secrets-and-backups.md).

## Boundaries

- `gitops`: machines, VMs, k3s, networking, Flux bootstrap, comin, guest secrets.
- `containers`: Nix image definitions, not image binaries.
- `k8s`: raw manifests, Flux manifests, Kubernetes secrets.
- `docs`: this site.
- `iac`: GitHub repos/rulesets only. Local state, no destroy, Cloudflare later.
- `.github`: org profile and reusable workflows.
