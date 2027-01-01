# Kubernetes and Flux

## Cluster

- 3 k3s server nodes (`kube-1/2/3`) with embedded etcd, running as QEMU VMs on `homelab-wsl`.
- Topology (IPs, MACs, gateway, CIDR, CPU/memory/disk sizes) is explicit in `guests/kube-1.nix`, `guests/kube-2.nix`, and `guests/kube-3.nix`, with shared `modules/vm.nix`; currently `10.0.0.11-13` with `kube-1` initializing the cluster. There is no `inventory.nix`.
- Each kube VM runs `comin` for NixOS updates. See [Upgrading](upgrading.md).
- VM memory is governed by `MemoryHigh`, a soft throttle: guests reclaim or throttle under pressure instead of being hard-killed.

## Flux

- `oojhome/k8s` holds the pinned Flux v2.10.2 install (`gotk-components.yaml`, source and kustomize controllers) and sync objects under `clusters/homelab/flux-system/`.
- Application manifests are raw YAML under `clusters/homelab/apps` with no `kustomization.yaml` files. The Flux Kustomization path is `./clusters/homelab/apps`.
- `k8s` has its own Nix dev shell and flake validation. Run `nix run .#validate` or `nix flake check` before merging; CI runs validation too.
- `oojhome/gitops` pins `k8s` as a non-flake flake input. On every boot, `kube-1`'s k3s bootstrap waits for the API, applies the pinned `gotk-components.yaml` with server-side apply, waits for the Flux CRDs, then applies `gotk-sync.yaml`. No manual `kubectl apply` is needed.
- The bootstrap also applies `flux-system/sops-age` through a sops-nix template from the SOPS-managed `flux_sops_age_key`. Flux decrypts encrypted Kubernetes secrets with `decryption.provider: sops`. See [Secrets and backups](secrets-and-backups.md) for key handling.
- The host bootstrap owns `flux-system` and re-applies it on boot, which heals partial installs. Flux's root Kustomization only reconciles `./clusters/homelab/apps`, so there is one owner and no field-manager fighting.
- Flux watches the public `k8s` repo over HTTPS (no deploy key or GitHub App) and reconciles apps every minute and on source changes.
- To upgrade Flux, regenerate `gotk-components.yaml` in `k8s` and merge it, then bump the `k8s` input in `gitops` (`just update-k8s` or `nix flake update k8s`) and merge that. `comin` on `kube-1` applies the updated bootstrap automatically; no host switch is needed.

## Applications

- Images are defined in `oojhome/containers` with Nix (`dockerTools`), built in GitHub Actions, and pushed to GHCR as both `:latest` and `:sha-<short>` tags.
- Manifests live in `oojhome/k8s` and pin images as `ghcr.io/oojhome/<app>-public:latest@sha256:...`. Renovate is already active and updates digest-pinned images and GitHub Actions.
- `hello` is the verification app: Deployment + PDB + Service in the `hello` namespace, with a SOPS-encrypted `hello-config` Secret. Test locally with `kubectl -n hello port-forward svc/hello 8080:80`.
- See [Adding an application](adding-an-application.md) for the image, manifest, validation, storage, and exposure workflow. See [Secrets and backups](secrets-and-backups.md) for secret creation and updates.

## Boundaries

- `gitops`: hosts, explicit guest configs, VM configuration, k3s, networking, Flux bootstrap, comin, secrets. There is no deploy-rs or Colmena.
- `containers`: image definitions and source, not image binaries.
- `k8s`: raw Kubernetes manifests, Flux bootstrap manifests, Kubernetes secrets, and validation.
- `docs`: user-facing documentation.
- `iac`: GitHub repository settings and rulesets only. State is local and unmigrated, there is no destroy recipe, and Cloudflare DNS and external resources are future work.
