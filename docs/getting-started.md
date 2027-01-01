# Getting started

## Prerequisites

- A Linux machine with Nix and flakes enabled.
- SSH access to GitHub for pushing to `oojhome` repositories.
- Your admin SSH key at `~/.ssh/id_ed25519` (also used for SOPS editing).

## Clone and enter the dev shell

Clone `gitops` and the sibling repos side by side under your home directory. `k8s` and `containers` are needed for application work, `docs` for this site, and `iac` when changing organization settings:

```sh
git clone git@github.com:oojhome/gitops.git ~/gitops
git clone git@github.com:oojhome/k8s.git ~/k8s
git clone git@github.com:oojhome/containers.git ~/containers
git clone git@github.com:oojhome/docs.git ~/docs
git clone git@github.com:oojhome/iac.git ~/iac
cd ~/gitops
nix develop
```

Each repository has its own flake and dev shell; `nix develop` inside the relevant repo provides its tools. In `gitops`, the dev shell provides `just`, `nh`, `nixfmt-tree`, `statix`, `deadnix`, `shellcheck`, `cocogitto`, `gh`, `sops`, `age`, `kubectl`, `flux`, and `openssh`. Entering it also installs the git hooks.

## Repositories

- [`gitops`](https://github.com/oojhome/gitops): NixOS configuration for the `homelab-wsl` host and `kube-1/2/3` guests, shared modules, k3s, Flux bootstrap, comin, and secrets.
- [`k8s`](https://github.com/oojhome/k8s): pinned Flux bootstrap manifests, raw Kubernetes app manifests, Kubernetes secrets, and validation flake.
- [`containers`](https://github.com/oojhome/containers): Nix OCI image definitions; CI validates and pushes images to GHCR.
- [`iac`](https://github.com/oojhome/iac): OpenTofu/Terranix for GitHub repositories and rulesets. State is local and unmigrated; Cloudflare DNS and external resources are future work.
- [`docs`](https://github.com/oojhome/docs): this site.
- [`.github`](https://github.com/oojhome/.github): organization profile, community health files, and reusable workflows.

## Common commands

| Command | Purpose |
| --- | --- |
| `just bootstrap` | Switch the host and wait for configured k3s nodes and Flux |
| `just switch` | Manually switch `homelab-wsl` (bootstrap/recovery only; prompts) |
| `just kubeconfig` | Fetch `~/.kube/homelab.yaml` from the configured bootstrap guest (currently `kube-1`) |
| `just status` | Show nodes and Flux status |
| `just ci` | Run `check`, `lint`, and format check used by CI |
| `just check` | Evaluate all NixOS configurations and dev shell |
| `just lint` | Run repository linters |
| `just format` | Format repository files |
| `just format-check` | Check formatting without modifying files |
| `just edit-secrets` | Edit encrypted guest secrets with SOPS |
| `just update` | Update `flake.lock` inputs other than the pinned `k8s` bootstrap snapshot |
| `just update-k8s` | Refresh the pinned `k8s` Flux bootstrap manifests in `flake.lock` |
| `just build <target>` | Build a flake package (for example `openwrt`) |
| `just commits` | Check Conventional Commits on the branch |

Commits follow [Conventional Commits](https://www.conventionalcommits.org/). Changes go through PRs; `main` is protected.

## Hosts

- `homelab-wsl`: the only NixOS host; runs QEMU VMs `kube-1/2/3` for k3s.
- The host has no SOPS secrets; guest secrets decrypt inside the k3s VMs.
- Run host-local commands on `homelab-wsl`, where `/etc/hosts` maps `kube-1/2/3` and the VM bridge `virbr0` exists. `just bootstrap`, `just switch`, `just kubeconfig`, `just status`, and `nixos-rebuild switch --flake .#kube-N --target-host root@10.0.0.11` are intended to run there, not from an unrelated workstation.

## How it fits together

- **NixOS updates and recovery:** comin on the host and guests pulls `gitops` `main`; manual host and guest recovery commands are in [Upgrading](upgrading.md).
- **Cluster and Flux:** `kube-1` deploys Flux from k3s manifests generated from the pinned `k8s` input and Flux reconciles raw manifests under `clusters/homelab/apps`; see [Kubernetes and Flux](kubernetes.md).
- **Applications:** add images in `containers` and raw manifests in `k8s`; see [Adding an application](adding-an-application.md).
- **Secrets:** SOPS/age protects guest secrets and Kubernetes secrets; the host has no SOPS configuration. See [Secrets and backups](secrets-and-backups.md).

There is no self-hosted GitHub Actions runner; all workflows use GitHub-hosted runners because the repositories are public.
