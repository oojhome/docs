# Kubernetes and Flux

Three k3s servers with embedded etcd, `kube-1/2/3`, run as microvm.nix QEMU guests on the bare-metal host `homelab`. Node facts live in `guests/kube-1.nix`, `kube-2.nix`, and `kube-3.nix`; shared guest config is `guests/kube.nix`. The host contract is `modules/microvm-host.nix` and `hosts/homelab/`. Gateway, prefix, and DNS come from `network.nix`. There is no `inventory.nix`, and there is no k3s on the host.

Each guest has the host `/nix/store` mounted read-only via virtiofs, a tmpfs root, and persistent ext4 `/var` (k3s and etcd state) and `/etc` (SSH host keys, machine-id) volumes under `/var/lib/microvms/<name>/`. Only the host runs comin; guests have no comin. Guest memory is capped with `MemoryHigh`, which throttles rather than hard-kills. Resource, MAC, or guest closure changes are staged by a host switch and take effect when the guest is restarted. Use `just rollout-microvms` for health-gated rollouts; see [Upgrading](upgrading.md).

`just kubeconfig` writes `~/.kube/homelab.yaml` using the bootstrap guest from the flake config (currently `kube-1`). It disables SSH host-key checking because guest host keys live in the persistent `/etc` volume and change if that volume is reset; the local isolated bridge is the trust boundary. If you move the bootstrap guest or its IP, update the other guests' `serverAddr` values and re-check kubeconfig output.

```sh
export KUBECONFIG="$HOME/.kube/homelab.yaml"
just status
```

## Flux

`oojhome/k8s` has Flux v2.10.2 (`gotk-components.yaml`, source and kustomize controllers only) and the sync objects under `clusters/homelab/flux-system/`.

Apps are raw YAML under `clusters/homelab/apps`. No `kustomization.yaml`. Flux's Kustomization path is `./clusters/homelab/apps`, so it picks up every YAML under there recursively. `flux-system/` sits outside that path, otherwise Flux would try to manage itself.

`gitops` pins `k8s` as a flake input. `kube-1` applies the pinned manifests through k3s (`gotk-components.yaml` and `gotk-sync.yaml`), and a sops template renders `flux-system/sops-age` as `01-sops-age.yaml`. No manual `kubectl apply`, no bootstrap service.

k3s owns `flux-system`; Flux owns apps. Flux watches the public `k8s` repo over HTTPS and reconciles every minute.

### Upgrading Flux

Regenerate the manifests, merge them in `k8s`, then bump `k8s` in `gitops` (`just update-k8s`). Host comin stages the updated `kube-1` runner; the manifests reach k3s when the guests roll out (`just rollout-microvms`), with no manual `kubectl apply`.

```sh
cd ~/k8s
nix develop --command flux install --export \
  --version=v2.10.2 \
  --components=source-controller,kustomize-controller \
  > clusters/homelab/flux-system/gotk-components.yaml
```

Trimming controllers does not delete old cluster resources. The cleanup list is in the `k8s` README.

## Apps

Images live in `containers`, built with Nix, pushed to GHCR as `:latest` and `:sha-<short>`. Manifests in `k8s` pin `ghcr.io/oojhome/<app>-public:latest@sha256:...`. Renovate handles digests and Actions updates.

`hello` is the smoke-test app. Port-forward it with:

```sh
export KUBECONFIG="$HOME/.kube/homelab.yaml"
kubectl -n hello port-forward svc/hello 8080:80
```

See [Adding an application](adding-an-application.md) and [Secrets and backups](secrets-and-backups.md).

## HA and limits

The three etcd microVMs give control-plane quorum. One guest can restart, drain, or fail while the other two keep etcd and the API available, and odd server counts are required. That is the extent of the HA:

- **The physical host is a single point of failure.** Host reboot, power loss, kernel panic, host disk failure, or a bad host network change takes all three guests down together. Three VMs on one host are not true HA; true HA needs three physical failure domains.
- **The API endpoint is `kube-1`.** Kubeconfig currently points at `kube-1`'s IP. A stable VIP is future work. During a `kube-1` restart, `kubectl` through the default kubeconfig is unavailable until it returns; the rollout checks account for this, and you can point a temporary kubeconfig copy at `kube-2` or `kube-3` if needed.
- **Workloads need to opt in.** A Deployment with one replica does not survive a planned guest restart. For anything that should stay up, use multiple replicas, topology spread across nodes, probes, resource limits, and a PodDisruptionBudget so drains do not take out all replicas at once.
- **Storage is not HA.** `local-path` volumes are node-local, single-host, replicated nowhere, and not backed up. They survive a guest restart because they live on that guest's persistent `/var` volume, but not loss of the guest volume or host disk. Keep stateful apps single-replica and do not treat PVCs as backed up.
- **Etcd snapshots are local.** k3s snapshots live under `/var/lib/rancher/k3s/server/db/snapshots` in the guest `/var` volume. They are not copied off-host and are not a backup. A tested restore runbook is still missing; follow the official k3s docs end-to-end.

## Boundaries

- `gitops`: host, microVMs and their volumes, k3s, networking, Flux bootstrap, host comin, guest secrets, router firmware.
- `containers`: Nix image definitions, not image binaries.
- `k8s`: raw manifests, Flux manifests, Kubernetes secrets.
- `docs`: this site.
- `iac`: GitHub repos/rulesets only. Local state, no destroy, Cloudflare later.
- `.github`: org profile and reusable workflows.
