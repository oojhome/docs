# Adding an application

Getting an app onto the cluster is two steps: build the image in `oojhome/containers`, then add the Kubernetes manifests in `oojhome/k8s`. You only need to touch `gitops` if the app needs something from the host itself, like extra VM capacity or networking.

## Build and push the image

Images are auto-discovered from `containers/images/`. Add `images/<app>.nix` where `<app>` matches `[a-z0-9]+(-[a-z0-9]+)*` exactly: lowercase letters and digits separated by single hyphens, with no dots, leading or trailing hyphens, or consecutive hyphens. The file is a function taking `{ pkgs, imageName, imageRepository }` and returning a `dockerTools` image named `imageRepository`:

```nix
{ pkgs, imageName, imageRepository }:
pkgs.dockerTools.buildImage {
  name = imageRepository;
  # ...
}
```

The flake derives `imageRepository` as `ghcr.io/oojhome/<app>-public` from the filename and passes `imageName` as `<app>`. Use `imageRepository` for the image name; the flake checks that the built image name matches it and exposes the image as package `.<app>`. There is no default package; build and check it explicitly. Nix flakes only see git-tracked files, so `git add` the new image file before building or validating; `nix run .#validate` fails if it finds untracked `images/*.nix` files:

```sh
cd ~/containers
git add images/<app>.nix
nix develop
nix build .#<app>
nix flake check
nix run .#validate
```

CI validates the flake before building every discovered image. On pushes to `main`, it pushes both tags:

```text
ghcr.io/oojhome/<app>-public:latest
ghcr.io/oojhome/<app>-public:sha-<short-sha>
```

The digest is printed in the job log and step summary, for example:

```text
ghcr.io/oojhome/<app>-public@sha256:...
```

Set the GHCR package visibility to public manually after the first push so fresh k3s nodes can pull it without credentials. Private images need an image pull secret; no registry mirror is configured.

### Updating images

`oojhome/k8s` has `renovate.json` configured and Renovate is already active. It watches digest-pinned `ghcr.io/oojhome/*` images and opens digest update PRs. Without Renovate, copy the new digest from the containers build into the Deployment by hand and merge a PR.

## Add the manifests to k8s

Create a directory under `clusters/homelab/apps/<app>/` with raw manifests such as:

```text
clusters/homelab/apps/<app>/
  deployment.yaml
  namespace.yaml
  pdb.yaml
  service.yaml
```

Manifests must live inside an app directory under `clusters/homelab/apps/<app>/`, not directly under `clusters/homelab/apps/`. Each app directory must contain a `Namespace` manifest whose `metadata.name` is `<app>`, and every namespaced resource in that directory must set explicit `metadata.namespace: <app>`. Cluster-scoped resources may omit `metadata.namespace`; the allowed kinds are `Namespace`, `CustomResourceDefinition`, `ClusterRole`, `ClusterRoleBinding`, `StorageClass`, `PersistentVolume`, `IngressClass`, and `PriorityClass`.

There are no `kustomization.yaml` files and no registration step; validation rejects kustomization files. Flux reconciles `./clusters/homelab/apps` recursively and applies every YAML file there. See [Kubernetes and Flux](kubernetes.md) for the Flux path and ownership.

Pin the image to `:latest` with its digest:

```yaml
image: ghcr.io/oojhome/<app>-public:latest@sha256:...
```

Use multiple replicas with topology spread for stateless apps, readiness/liveness probes, resource requests/limits, and a `PodDisruptionBudget` when running more than one replica.

Validate locally before opening the PR. `nix run .#validate` validates the working tree including untracked files, while `nix flake check` uses the git-filtered flake source, so `git add` new or deleted files first:

```sh
cd ~/k8s
git add clusters/homelab/apps/<app>
nix run .#validate
nix flake check
```

Merge to `main`; Flux reconciles within a minute. To force a reconcile, export the cluster kubeconfig first:

```sh
export KUBECONFIG="$HOME/.kube/homelab.yaml"
nix develop --command flux reconcile kustomization flux-system --with-source
```

Then check with `kubectl -n <app> get pods -o wide` or `just status` from the `gitops` dev shell. Use `--kubeconfig ~/.kube/homelab.yaml` if `KUBECONFIG` is not exported.

## Secrets

Kubernetes secrets are SOPS/age encrypted in the `k8s` repo and decrypted by Flux. Secret file naming, encryption, updates with a rollout restart, and key handling are documented in [Secrets and backups](secrets-and-backups.md).

## Storage and exposure

- `local-path` is the default StorageClass and is single-node only. Shared or replicated storage and PVC backups are not implemented; keep stateful workloads single-replica and do not rely on PVC backups.
- Services default to `ClusterIP`; with `KUBECONFIG="$HOME/.kube/homelab.yaml"` exported, use `kubectl -n <app> port-forward svc/<app> 8080:80` for local access. Ingress hostnames, TLS certificates, and external DNS are not standardized yet.
