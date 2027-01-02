# oojhome homelab

A single bare-metal NixOS host (`homelab`) running three microvm.nix QEMU guests (`kube-1/2/3`) that form a k3s cluster with embedded etcd. Host comin reconciles NixOS, Flux reconciles apps, SOPS handles secrets, and Nix builds both container images and router firmware.

- [Getting started](getting-started.md): repos, dev shell, and commands.
- [Architecture](architecture.md): why bare metal, microVMs, host-only comin, and what is deliberately not built yet.
- [Bootstrapping](bootstrapping.md): fresh host install, microVM volumes, fresh cluster keys, kubeconfig.
- [Upgrading](upgrading.md): comin, staged runners, rolling restarts, recovery, reboots, k3s bumps.
- [Kubernetes and Flux](kubernetes.md): cluster layout, Flux ownership, and HA limits.
- [Networking](networking.md): isolated bridge, NAT, MAC-matched static guests, future NetBird constraints.
- [Firmware](firmware.md): Xiaomi AX3000T OpenWrt build, releases, updates, and manual first flash.
- [Adding an application](adding-an-application.md): image plus manifests.
- [Secrets and backups](secrets-and-backups.md): SOPS, k8s secrets, key recovery, backup gaps.

Repo READMEs own quickstart and local commands. This site owns WHY, architecture, runbooks, recovery, secrets, firmware, HA, networking, storage, and future plans. If they disagree, trust the README for local commands and open a PR.

Infra lives in [`oojhome/gitops`](https://github.com/oojhome/gitops).
