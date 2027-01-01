# Getting started

You need Nix with flakes, GitHub access, and your admin key at `~/.ssh/id_ed25519`. I keep the repos side by side under `~` and do cluster stuff from the `gitops` dev shell.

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

Quick repo map: `gitops` is host/VMs/k3s/comin/secrets, `k8s` is manifests, `containers` is Nix images, `iac` is GitHub repos/rulesets, `docs` is this site. `.github` has org stuff.

## Commands

Run `just --list` for everything. The ones I actually use:

| Command | What it does |
| --- | --- |
| `just switch` | Manually switch `homelab-wsl` (bootstrap/recovery only) |
| `just bootstrap` | Switch and wait for nodes and Flux |
| `just kubeconfig` | Grab `~/.kube/homelab.yaml` |
| `just status` | Nodes and Flux |
| `just ci` | What CI runs |
| `just edit-secrets` | Edit guest secrets |
| `just update` / `just update-k8s` | Bump flake inputs, or just the `k8s` snapshot |

Commits use Conventional Commits and everything goes through a PR.

## Hosts

There's one host, `homelab-wsl`, running QEMU VMs `kube-1/2/3`. Host has no SOPS secrets; those live on the k3s guests.

Run `just switch`, `just bootstrap`, `just kubeconfig`, `just status`, and guest `nixos-rebuild` on `homelab-wsl` itself. That's where `/etc/hosts` and the VM bridge exist.

## How it fits together

- **NixOS:** comin pulls `gitops` `main` on the host and guests. Recovery is in [Upgrading](upgrading.md).
- **Cluster:** `kube-1` applies Flux from the pinned `k8s` input, then Flux applies raw manifests under `clusters/homelab/apps`. See [Kubernetes and Flux](kubernetes.md).
- **Apps:** image in `containers`, manifests in `k8s`. See [Adding an application](adding-an-application.md).
- **Secrets:** SOPS/age, see [Secrets and backups](secrets-and-backups.md).

All CI runs on GitHub-hosted runners. No self-hosted runner.
