# Getting started

You need Nix with flakes, GitHub access, and your admin key at `~/.ssh/id_ed25519`. I keep the repos side by side under `~` and do cluster work from the `gitops` dev shell. The dev shell and channels are Linux-only; the host and guests are NixOS.

```sh
git clone git@github.com:oojhome/gitops.git ~/gitops
git clone git@github.com:oojhome/k8s.git ~/k8s
git clone git@github.com:oojhome/containers.git ~/containers
git clone git@github.com:oojhome/docs.git ~/docs
git clone git@github.com:oojhome/iac.git ~/iac
cd ~/gitops
nix develop
```

Each repo has its own flake. `gitops` gives you `just`, `sops`, `age`, `kubectl`, `flux`, `gh`, and the linters, and installs the git hooks.

Quick repo map: `gitops` is the host, microVMs, k3s, networking, comin, guest secrets, and router firmware; `k8s` is manifests; `containers` is Nix images; `iac` is GitHub repos/rulesets; `docs` is this site. `.github` has org stuff.

## Commands

Run `just --list` for everything. The ones I actually use:

| Command | What it does |
| --- | --- |
| `just switch` | Manually switch `homelab` (bootstrap/recovery only) |
| `just bootstrap` | Switch and wait for nodes and Flux |
| `just kubeconfig` | Grab `~/.kube/homelab.yaml` |
| `just status` | Nodes and Flux |
| `just rollout-microvms` | Health-gated restart of `kube-2`, `kube-3`, `kube-1` |
| `just edit-secrets` | Edit guest secrets |
| `just update` / `just update-k8s` | Bump flake inputs, or just the `k8s` snapshot |
| `just build openwrt` | Build the Xiaomi AX3000T firmware image |
| `just update-router` | Verify checksum and sysupgrade the router over SSH |
| `just ci` | What CI runs |

Commits use Conventional Commits and everything goes through a PR.

## Hosts

There is one physical host, `homelab`, a bare-metal NixOS machine running three microvm.nix QEMU guests (`kube-1/2/3`). It is a pure hypervisor plus host comin controller: k3s only runs inside the guests, and the host has no SOPS secrets. Guests have no comin either; the host stages their runners so there is one reconciler.

Run host-scoped commands (`just switch`, `just bootstrap`, `just rollout-microvms`, `just kubeconfig`, `just status`, guest `nixos-rebuild`, `just update-router`) on `homelab` itself. That is where `/etc/hosts`, the `virbr0` bridge, and the microVM state under `/var/lib/microvms/<name>/` exist.

See [Architecture](architecture.md) for why the setup looks like this, and [Bootstrapping](bootstrapping.md) for a fresh install.

## How it fits together

- **NixOS:** host comin pulls `gitops` `main` on `homelab` and stages updated guest runners. Recovery and rolling restarts are in [Upgrading](upgrading.md).
- **Cluster:** `kube-1` applies Flux from the pinned `k8s` input, then Flux applies raw manifests under `clusters/homelab/apps`. See [Kubernetes and Flux](kubernetes.md).
- **Network:** isolated `virbr0` bridge, host NAT, static guests matched by MAC. See [Networking](networking.md).
- **Apps:** image in `containers`, manifests in `k8s`. See [Adding an application](adding-an-application.md).
- **Secrets:** SOPS/age on the guests, see [Secrets and backups](secrets-and-backups.md).
- **Router:** OpenWrt image and release flow in [Firmware](firmware.md).

All CI runs on GitHub-hosted runners. No self-hosted runner. No Cachix or Attic cache yet; the single host and its guests share one Nix store.
