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

The dev shell provides `just`, `nh`, `nixfmt-tree`, `statix`, `deadnix`, `shellcheck`, `cocogitto`, `gh`, `deploy-rs`, `sops`, `age`, `kubectl`, `fluxcd`, and `openssh`. Entering it also installs the git hooks.

## Repositories

- [`gitops`](https://github.com/oojhome/gitops) — NixOS host/VM definitions, QEMU VM host, k3s, Flux bootstrap, comin, deploy-rs break-glass, secrets.
- [`k8s`](https://github.com/oojhome/k8s) — Flux bootstrap manifests and Kubernetes app manifests.
- [`containers`](https://github.com/oojhome/containers) — Nix OCI image definitions; CI pushes images to GHCR.
- [`iac`](https://github.com/oojhome/iac) — OpenTofu for GitHub org settings and rulesets.
- [`docs`](https://github.com/oojhome/docs) — this site.

## Common commands

| Command | Purpose |
| --- | --- |
| `just bootstrap` | Switch `homelab-wsl` and wait for k3s nodes, Flux, and `hello` |
| `just kubeconfig` | Fetch `~/.kube/homelab.yaml` from the bootstrap node |
| `just status` | Show nodes, Flux, and `hello` status |
| `just check` | Evaluate all NixOS configurations and dev shell |
| `just lint` | Run `statix`, `deadnix`, and `shellcheck` |
| `just test` | Run `check` + `lint` |
| `just edit-secrets` | Edit encrypted secrets with SOPS |
| `just switch <host>` | Manually switch the current machine (bootstrap/recovery only; prompts) |
| `just update` | Update `flake.lock` inputs other than the pinned `k8s` bootstrap snapshot |
| `just update-k8s` | Refresh the pinned `k8s` Flux bootstrap manifests in `flake.lock` |
| `just deploy <target>` | Manual break-glass VM deploy with `deploy-rs` (e.g. `just deploy kube-1`) |
| `just commits` | Check Conventional Commits on the branch |

Commits follow [Conventional Commits](https://www.conventionalcommits.org/). Changes go through PRs; `main` is protected.

## Current hosts

- `homelab-wsl` — current NixOS-WSL host; runs QEMU VMs `kube-1/2/3` for k3s.
- `homelab` — future bare-metal NixOS host (no bare-metal machine exists yet).

Never switch the WSL machine to `homelab`: that removes `/etc/wsl.conf`, systemd-in-WSL, and WSL networking. Use `just bootstrap` or `just switch homelab-wsl`.

## Deployment model

- **NixOS updates:** `comin` runs on the host and all kube VMs, polling `gitops` `main` every 60s and activating its `nixosConfigurations.<hostname>`. Risky changes can be pushed to `testing-<hostname>` branches first; those use `test` and leave the bootloader unchanged so a reboot returns to the previous generation.
- **Host bootstrap/recovery:** `just switch homelab-wsl` remains the guarded manual switch. Existing VMs need one manual `just deploy kube-*` to install comin; fresh VM base images already include it.
- **Break-glass deploys:** `just deploy kube-1/2/3` use `deploy-rs` with magic rollback. Kernel/bootloader updates need a controlled reboot of the VM.
- **Comin rollback status:** comin does not yet auto-rollback on post-deploy failure. Recover via a follow-up commit, console/boot menu, or manual generation switch.
- **k3s and Flux bootstrap:** declarative in `gitops`. `kube-1` applies the flake-pinned Flux manifests automatically on boot; no manual kubectl apply is needed. See [Bootstrapping](bootstrapping.md).
- **Kubernetes apps:** OCI images are built in `containers` and pushed to GHCR; manifests live in `k8s`; Flux running in k3s reconciles `apps` on `main`. See [Kubernetes](kubernetes.md).
- **Flux upgrades:** update `gotk-components.yaml` in `k8s`, then `just update-k8s` and switch the host.

There is no self-hosted GitHub Actions runner: all workflows use GitHub-hosted runners because the repositories are public. Comin runs on future bare-metal hosts too once `hosts/homelab` has committed hardware/disko configuration.
