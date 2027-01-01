# Getting started

## Prerequisites

- A Linux machine with Nix and flakes enabled.
- SSH access to GitHub for pushing to `oojhome` repositories.
- Your admin SSH key at `~/.ssh/id_ed25519` (also used for SOPS editing).

## Clone and enter the dev shell

```sh
git clone git@github.com:oojhome/gitops.git ~/gitops
cd ~/gitops
nix develop
```

The dev shell provides `just`, `nh`, `nixfmt-tree`, `statix`, `deadnix`, `shellcheck`, `cocogitto`, `gh`, `sops`, `age`, `kubectl`, `flux`, and `openssh`. Entering it also installs the git hooks.

## Repositories

- [`gitops`](https://github.com/oojhome/gitops): NixOS configuration for the `homelab-wsl` host and `kube-1/2/3` guests, shared modules, k3s, Flux bootstrap, comin, and secrets.
- [`k8s`](https://github.com/oojhome/k8s): pinned Flux bootstrap manifests, raw Kubernetes app manifests, Kubernetes secrets, and validation flake.
- [`containers`](https://github.com/oojhome/containers): Nix OCI image definitions; CI pushes images to GHCR.
- [`iac`](https://github.com/oojhome/iac): OpenTofu/Terranix for GitHub repositories and rulesets. State is local and unmigrated; Cloudflare DNS and external resources are future work.
- [`docs`](https://github.com/oojhome/docs): this site.

## Common commands

| Command | Purpose |
| --- | --- |
| `just bootstrap` | Switch `homelab-wsl` and wait for k3s nodes, Flux, and `hello` |
| `just switch homelab-wsl` | Manually switch the host (bootstrap/recovery only; prompts) |
| `just kubeconfig` | Fetch `~/.kube/homelab.yaml` from `kube-1` |
| `just status` | Show nodes, Flux, and `hello` status |
| `just ci` | Run the checks used by CI |
| `just check` | Evaluate all NixOS configurations and dev shell |
| `just lint` | Run repository linters |
| `just format` | Format repository files |
| `just edit-secrets` | Edit encrypted guest secrets with SOPS |
| `just update` | Update `flake.lock` inputs other than the pinned `k8s` bootstrap snapshot |
| `just update-k8s` | Refresh the pinned `k8s` Flux bootstrap manifests in `flake.lock` |
| `just build <target>` | Build a flake package (for example `openwrt`) |
| `just commits` | Check Conventional Commits on the branch |

Commits follow [Conventional Commits](https://www.conventionalcommits.org/). Changes go through PRs; `main` is protected.

## Hosts

- `homelab-wsl`: the only NixOS host; runs QEMU VMs `kube-1/2/3` for k3s.
- The host has no SOPS secrets; guest secrets decrypt inside the k3s VMs.

## Deployment model

- **NixOS updates:** `comin` runs on the host and all kube VMs, polling `gitops` `main` every 60 seconds and activating its `nixosConfigurations.<hostname>`. See [Upgrading](upgrading.md).
- **Manual recovery:** use `just switch homelab-wsl` or `just bootstrap` for the host, and `nixos-rebuild switch --flake .#kube-N --target-host root@10.0.0.11` for a guest. See [Upgrading](upgrading.md).
- **k3s and Flux:** `kube-1` bootstraps Flux from the flake-pinned `k8s` input on boot. Flux reconciles raw manifests under `clusters/homelab/apps`. See [Kubernetes and Flux](kubernetes.md).
- **Kubernetes apps:** images are built in `containers` and pushed to GHCR; manifests live in `k8s`. See [Adding an application](adding-an-application.md).
- **Flux upgrades:** merge the updated manifests in `k8s`, then bump the `k8s` input in `gitops`; `comin` on `kube-1` applies it without a host switch. See [Kubernetes and Flux](kubernetes.md).

There is no self-hosted GitHub Actions runner; all workflows use GitHub-hosted runners because the repositories are public.
