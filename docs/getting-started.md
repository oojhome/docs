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

The dev shell provides `just`, `nh`, `nixfmt-tree`, `statix`, `deadnix`, `cocogitto`, `gh`, `deploy-rs`, `sops`, `age`, `kubectl`, `fluxcd`, and `openssh`. Entering it also installs the git hooks.

## Repositories

- [`gitops`](https://github.com/oojhome/gitops) — NixOS host/guest definitions, microVM host, k3s, Flux bootstrap, deploy-rs, host secrets.
- [`k8s`](https://github.com/oojhome/k8s) — Flux bootstrap manifests and Kubernetes app manifests.
- [`containers`](https://github.com/oojhome/containers) — Nix OCI image definitions; CI pushes images to GHCR.
- [`iac`](https://github.com/oojhome/iac) — OpenTofu for GitHub org settings and rulesets.
- [`docs`](https://github.com/oojhome/docs) — this site.

## Common commands

| Command | Purpose |
| --- | --- |
| `just bootstrap` | Switch `homelab-wsl` and wait for nodes, Flux, and `hello` |
| `just kubeconfig` | Fetch `~/.kube/homelab.yaml` from the bootstrap node |
| `just status` | Show nodes, Flux, and `hello` status |
| `just check` | Evaluate all NixOS configurations and dev shell |
| `just lint` | Run `statix` and `deadnix` |
| `just test` | Run `check` + `lint` |
| `just edit-secrets` | Edit encrypted host secrets with SOPS |
| `just switch <host>` | Manually switch the current machine (bootstrap/recovery only; prompts) |
| `just update` | Update `flake.lock` inputs other than the pinned `k8s` bootstrap snapshot |
| `just update-k8s` | Refresh the pinned `k8s` Flux bootstrap manifests in `flake.lock` |
| `just deploy <target>` | Deploy a full VM with `deploy-rs` (currently `ops`) |
| `just commits` | Check Conventional Commits on the branch |

Commits follow [Conventional Commits](https://www.conventionalcommits.org/). Changes go through PRs; `main` is protected.

## Current hosts

- `homelab-wsl` — current NixOS-WSL host; runs the `kube-1`, `kube-2`, and `kube-3` microVMs with k3s, plus the full `ops` QEMU VM at `10.0.0.21`.
- `homelab` — future bare-metal NixOS host (no bare-metal machine exists yet).

Never switch the WSL machine to `homelab`: that removes `/etc/wsl.conf`, systemd-in-WSL, and WSL networking. Use `just bootstrap` or `just switch homelab-wsl`.

## Deployment model

- **NixOS/VM updates:** manual `just switch homelab-wsl` during the WSL phase (prompts for confirmation).
- **k3s and Flux bootstrap:** declarative in `gitops`. `kube-1` applies the flake-pinned Flux manifests automatically on boot; no manual kubectl apply is needed. See [Bootstrapping](bootstrapping.md).
- **Kubernetes apps:** OCI images are built in `containers` and pushed to GHCR; manifests live in `k8s`; Flux running in k3s reconciles `apps` on `main`. See [Kubernetes](kubernetes.md).
- **Flux upgrades:** update `gotk-components.yaml` in `k8s`, then `just update-k8s` and switch the host.
- **Full VM updates:** `ops` has its own writable disk and Nix store and is deployed with `just deploy ops` (`deploy-rs` with magic rollback). Host switches rebuild the base image but do not restart running full VMs; delete `/var/lib/vms/ops/` to reset it from the current base image on next start.

There is no self-hosted GitHub Actions runner: all workflows use GitHub-hosted runners because the repositories are public. Host-side pull-based deployment is planned for bare metal.
