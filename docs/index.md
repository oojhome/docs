# oojhome homelab

Documentation for the `oojhome` homelab infrastructure.

- [Getting started](getting-started.md) — clone the repo and enter the dev shell.
- [Bootstrapping the WSL cluster](bootstrapping.md) — bring up the microVMs, k3s, and Flux.
- [Kubernetes and Flux](kubernetes.md) — cluster layout, apps, and repository boundaries.
- [Adding an application](adding-an-application.md) — build an image and get Flux to deploy it.
- [Secrets and backups](secrets-and-backups.md) — SOPS/age identities, encrypted secrets, and recovery.

Infrastructure source lives in [`oojhome/gitops`](https://github.com/oojhome/gitops).
