# Kubernetes and Flux

## Cluster

- 3 k3s server nodes (`kube-1/2/3`) with embedded etcd, running as microVMs on `homelab-wsl`.
- Static IPs `10.0.0.11`, `10.0.0.12`, `10.0.0.13`.
- `kube-1` initializes the cluster; `kube-2/3` join `https://10.0.0.11:6443`.

## Flux

- `oojhome/k8s` holds the pinned Flux v2.10.2 install (`gotk-components.yaml`), sync objects, and apps under `clusters/homelab/`.
- Bootstrap is a one-time `kubectl apply` (see [Bootstrapping](bootstrapping.md#host-setup)).
- Flux reconciles `clusters/homelab` on `main` every 10 minutes (and on source changes).

## Applications

- OCI images are defined in `oojhome/containers` with Nix (`dockerTools`), built in GitHub Actions, and pushed to GHCR on `main`.
- Kubernetes manifests live in `oojhome/k8s` and reference images by digest.
- `hello` is the verification app: `ghcr.io/oojhome/hello-public@sha256:...`, Deployment + Service in the `hello` namespace.
- Use `kubectl -n hello port-forward svc/hello 8080:80` to test locally.
- Private images are not supported directly by anonymous pulls; the long-term plan is a local Zot registry mirror (GHCR remains the source of truth). For secrets, Flux native SOPS decryption with a separate cluster age key will be added when needed.

## Boundaries

- `gitops`: hosts, VMs, k3s, networking, host secrets.
- `containers`: image definitions/source, not image binaries.
- `k8s`: Kubernetes manifests, Flux resources, Kubernetes secrets.
- `docs`: user-facing documentation.
- `iac`: GitHub org settings, rulesets, DNS, external resources.
