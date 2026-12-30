# Adding an application

Getting an app onto the cluster is two steps right now: build the image in `oojhome/containers`, then add the Kubernetes manifests in `oojhome/k8s`. You only need to touch `gitops` if the app needs something from the host itself, like a dedicated VM, extra storage or a host secret.

## Build and push the image

Images are Nix expressions in `containers/images/`. Add a file for the app, expose it as a package in `containers/flake.nix`, and check it builds locally first:

```sh
nix build .#<app>
```

The CI workflow in `containers/.github/workflows/build.yml` is still written for `hello` only, so I'd just copy the `hello` job for a new image. On pushes to `main` it pushes a short-SHA tag to GHCR and prints the digest, something like:

```text
Pushed ghcr.io/oojhome/<image>@sha256:...
```

Grab the digest from the Actions log, you'll need it in a minute. The package has to be public too, otherwise the k3s nodes can't pull it without credentials. Private images aren't wired up yet; that needs a pull secret or the planned Zot mirror.

## Add the manifests to k8s

Create a directory under `clusters/homelab/apps/<app>/` for the app's manifests. For a small service that's usually a namespace, Deployment, Service and a `kustomization.yaml`:

```text
clusters/homelab/apps/<app>/
  deployment.yaml
  kustomization.yaml
  namespace.yaml
  service.yaml
```

Pin the image to the digest from the build, not a mutable tag:

```yaml
image: ghcr.io/oojhome/<image>@sha256:...
```

Then add the app to `clusters/homelab/apps/kustomization.yaml`:

```yaml
resources:
  - ./hello
  - ./<app>
```

Open a PR and merge it. Flux watches `main` and reconciles `apps` every minute (and on source changes), so it'll pick the app up on its own. There's no `kubectl apply` step.

If you don't feel like waiting, force a reconcile:

```sh
flux reconcile kustomization flux-system --with-source
```

Then check it actually came up:

```sh
just status
kubectl -n <app> get pods -o wide
```

## Updating an image

Change the image in `containers`, merge it, and copy the new digest from the workflow log into the Deployment in `k8s`. Merge that change and Flux will roll out the new pods.

There's no digest bot or Renovate config yet, and Flux won't notice a new tag on its own because the Deployments pin digests. So updating an existing app is still a two-PR loop for now.
