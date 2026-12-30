# Kubernetes and Flux

## Cluster

- 3 k3s server nodes (`kube-1/2/3`) with embedded etcd, running as microVMs on `homelab-wsl`.
- Topology (IPs, MACs, gateway, CIDR, node size, bootstrap node) lives in `guests/inventory.nix`; currently `10.0.0.11–13` with `kube-1` initializing the cluster.
- Guest configuration is split into generic `guests/microvm.nix` plumbing and role modules (`guests/k3s.nix`, `guests/k3s-bootstrap.nix`).

## Flux

- `oojhome/k8s` holds the pinned Flux v2.10.2 install (`gotk-components.yaml`), sync objects, and apps under `clusters/homelab/`.
- `oojhome/gitops` pins `k8s` as a non-flake flake input. On every boot, `kube-1` waits for the k3s API, applies the pinned `gotk-components.yaml` with server-side apply, waits for the Flux CRDs, then applies `gotk-sync.yaml`. No manual `kubectl apply` is needed.
- The host bootstrap owns `flux-system`; Flux's root Kustomization only reconciles `clusters/homelab/apps`. There is one owner, so upgrades do not fight over fields.
- Flux watches `oojhome/k8s` `main` and reconciles apps every minute (and on source changes).
- To upgrade Flux, regenerate `gotk-components.yaml` in `k8s`, merge it, then run `just update-k8s` and switch the host (`just bootstrap` or `just switch homelab-wsl`).

## Applications

- OCI images are defined in `oojhome/containers` with Nix (`dockerTools`), built in GitHub Actions, and pushed to GHCR on `main`.
- Kubernetes manifests live in `oojhome/k8s` and reference images by digest.
- `hello` is the verification app: `ghcr.io/oojhome/hello-public@sha256:...`, Deployment + Service in the `hello` namespace.
- Use `kubectl -n hello port-forward svc/hello 8080:80` to test locally.
- Private images are not supported directly by anonymous pulls; the long-term plan is a local Zot registry mirror (GHCR remains the source of truth). For secrets, Flux native SOPS decryption with a separate cluster age key will be added when needed.
- See [Adding an application](adding-an-application.md) for the image → digest → manifests flow.

## Boundaries

- `gitops`: hosts, VMs, k3s, networking, host secrets.
- `containers`: image definitions/source, not image binaries.
- `k8s`: Kubernetes manifests, Flux resources, Kubernetes secrets.
- `docs`: user-facing documentation.
- `iac`: GitHub org settings, rulesets, DNS, external resources.
