# Adding an application

Two steps: image in `containers`, manifests in `k8s`. You only touch `gitops` if the app needs host-level stuff.

## Image

Add `images/<app>.nix`. Filename must match `[a-z0-9]+(-[a-z0-9]+)*` (lowercase, single hyphens, no dots).

```nix
{ pkgs, imageName, imageRepository }:
pkgs.dockerTools.buildImage {
  name = imageRepository;
  # ...
}
```

The flake sets `imageRepository` to `ghcr.io/oojhome/<app>-public` and `imageName` to `<app>`. Flakes only see tracked files, so `git add` first.

```sh
cd ~/containers
git add images/<app>.nix
nix develop
nix build .#<app>
nix run .#validate
```

On `main`, CI pushes both tags:

```text
ghcr.io/oojhome/<app>-public:latest
ghcr.io/oojhome/<app>-public:sha-<short-sha>
```

Make the GHCR package public after the first push, or k3s can't pull it. Renovate watches the pinned digest in `k8s` and opens update PRs.

## Manifests

Raw YAML under `clusters/homelab/apps/<app>/`. No `kustomization.yaml`. Every app needs a `Namespace` manifest named `<app>`, and every namespaced resource needs explicit `metadata.namespace: <app>`.

```yaml
image: ghcr.io/oojhome/<app>-public:latest@sha256:...
```

For real apps: multiple replicas with topology spread, probes, resource limits, and a PDB if more than one replica.

```sh
cd ~/k8s
git add clusters/homelab/apps/<app>
nix run .#validate
nix flake check
```

Merge to `main`; Flux applies it within a minute. Force it if you're impatient:

```sh
export KUBECONFIG="$HOME/.kube/homelab.yaml"
nix develop --command flux reconcile kustomization flux-system --with-source
kubectl -n <app> get pods -o wide
```

Secrets: [Secrets and backups](secrets-and-backups.md).

## Storage and exposure

- `local-path` only, single-node. No shared storage, no PVC backups. Keep stateful apps single-replica and don't treat PVCs as backed up.
- Services are ClusterIP. Local access with `kubectl -n <app> port-forward svc/<app> 8080:80`. Ingress/TLS/DNS aren't standardised yet.
