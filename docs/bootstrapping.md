# Bootstrapping a host

## Fresh machine setup

1. Enable flakes for the bootstrap shell:

   ```sh
   export NIX_CONFIG="experimental-features = nix-command flakes"
   ```

2. Clone the infrastructure repo:

   ```sh
   nix shell nixpkgs#git
   git clone https://github.com/oojhome/gitops.git ~/gitops
   exit
   ```

3. Enter the dev shell:

   ```sh
   cd ~/gitops
   nix develop
   ```

4. Apply the host configuration:

   ```sh
   # Current NixOS-WSL host:
   just switch homelab-wsl
   # Bare metal later:
   just switch homelab
   ```

   `just switch` prints a warning, requires typing `yes`, copies `/etc/nixos/hardware-configuration.nix` into `hosts/<host>/` on first run for `homelab`, and then runs `nh os switch .#<host>`.

Manual switches are for bootstrap or recovery only. Normal changes go through a PR to `main`.

## Host identity

Every host has an SSH host key at `/etc/ssh/ssh_host_ed25519_key`. That key is also the SOPS/age decryption identity for host secrets. It is **not** stored in Nix, git, CI-built images, or the Nix store.

Before relying on host secrets:

1. Back up the host key pair out of band (password manager or encrypted offline media).
2. Keep the backup with the host's age recipient and restore instructions.
3. On a reinstall or new host, either restore the archived host key before deploying secrets, or add the new host age recipient to the gitops `.sops.yaml` and run `sops updatekeys secrets/homelab.yaml` from the admin key.

See [Secrets and backups](secrets-and-backups.md) for the exact commands.
