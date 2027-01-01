# oojhome homelab

Documentation for the `oojhome` homelab: a NixOS-WSL host running three k3s VMs, with comin pull-based NixOS updates, Flux GitOps, SOPS-managed secrets, and Nix-built OCI images.

## Guides

- [Getting started](getting-started.md): repositories, dev shell, and common commands.
- [Bootstrapping](bootstrapping.md): build a fresh WSL host, VMs, k3s, and Flux.
- [Upgrading](upgrading.md): comin rollouts, manual recovery, reboots, and k3s upgrades.
- [Kubernetes and Flux](kubernetes.md): cluster layout, Flux ownership, bootstrap, and upgrades.
- [Adding an application](adding-an-application.md): build an image and add raw manifests.
- [Secrets and backups](secrets-and-backups.md): SOPS/age, Kubernetes secrets, and recovery.

Infrastructure source lives in [`oojhome/gitops`](https://github.com/oojhome/gitops).
