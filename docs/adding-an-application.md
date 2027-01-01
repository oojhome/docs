# Adding an application

Getting an app onto the cluster is two steps: build the image in `oojhome/containers`, then add the Kubernetes manifests in `oojhome/k8s`. You only need to touch `gitops` if the app needs something from the host itself, like extra VM capacity or networking.

## Build and push the image

Images are auto-discovered from `containers/images/`. Add `images/<app>.nix` returning a `dockerTools` image named `ghcr.io/oojhome/<app>-public`, and it is exposed automatically as package `.<app>`. There is no default package; build and check the image explicitly:

```sh
cd ~/containers
nix develop
nix build .#<app>
```

On pushes to `main`, CI builds every discovered image and pushes both tags:

```text
ghcr.io/oojhome/<app>-public:latest
ghcr.io/oojhome/<app>-public:sha-<short-sha>
```

The digest is printed in the job log and step summary, for example:

```text
ghcr.io/oojhome/<app>-public@sha256:...
```

Set the GHCR package visibility to public manually after the first push so fresh k3s nodes can pull it without credentials. Private images need an image pull secret or the planned registry mirror.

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

There are no `kustomization.yaml` files and no registration step. Flux reconciles `./clusters/homelab/apps` recursively and discovers all YAML files. Set explicit `metadata.namespace: <app>` on every namespaced resource.

Pin the image to `:latest` with its digest:

```yaml
image: ghcr.io/oojhome/<app>-public:latest@sha256:...
```

Use multiple replicas with topology spread for stateless apps, readiness/liveness probes, resource requests/limits, and a `PodDisruptionBudget` when running more than one replica.

Validate locally before opening the PR:

```sh
cd ~/k8s
nix run .#validate
```

`nix flake check` runs the same validation. Merge to `main`; Flux reconciles within a minute. To force a reconcile:

```sh
flux reconcile kustomization flux-system --with-source
```

Then check:

```sh
just status
kubectl -n <app> get pods -o wide
```

## Secrets

Kubernetes secrets are SOPS/age encrypted in the `k8s` repo. Create a plaintext YAML file ending in `secret.yaml`, then encrypt it in place:

```sh
cd ~/k8s
nix develop --command sops --encrypt --in-place clusters/homelab/apps/<app>/secret.yaml
```

To update an existing encrypted secret, edit it with `sops`, commit and merge, then restart the Deployment because `envFrom` Secret changes do not roll pods automatically:

```sh
nix develop --command sops clusters/homelab/apps/<app>/secret.yaml
nix develop --command kubectl --kubeconfig ~/.kube/homelab.yaml -n <app> rollout restart deployment/<app>
```

The matching age private key is stored as `flux_sops_age_key` in `gitops`'s `secrets/homelab.yaml`, and `kube-1`'s bootstrap service applies it as `flux-system/sops-age` through a sops-nix template for Flux to decrypt secrets. Plaintext secret files never belong in git. Do not commit or print the private key. See [Secrets and backups](secrets-and-backups.md) for recipients, key handling, and recovery.

## Storage and exposure

- `local-path` is the default StorageClass and is single-node only. There is no shared/replicated storage or PVC backup solution yet; keep stateful workloads single-replica with backups until that is chosen.
- Services default to `ClusterIP`; use `kubectl -n <app> port-forward svc/<app> 8080:80` for local access. Ingress hostnames, TLS certificates, and external DNS are not standardized yet.
