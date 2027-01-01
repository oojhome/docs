# Bootstrapping the WSL cluster

## Fresh WSL host

Run these steps on the `homelab-wsl` host itself.

1. Enable flakes for the bootstrap shell:

   ```sh
   export NIX_CONFIG="experimental-features = nix-command flakes"
   ```

2. Clone the infrastructure repo using a temporary git shell:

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

4. Before the first switch, prepare host identity and admin access:

   - Verify the static hostname is `homelab-wsl` (`hostnamectl --static`). On a fresh NixOS-WSL box, set it with `sudo hostnamectl set-hostname homelab-wsl`; `just switch` refuses any other hostname.
   - Restore the existing admin private key to `~/.ssh/id_ed25519` with mode `0600` from an offline off-host backup before guest key collection or SOPS work. It must match `adminKey` in `flake.nix` and the `&admin` recipient in `.sops.yaml`. Local workspace copies or archives are not sufficient or authoritative; age-encrypted archives use SSH-derived recipients, not passphrase encryption.

5. Start the host and its VMs:

   ```sh
   just switch
   ```

   `just switch` switches `homelab-wsl`: it prints a warning, requires typing `yes`, and runs `nh os switch .#homelab-wsl`. The host runs QEMU/KVM VMs `kube-1/2/3` (static IPs `10.0.0.11-13` on `virbr0`). Host settings that make WSL work: `networking.nat.externalInterface = "eth0"` and forced `firewall.service`. Guests are explicit `guests/kube-1.nix`, `guests/kube-2.nix`, and `guests/kube-3.nix` files using shared `guests/kube.nix` and `modules/vm.nix`; there is no `inventory.nix`.

   The host's manual switch installs `comin` and builds the VM base image. The host copies the base image into each new VM disk once; later switches do not overwrite existing disks. Fresh VMs include `comin`. Host switches do not restart running VMs; see [Upgrading](upgrading.md) for VM restarts.

6. On a fresh cluster, enroll the k3s VM SSH host keys in SOPS:

   ```sh
   for h in kube-1 kube-2 kube-3; do
     ssh -o UserKnownHostsFile=/dev/null -o StrictHostKeyChecking=no root@$h \
       cat /etc/ssh/ssh_host_ed25519_key.pub
   done
   ```

   Existing `.sops.yaml` already has `&kube-1`, `&kube-2`, and `&kube-3` anchors under `keys` and matching `*kube-N` references under `creation_rules.key_groups.age`. For a fresh cluster, replace the value of each existing anchor with the corresponding new guest public key; do not append duplicate anchors or references. Add a new anchor and `key_groups` reference only when adding a new node. See [Rotating to a new guest identity](secrets-and-backups.md#rotating-to-a-new-guest-identity) for the structure and cleanup pattern.

   Re-wrap the secrets from the dev shell:

   ```sh
   nix develop . --command sops updatekeys --yes secrets/homelab.yaml
   ```

   Commit the updated `.sops.yaml` and `secrets/homelab.yaml` through the normal PR flow. Each k3s VM decrypts `k3s_cluster_token` with its own SSH host key, and `comin` on each guest picks up the merged change on its next poll. If a guest needs a manual switch, use the guest recovery command in [Upgrading](upgrading.md). The host has no SOPS secrets and no host key recipient. See [Secrets and backups](secrets-and-backups.md) for key handling and rotation.

   Fresh-cluster order matters: do not run `just bootstrap` before the guest host keys are enrolled and comin has applied the updated secret. `scripts/bootstrap.sh` switches the host and then waits for the configured Ready node count and Flux, so it times out if the guests cannot decrypt the k3s token yet. After the keys are merged and the cluster forms, use `just kubeconfig`, `just status`, or `just bootstrap` on the already-keyed cluster.

7. Refresh kubeconfig and inspect the cluster:

   ```sh
   just kubeconfig
   export KUBECONFIG="$HOME/.kube/homelab.yaml"
   just status
   ```

   `just kubeconfig` resolves the bootstrap guest from the flake configuration (the `homelab.guests` entry with `services.k3s.clusterInit = true`, currently `kube-1`) and its `homelab.vm.ip` (currently `10.0.0.11:6443`), fetches the kubeconfig over the local bridge, and writes `~/.kube/homelab.yaml` with mode `0600`. It skips SSH host-key checking because guest host keys live on their VM disks. Changing the bootstrap guest or its IP still requires updating the joiner `serverAddr` values in the other guest configs.

   On an existing cluster whose VM host keys are already enrolled, `just bootstrap` runs the guarded switch and waits for the cluster in one command. `scripts/bootstrap.sh` derives the expected Ready node count from `homelab.guests` (currently 3) and then waits for the Flux Kustomization.

`kube-1` deploys Flux declaratively through k3s manifests generated from the flake-pinned `k8s` input and a sops-nix template for `flux-system/sops-age`. There is no guest-side Flux bootstrap script or systemd bootstrap service; the repository's `scripts/bootstrap.sh` is only the operator helper behind `just bootstrap`. See [Kubernetes and Flux](kubernetes.md) for the Flux layout and upgrade flow.

## Adding a VM

- Add the new guest name to `homelab.guests` in `hosts/homelab-wsl/default.nix`.
- Create `guests/kube-N.nix` importing `./kube.nix`, setting `networking.hostName` and the `homelab.vm` options (`ip`, `mac`, `vcpu`, `mem`, `diskSize`, `cpuQuota`, `memoryHigh`), plus the k3s role settings (`clusterInit` only on `kube-1`, `serverAddr` on the others). Register the matching `nixosConfigurations.<name>` entry in `flake.nix` using `./guests/kube-N.nix`.
- Do not add a per-VM host service block. `modules/vm-host.nix` derives the `vm-<name>` systemd unit, tap interface, bridge/NAT config, and `/etc/hosts` entry from `homelab.guests`.
- The new VM disk is copied once from the current base image. `guests/kube.nix` enables `comin` and `sops-nix` through the shared modules; make sure `networking.hostName` matches the flake attribute (or set `services.comin.hostname` explicitly).
- Read the new guest's `/etc/ssh/ssh_host_ed25519_key.pub`, add a new `&kube-N` anchor under `keys` and `*kube-N` reference under `creation_rules.key_groups.age` in `.sops.yaml`, then run `nix develop . --command sops updatekeys --yes secrets/homelab.yaml` and merge. Adding an anchor is for new nodes; resetting an existing node replaces its anchor value. See [Secrets and backups](secrets-and-backups.md).
- `scripts/bootstrap.sh` derives the expected Ready node count from `homelab.guests`, so adding a guest updates the wait count automatically. `scripts/kubeconfig.sh` derives both the bootstrap guest name and IP from the flake configuration, so keep `clusterInit = true` only on the intended bootstrap guest and update the joiners' `serverAddr` when its IP changes.
- Add control-plane guests one at a time, keep the etcd server count odd, and verify node, etcd, and control-plane health between additions; even server counts do not improve failure tolerance.
