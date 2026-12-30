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

3. If this is a new host identity, enroll its SSH host public key in SOPS before switching (see [Secrets and backups](secrets-and-backups.md#rotating-to-a-new-host-identity)):

   ```sh
   cat /etc/ssh/ssh_host_ed25519_key.pub
   # add that ssh-ed25519 line to .sops.yaml, then:
   sops updatekeys secrets/homelab.yaml
   ```

   Commit the updated `.sops.yaml` and `secrets/homelab.yaml` through the normal PR flow.

4. Bootstrap the host and cluster:

   ```sh
   just bootstrap
   ```

   `just bootstrap` runs the guarded `just switch homelab-wsl` (prints a warning and requires typing `yes`), then waits for all nodes from `guests/inventory.nix` to be Ready, the Flux Kustomization to be Ready, and the `hello` deployment to roll out. It prints `just status` when done.

   The WSL host imports the microVM host module and starts `kube-1/2/3` (QEMU/KVM, static IPs `10.0.0.11–13` on `virbr0`), plus the full QEMU VM `ops` (`10.0.0.21`, own writable disk/store, updated with `just deploy ops`). Host settings that make WSL work: `networking.nat.externalInterface = "eth0"`, forced `firewall.service`, no `vhost-net`, only `/run/k3s-token` mounted into guests, guest static network matching `en*` only, and k3s ports open.

5. Inspect the cluster:

   ```sh
   just kubeconfig
   export KUBECONFIG="$HOME/.kube/homelab.yaml"
   just status
   ```

   `just kubeconfig` fetches the kubeconfig from the bootstrap node in `guests/inventory.nix`, rewrites the server to that node's IP, and writes `~/.kube/homelab.yaml` with mode `0600`. It skips SSH host-key checking because guest host keys live on the disposable `/var` volume.

## Automatic Flux bootstrap

`kube-1` runs a NixOS oneshot service that waits for the local k3s API, applies the pinned Flux components with server-side apply, waits for the Flux CRDs to be Established, then applies the sync objects. The manifests come from the flake-locked `k8s` input, so bootstrap is pinned in Nix and needs no runtime GitHub fetch or manual `kubectl apply`.

The service re-applies the pinned manifests on every boot, which heals partial installs. Flux only reconciles `clusters/homelab/apps`; the host bootstrap owns `flux-system`, so there is exactly one owner and no field-manager fighting.

Flux watches the public `k8s` repo over HTTPS — no deploy key or GitHub App is needed.

## Adding a microVM guest

- Add the node's IP, MAC, size, and bootstrap flag to `guests/inventory.nix`.
- Add an explicit `nixosConfigurations.<name>` block in `flake.nix` importing `guests/base.nix`, `guests/microvm.nix`, and the role module (for example `guests/k3s.nix`).
- The host derives `microvm.vms`, `extraHosts`, bridge address, and network from the inventory.

## Host identity

Every host has an SSH host key (on `homelab-wsl` at `/etc/ssh/ssh_host_ed25519_key`). That key is also the SOPS/age decryption identity for host secrets; `modules/secrets.nix` derives the key path from `config.services.openssh.hostKeys`. It is **not** stored in Nix, git, CI-built images, or the Nix store.

Back up the admin key (`~/.ssh/id_ed25519`) offline: it can decrypt every secret and rekey host recipients. Back up host keys separately for SSH identity and `deploy-rs` trust. See [Secrets and backups](secrets-and-backups.md).
