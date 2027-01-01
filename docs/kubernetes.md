# Kubernetes and Flux

## Cluster

- 3 k3s server nodes (`kube-1/2/3`) with embedded etcd, running as QEMU VMs on `homelab-wsl`.
- Topology is explicit in `guests/kube-1.nix`, `guests/kube-2.nix`, and `guests/kube-3.nix`, with shared guest configuration in `guests/kube.nix` and `modules/vm.nix`; currently `10.0.0.11-13` with `kube-1` initializing the cluster. Shared gateway, prefix length, and DNS come from top-level `network.nix`, imported by both `modules/vm.nix` and `modules/vm-host.nix`; per-guest network options are only IP and MAC, alongside vCPU, memory, disk, CPU quota, and `memoryHigh`. There is no `inventory.nix`.
- Each kube VM runs `comin` for NixOS updates. See [Upgrading](upgrading.md).
- VM memory is governed by `MemoryHigh`, a soft throttle: guests reclaim or throttle under pressure instead of being hard-killed.
- `just kubeconfig` resolves the bootstrap guest (the `homelab.guests` entry with `services.k3s.clusterInit = true`, currently `kube-1`) and its `homelab.vm.ip` from the flake configuration, then writes `~/.kube/homelab.yaml`. Changing the bootstrap guest or its IP still requires updating the other guests' explicit `serverAddr` values. Export `KUBECONFIG="$HOME/.kube/homelab.yaml"` or pass `--kubeconfig ~/.kube/homelab.yaml` to `kubectl` and Flux commands. `just status` shows nodes and Flux status. `just bootstrap` derives the expected Ready node count from `homelab.guests` (currently 3); see [Bootstrapping](bootstrapping.md) before changing the guest count.

## Flux

- `oojhome/k8s` holds the pinned Flux v2.10.2 install (`gotk-components.yaml`, source and kustomize controllers) and sync objects under `clusters/homelab/flux-system/`.
- Application manifests are raw YAML under `clusters/homelab/apps` with no `kustomization.yaml` files. The Flux Kustomization path is `./clusters/homelab/apps`.
- `k8s` has its own Nix dev shell and flake validation. Run `nix run .#validate` or `nix flake check` before merging; CI runs validation too.
- `oojhome/gitops` pins `k8s` as a non-flake flake input. `kube-1` deploys the pinned Flux manifests declaratively through k3s manifests (`services.k3s.manifests` for `gotk-components.yaml` and `gotk-sync.yaml`). There is no guest-side Flux bootstrap script or systemd bootstrap service, and no manual `kubectl apply` is needed; the repository's `scripts/bootstrap.sh` is only the operator helper behind `just bootstrap`.
- A sops-nix template renders `flux-system/sops-age` from the SOPS-managed `flux_sops_age_key` as `01-sops-age.yaml` between the components and sync manifests, so Flux can decrypt Kubernetes secrets. Flux uses `decryption.provider: sops`. See [Secrets and backups](secrets-and-backups.md) for key handling.
- The k3s manifests own `flux-system` and are re-applied on boot, which heals partial installs. Flux's root Kustomization only reconciles `./clusters/homelab/apps`, so there is one owner and no field-manager fighting.
- Flux watches the public `k8s` repo over HTTPS (no deploy key or GitHub App) and reconciles apps every minute and on source changes.

### Upgrading Flux

Update both the Flux version and the generated files in `clusters/homelab/flux-system/` (`gotk-components.yaml`, plus `gotk-sync.yaml` if the release changes the sync objects). Regenerate the components with:

```sh
cd ~/k8s
nix develop --command flux install --export \
  --version=v2.10.2 \
  --components=source-controller,kustomize-controller \
  > clusters/homelab/flux-system/gotk-components.yaml
```

Replace `v2.10.2` with the target version and verify the `# Flux Version:` and `# Components:` header comments in the generated file. Commit and merge the `k8s` PR, then bump the `k8s` input in `gitops` (`just update-k8s` or `nix flake update k8s`) and merge that PR. `comin` on `kube-1` applies the updated pinned manifests automatically; no host switch is needed.

Trimming controllers from `gotk-components.yaml` does not prune resources that were previously installed. After removing controllers, delete their old Deployments, ServiceAccounts, Services, and CRDs manually (or add explicit pruning in `gitops`). See [Trimming Flux controllers](https://github.com/oojhome/k8s#trimming-flux-controllers) in the `k8s` README for the cleanup list and stale RBAC notes.

## Applications

- Images are defined in `oojhome/containers` with Nix (`dockerTools`), validated and built in GitHub Actions, and pushed to GHCR as both `:latest` and `:sha-<short>` tags.
- Manifests live in `oojhome/k8s` and pin images as `ghcr.io/oojhome/<app>-public:latest@sha256:...`. Renovate is already active and updates digest-pinned images and GitHub Actions.
- `hello` is the verification app: Deployment + PDB + Service in the `hello` namespace, with a SOPS-encrypted `hello-config` Secret. Test locally with `export KUBECONFIG="$HOME/.kube/homelab.yaml"` followed by `kubectl -n hello port-forward svc/hello 8080:80`.
- See [Adding an application](adding-an-application.md) for the image, manifest, validation, storage, and exposure workflow. See [Secrets and backups](secrets-and-backups.md) for secret creation and updates.

## Boundaries

- `gitops`: hosts, explicit guest configs, VM configuration, k3s, networking, Flux bootstrap, comin, secrets. There is no deploy-rs or Colmena.
- `containers`: image definitions and source, not image binaries.
- `k8s`: raw Kubernetes manifests, Flux bootstrap manifests, Kubernetes secrets, and validation.
- `docs`: user-facing documentation.
- `iac`: GitHub repository settings and rulesets only, covering repositories including `.github`. State is local and unmigrated, there is no destroy recipe, and Cloudflare DNS and external resources are future work.
- `.github`: organization profile, community health files, and reusable workflows.
