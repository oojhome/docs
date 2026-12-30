# Getting started

## Prerequisites

- A Linux machine with Nix and flakes enabled.
- SSH access to GitHub for pushing to `oojhome` repositories.

## Clone and enter the dev shell

```sh
git clone git@github.com:oojhome/gitops.git ~/gitops
cd ~/gitops
nix develop
```

The dev shell provides `just`, `nh`, `nixfmt-tree`, `statix`, `deadnix`, `cocogitto`, `gh`, `deploy-rs`, `sops`, `age`, and `ssh-to-age`. Entering it also installs the git hooks.

## Common commands

| Command | Purpose |
| --- | --- |
| `just check` | Evaluate homelab configurations and dev shell |
| `just lint` | Run `statix` and `deadnix` |
| `just test` | Run `check` + `lint` |
| `just switch <host>` | Manually switch the current machine (bootstrap/recovery only; prompts) |
| `just commits` | Check Conventional Commits on the branch |

Commits follow [Conventional Commits](https://www.conventionalcommits.org/). Changes to `oojhome` repositories go through PRs; `main` is protected.

## Current hosts

- `homelab-wsl` — NixOS-WSL phase on the current machine.
- `homelab` — bare-metal NixOS host (coming later).

Never switch the WSL machine to `homelab`: that removes `/etc/wsl.conf`, systemd-in-WSL, and WSL networking. Use `just switch homelab-wsl` until bare metal.

## Deployment model

There is no self-hosted GitHub Actions runner: the repository is public, and running untrusted workflow code on the homelab host is unsafe. GitHub-hosted runners run checks only. During the WSL phase, apply changes manually with `just switch homelab-wsl`; the recipe warns and requires confirmation.

Bare-metal deployment will be host-side pull-based (resolve `main` to a commit SHA, build/switch, log) with `deploy-rs` for microVM guests.
