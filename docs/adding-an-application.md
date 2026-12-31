# Adding an application

Getting an app onto the cluster is two steps: build the image in `oojhome/containers`, then add the Kubernetes manifests in `oojhome/k8s`. You only need to touch `gitops` if the app needs something from the host itself, like extra storage or a host secret.

## Build and push the image

Images are auto-discovered from `containers/images/`. Add `images/<app>.nix` returning a `dockerTools` image named `ghcr.io/oojhome/<app>-public`, and it is exposed automatically as package `.<app>`. Check it builds locally first:

```sh
cd ~/containers
nix develop
nix build .#<app>
```

On pushes to `main`, CI builds every discovered image and pushes:

```text
ghcr.io/oojhome/<app>-public:sha-<short-sha>
```

The digest is printed in the job log and step summary, for example:

```text
ghcr.io/oojhome/<app>-public@sha256:...
```

The package must be public so fresh k3s nodes can pull it without credentials. Private images need an image pull secret or the planned registry mirror.

### Updating images

`oojhome/k8s` has `renovate.json` configured to watch digest-pinned `ghcr.io/oojhome/*` images. Install the Renovate GitHub App on the `k8s` repository to get automatic digest update PRs; without Renovate, copy the new digest from the containers build into the Deployment by hand and merge a PR.

## Add the manifests to k8s

Create a directory under `clusters/homelab/apps/<app>/` with typically:

```text
clusters/homelab/apps/<app>/
  deployment.yaml
  kustomization.yaml
  namespace.yaml
  pdb.yaml
  service.yaml
```

Pin the image to the digest:

```yaml
image: ghcr.io/oojhome/<app>-public@sha256:...
```

Use multiple replicas with topology spread for stateless apps, readiness/liveness probes, resource requests/limits, and a `PodDisruptionBudget` when running more than one replica. Add the app to `clusters/homelab/apps/kustomization.yaml`:

```yaml
resources:
  - ./hello
  - ./<app>
```

Validate locally before opening the PR:

```sh
cd ~/k8s
nix develop
scripts/validate.sh
```

CI runs the same validation. Merge to `main`; Flux reconciles within a minute. To force a reconcile:

```sh
flux reconcile kustomization flux-system --with-source
```

Then check:

```sh
just status
kubectl -n <app> get pods -o wide
```

## Secrets

Kubernetes secrets are SOPS/age encrypted in this repo. Write a plaintext YAML file ending in `secret.yaml`, then encrypt it in place:

```sh
nix develop --command sops --encrypt --in-place clusters/homelab/apps/<app>/secret.yaml
```

The matching age private key is stored as `flux_sops_age_key` in `gitops`'s `secrets/homelab.yaml`, and `kube-1`'s bootstrap service applies it as `flux-system/sops-age` for Flux to decrypt secrets. Plaintext secret files never belong in git. Do not commit or print the private key.

## Storage and exposure

- `local-path` is the default StorageClass and is single-node only. There is no shared/replicated storage or PVC backup solution yet; keep stateful workloads single-replica with backups until that is chosen.
- Services default to `ClusterIP`; use `kubectl -n <app> port-forward svc/<app> 8080:80` for local access. Ingress hostnames, TLS certificates, and external DNS are not standardized yet.
