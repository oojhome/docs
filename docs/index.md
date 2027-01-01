# oojhome homelab

A NixOS-WSL box running three k3s VMs. NixOS updates come from comin, apps from Flux, secrets from SOPS, and images are built with Nix.

- [Getting started](getting-started.md): repos, dev shell, and commands.
- [Bootstrapping](bootstrapping.md): fresh WSL host, VM keys, kubeconfig.
- [Upgrading](upgrading.md): comin, recovery, reboots, k3s bumps.
- [Kubernetes and Flux](kubernetes.md): cluster layout and Flux ownership.
- [Adding an application](adding-an-application.md): image plus manifests.
- [Secrets and backups](secrets-and-backups.md): SOPS, k8s secrets, key recovery.

Repo READMEs own local layout and commands. This site owns the cross-repo runbooks. If they disagree, trust the README for local stuff and open a PR.

Infra lives in [`oojhome/gitops`](https://github.com/oojhome/gitops).
