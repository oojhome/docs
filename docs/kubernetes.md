# Kubernetes and Flux

## Cluster

- 3 k3s server nodes (`kube-1/2/3`) with embedded etcd, running as QEMU VMs on `homelab-wsl`.
- Topology (IPs, MACs, gateway, CIDR, CPU/memory/disk sizes) lives in `guests/inventory.nix`; currently `10.0.0.11-13` with `kube-1` initializing the cluster.
- Each kube VM runs `comin` for host-level NixOS updates (`testing-<hostname>` branches use `test`, `main` uses `switch`).

## Flux

- `oojhome/k8s` holds the pinned Flux v2.10.2 install (`gotk-components.yaml`), sync objects, and apps under `clusters/homelab/`.
- `k8s` has its own Nix dev shell (`kustomize`, `kubeconform`, `flux`, `sops`, `yq`) and CI validation via `scripts/validate.sh`.
- Flux decrypts SOPS/age Kubernetes secrets using the `flux-system/sops-age` Secret; the matching private key lives in `gitops`'s `secrets/homelab.yaml` (`flux_sops_age_key`) and is applied by `kube-1`'s bootstrap service.
- `oojhome/gitops` pins `k8s` as a non-flake flake input. On every boot, `kube-1` waits for the k3s API, applies the pinned `gotk-components.yaml` with server-side apply, waits for the Flux CRDs, then applies `gotk-sync.yaml`. No manual `kubectl apply` is needed.
- The host bootstrap owns `flux-system`; Flux's root Kustomization only reconciles `clusters/homelab/apps`. There is one owner, so upgrades do not fight over fields.
- Flux watches `oojhome/k8s` `main` and reconciles apps every minute (and on source changes).
- To upgrade Flux, regenerate `gotk-components.yaml` in `k8s`, merge it, then run `just update-k8s` and switch the host (`just bootstrap` or `just switch homelab-wsl`).

## Applications

- OCI images are defined in `oojhome/containers` with Nix (`dockerTools`). Images in `images/*.nix` are auto-discovered, built in GitHub Actions, and pushed to GHCR on `main` as `ghcr.io/oojhome/<name>-public`.
- Kubernetes manifests live in `oojhome/k8s` and reference images by digest. `renovate.json` watches digests once the Renovate GitHub App is installed.
- `hello` is the verification app: `ghcr.io/oojhome/hello-public@sha256:...`, Deployment + PDB + Service in the `hello` namespace, with a SOPS-encrypted `hello-config` Secret.
- Use `kubectl -n hello port-forward svc/hello 8080:80` to test locally.
- Private images are not supported directly by anonymous pulls; use public packages for now or add an image pull secret / the planned Zot mirror later.
- `local-path` is single-node only; shared storage and PVC backups are not set up yet. Ingress/DNS/TLS conventions and monitoring are still open follow-ups.
- See [Adding an application](adding-an-application.md) for the image, digest, and manifests flow and secret encryption.

## Boundaries

- `gitops`: hosts, VMs, k3s, networking, secrets.
- `containers`: image definitions/source, not image binaries.
- `k8s`: Kubernetes manifests, Flux resources, Kubernetes secrets.
- `docs`: user-facing documentation.
- `iac`: GitHub org settings, rulesets, DNS, external resources.
