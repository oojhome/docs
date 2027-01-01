# Bootstrapping the WSL cluster

## Fresh WSL host

1. Enable flakes for the bootstrap shell:

   ```sh
   export NIX_CONFIG="experimental-features = nix-command flakes"
   ```

2. Clone the infrastructure repo and enter the dev shell:

   ```sh
   nix shell nixpkgs#git
   git clone https://github.com/oojhome/gitops.git ~/gitops
   cd ~/gitops
   nix develop
   ```

3. Start the host and its VMs:

   ```sh
   just switch homelab-wsl
   ```

   `just switch homelab-wsl` prints a warning, requires typing `yes`, and runs `nh os switch .#homelab-wsl`. The host runs QEMU/KVM VMs `kube-1/2/3` (static IPs `10.0.0.11-13` on `virbr0`). Host settings that make WSL work: `networking.nat.externalInterface = "eth0"` and forced `firewall.service`. Guests are explicit `guests/kube-1.nix`, `guests/kube-2.nix`, and `guests/kube-3.nix` files using shared `modules/vm.nix`; there is no `inventory.nix`.

   The host's manual switch installs `comin` and builds the VM base image. The host copies the base image into each VM disk once; later switches do not overwrite existing disks. Host switches do not restart running VMs (`restartIfChanged = false`). Fresh VMs built from the base image include `comin`.

4. On a fresh cluster, enroll the k3s VM SSH host keys in SOPS:

   ```sh
   for h in kube-1 kube-2 kube-3; do
     ssh -o UserKnownHostsFile=/dev/null -o StrictHostKeyChecking=no root@$h \
       cat /etc/ssh/ssh_host_ed25519_key.pub
   done
   ```

   Add those `ssh-ed25519` lines to `.sops.yaml`, then re-wrap the secrets:

   ```sh
   sops updatekeys --yes secrets/homelab.yaml
   ```

   Commit the updated `.sops.yaml` and `secrets/homelab.yaml` through the normal PR flow. Each k3s VM decrypts `k3s_cluster_token` with its own SSH host key. `comin` on each guest picks up the merged change on its next poll. If a guest needs manual recovery, run `nixos-rebuild switch --flake .#kube-1 --target-host root@10.0.0.11` from the gitops dev shell, adjusting the host and IP for each guest. The host has no SOPS secrets and no host key recipient.

5. Refresh kubeconfig and inspect the cluster:

   ```sh
   just kubeconfig
   export KUBECONFIG="$HOME/.kube/homelab.yaml"
   just status
   ```

   `just kubeconfig` fetches the kubeconfig from `kube-1`, rewrites the server to its IP, and writes `~/.kube/homelab.yaml` with mode `0600`. It skips SSH host-key checking because guest host keys live on their VM disks.

   On an existing cluster whose VM host keys are already enrolled, `just bootstrap` runs the guarded switch and waits for the k3s nodes, Flux, and `hello` in one command.

## Deploying with comin

The host and all kube VMs run `comin`. It polls `https://github.com/oojhome/gitops.git` every 60 seconds and activates the matching `nixosConfigurations.<hostname>`:

- `main` uses `switch` (installs the bootloader entry and activates)
- `testing-<hostname>` uses `test` (leaves the bootloader untouched, so a reboot returns to the previous generation)

For risky changes, push a branch such as `testing-kube-1` based on `main`. Once it works, merge it into `main` to roll out normally. A fresh change is picked up on the next poll.

`comin` does not yet detect post-deploy failures or roll back automatically. If a `main` deployment breaks a node, recover through a follow-up commit, console/boot menu, manual generation selection, `just switch homelab-wsl` on the host, or `nixos-rebuild switch --flake .#kube-N --target-host root@10.0.0.11` on a guest. Kernel/bootloader changes are staged and need a controlled reboot; comin never reboots automatically.

The public repo needs no Git credentials. Never commit a token.

## Automatic Flux bootstrap

`kube-1` runs a NixOS oneshot service that waits for the local k3s API, applies the pinned Flux components with server-side apply, waits for the Flux CRDs to be Established, then applies the sync objects. The manifests come from the flake-locked `k8s` input, so bootstrap is pinned in Nix and needs no runtime GitHub fetch or manual `kubectl apply`.

The service re-applies the pinned manifests on every boot, which heals partial installs. Flux only reconciles `clusters/homelab/apps`; the host bootstrap owns `flux-system`, so there is exactly one owner and no field-manager fighting. It also applies `flux-system/sops-age` from the SOPS-managed `flux_sops_age_key` through a sops-nix template so Flux can decrypt encrypted Kubernetes secrets.

Flux watches the public `k8s` repo over HTTPS; no deploy key or GitHub App is needed. See [Kubernetes and Flux](kubernetes.md) for the Flux layout and upgrade flow.

## Adding a VM

- Add an explicit guest file under `guests/` mirroring `guests/kube-1.nix`, `guests/kube-2.nix`, and `guests/kube-3.nix`, and register a `nixosConfigurations.<name>` entry in `flake.nix` importing the shared guest modules including `modules/vm.nix`.
- Add the matching host-side VM service configuration explicitly on `homelab-wsl`; there is no inventory file.
- The new VM disk is copied once from the current base image. `guests/base.nix` already enables `comin`; make sure `networking.hostName` matches the flake attr (or set `services.comin.hostname` explicitly).
- Read the new guest's `/etc/ssh/ssh_host_ed25519_key.pub` and enroll it in `.sops.yaml` as described in [Secrets and backups](secrets-and-backups.md).

## Host identity

Every guest has its own SSH host key on its writable disk (`/etc/ssh/ssh_host_ed25519_key`). For k3s VMs that key is also the SOPS/age decryption identity for `k3s_cluster_token`; `modules/secrets.nix` derives the key path from `config.services.openssh.hostKeys`. Keys are **not** stored in Nix, git, CI-built images, or the Nix store. The `homelab-wsl` host has no SOPS secrets and is not a recipient.

Back up the admin key (`~/.ssh/id_ed25519`) offline: it can decrypt every secret and rekey recipients. See [Secrets and backups](secrets-and-backups.md).
