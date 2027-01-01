# Kubernetes and Flux

## Cluster

- 3 k3s server nodes (`kube-1/2/3`) with embedded etcd, running as QEMU VMs on `homelab-wsl`.
- Topology (IPs, MACs, gateway, CIDR, CPU/memory/disk sizes) is explicit in `guests/kube-1.nix`, `guests/kube-2.nix`, and `guests/kube-3.nix`, with shared `modules/vm.nix`; currently `10.0.0.11-13` with `kube-1` initializing the cluster. There is no `inventory.nix`.
- Each kube VM runs `comin` for host-level NixOS updates (`testing-<hostname>` branches use `test`, `main` uses `switch`). See [Upgrading](upgrading.md).
- VM memory is governed by `MemoryHigh`, a soft throttle: guests reclaim or throttle under pressure instead of being hard-killed.

## Flux

- `oojhome/k8s` holds the pinned Flux v2.10.2 install (`gotk-components.yaml`, source and kustomize controllers) and sync objects under `clusters/homelab/flux-system/`.
- Application manifests are raw YAML under `clusters/homelab/apps` with no `kustomization.yaml` files. The Flux Kustomization path is `./clusters/homelab/apps`.
- `k8s` has its own Nix dev shell and flake validation. Run `nix run .#validate` or `nix flake check` before merging; CI runs validation too.
- Flux decrypts SOPS/age Kubernetes secrets using the `flux-system/sops-age` Secret; the matching private key lives in `gitops`'s `secrets/homelab.yaml` (`flux_sops_age_key`) and is applied by `kube-1`'s bootstrap service through a sops-nix template. See [Secrets and backups](secrets-and-backups.md).
- `oojhome/gitops` pins `k8s` as a non-flake flake input. On every boot, `kube-1` waits for the k3s API, applies the pinned `gotk-components.yaml` with server-side apply, waits for the Flux CRDs, then applies `gotk-sync.yaml`. No manual `kubectl apply` is needed.
- The host bootstrap owns `flux-system`; Flux's root Kustomization only reconciles `clusters/homelab/apps`. There is one owner, so upgrades do not fight over fields.
- Flux watches `oojhome/k8s` `main` over HTTPS and reconciles apps every minute and on source changes.
- To upgrade Flux, regenerate `gotk-components.yaml` in `k8s`, merge it, then bump the `k8s` input in `gitops` (`just update-k8s` or `nix flake update k8s`) and merge that. `comin` on `kube-1` applies the updated bootstrap automatically; no host switch is needed.

## Applications

- OCI images are defined in `oojhome/containers` with Nix (`dockerTools`). Images in `images/*.nix` are auto-discovered and built in GitHub Actions. On `main`, CI pushes both `:latest` and `:sha-<short>` tags to GHCR as `ghcr.io/oojhome/<app>-public`.
- Kubernetes manifests live in `oojhome/k8s` and pin images as `ghcr.io/oojhome/<app>-public:latest@sha256:...`. Renovate is already active and updates digest-pinned images and GitHub Actions.
- `hello` is the verification app: Deployment + PDB + Service in the `hello` namespace, with a SOPS-encrypted `hello-config` Secret.
- Use `kubectl -n hello port-forward svc/hello 8080:80` to test locally.
- Private images are not supported directly by anonymous pulls; keep packages public or add an image pull secret / the planned registry mirror later.
- `local-path` is single-node only; shared storage and PVC backups are not set up yet. Ingress/DNS/TLS conventions and monitoring are still open follow-ups.
- See [Adding an application](adding-an-application.md) for the image, manifest, and validation flow, and [Secrets and backups](secrets-and-backups.md) for secret updates.

## Boundaries

- `gitops`: hosts, explicit guest configs, VM configuration, k3s, networking, Flux bootstrap, comin, secrets. There is no deploy-rs or Colmena.
- `containers`: image definitions and source, not image binaries.
- `k8s`: raw Kubernetes manifests, Flux bootstrap manifests, Kubernetes secrets, and validation.
- `docs`: user-facing documentation.
- `iac`: GitHub repository settings and rulesets only. State is local and unmigrated, there is no destroy recipe, and Cloudflare DNS and external resources are future work.
