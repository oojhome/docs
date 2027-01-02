# Bootstrapping

This is the fresh-install path for the bare-metal host `homelab` and a fresh cluster. There is no Ventoy setup, no custom installer ISO, and no migration of `homelab-wsl` state. See [Architecture](architecture.md) for why.

## Install the host

Boot a generic NixOS minimal image on the target machine and bring up networking. The host config uses `eno1` as a WAN interface placeholder; if the real NIC has a different name, change it in `hosts/homelab/default.nix` before installing.

```sh
export NIX_CONFIG="experimental-features = nix-command flakes"
nix shell nixpkgs#git
git clone https://github.com/oojhome/gitops.git /tmp/gitops
cd /tmp/gitops
nix develop
```

Check `hosts/homelab/disko.nix` and confirm the target disks. It sets up an ext4 root and ESP with systemd-boot. The host is a hypervisor plus comin controller; it has no k3s.

```sh
# Destroys and formats the configured disks, then mounts them under /mnt.
sudo nix --extra-experimental-features 'nix-command flakes' run github:nix-community/disko/latest -- --flake .#homelab --mode destroy,format,mount

sudo nixos-install --flake .#homelab
```

Reboot and log in as `ooj` with the admin SSH key (`~/.ssh/id_ed25519` matching `adminKey` in `flake.nix`). The host has no default password: root password login and password authentication are disabled, and `ooj` has passwordless wheel sudo. Restore the admin private key to `~/.ssh/id_ed25519` on the host, mode `0600`, if you will run kubeconfig, SOPS, or guest SSH from there. It is also the key that decrypts and rekeys `secrets/homelab.yaml` and is the only recipient outside the guests, so keep an offline copy.

After reboot, `homelab` is running the flake closure with host comin enabled. Host comin polls `https://github.com/oojhome/gitops.git` `main` every 60 seconds and switches the host when it changes. There is no manual host switch in the normal path.

## MicroVMs and volumes

`hosts/homelab/default.nix` lists `homelab.guests = [ "kube-1" "kube-2" "kube-3" ]`, and `modules/microvm-host.nix` runs them as microvm.nix QEMU guests. On first boot each guest gets state under `/var/lib/microvms/<name>/`:

- a runner pointer at `/var/lib/microvms/<name>/current`, staged by the host switch;
- the host `/nix/store` mounted read-only via virtiofs;
- a tmpfs root, recreated on every boot;
- a persistent ext4 `/var` volume for k3s and etcd state;
- a persistent ext4 `/etc` volume for the guest SSH host keys and machine-id.

Guests do not run comin. A host switch writes a new runner to `current` but does not restart a running guest (`restartIfChanged = false`), so guest closure updates take effect only when the guest is restarted or rolled out. See [Upgrading](upgrading.md).

Because these `/etc` volumes are new, each guest generates a fresh SSH host key on first boot. That key is what `sops-nix` uses to decrypt `secrets/homelab.yaml`.

## Fresh cluster keys

The guests can start, but they cannot decrypt `k3s_cluster_token` until their new SSH host keys are enrolled in `.sops.yaml`. Run this on `homelab`, where `/etc/hosts` maps the guest names to the bridge addresses:

```sh
for h in kube-1 kube-2 kube-3; do
  ssh -o UserKnownHostsFile=/dev/null -o StrictHostKeyChecking=no root@$h \
    cat /etc/ssh/ssh_host_ed25519_key.pub
done
```

`.sops.yaml` already has `&kube-1`, `&kube-2`, and `&kube-3` anchors under `keys` and matching `*kube-N` references under `creation_rules.key_groups.age`. Replace each anchor's value with the new key and keep its `key_groups` reference. Do not append duplicate anchors or references. Then rekey:

```sh
sops updatekeys --yes secrets/homelab.yaml
```

Commit `.sops.yaml` and `secrets/homelab.yaml`, open a PR, and merge. Host comin applies the merge and stages updated guest runners, but running guests do not switch themselves because they have no comin. On a fresh cluster the nodes are not Ready yet, so the health-gated `just rollout-microvms` cannot be used. After host comin has applied the merge (`comin status` on the host), reboot the host or restart the guest units one at a time so the guests boot the rekeyed closure and can decrypt the token.

Do not run `just bootstrap` before this is done: it waits for exactly the `homelab.guests` count of Ready nodes plus Flux and will time out.

Once the cluster is up:

```sh
just kubeconfig
export KUBECONFIG="$HOME/.kube/homelab.yaml"
just status
```

`just kubeconfig` resolves the bootstrap guest (`clusterInit = true`, currently `kube-1`) and its IP from the flake configuration. It disables SSH host-key checks because guest host keys live in the persistent `/etc` volume and change when a volume is reset; SSH runs over the local isolated bridge, which is the trust boundary. Restore host-key verification if that ever changes. The API endpoint currently points at `kube-1`; a stable VIP is future work.

`kube-1` applies Flux from the pinned `k8s` input through k3s manifests, and a sops template renders `flux-system/sops-age`. There is no guest-side bootstrap script. `scripts/bootstrap.sh` is only the helper behind `just bootstrap`, used later on an already-keyed cluster.

## Adding a microVM

- Add the name to `homelab.guests` in `hosts/homelab/default.nix`.
- Add `guests/kube-N.nix` importing `./kube.nix`, set `networking.hostName` and the explicit `homelab.vm` fields (IP, MAC, resources), and add the matching `nixosConfigurations` entry in `flake.nix`. `modules/microvm-host.nix` derives the runner; there is no per-guest host service block.
- Keep the etcd server count odd. Three is fine; adding one makes four and does not improve failure tolerance, so add control planes in pairs. There is no agent/worker role.
- Two PRs: first add the config and merge so the host stages and starts the new guest and its fresh `/etc` volume generates a host key. Then read that key from the guest, add a new `&kube-N` anchor and `key_groups` reference in `.sops.yaml`, run `sops updatekeys --yes secrets/homelab.yaml`, and merge. Because guests have no comin, restart the new guest after the rekey merge so it boots the runner that can decrypt the token.
- Keep `clusterInit` only on the bootstrap guest and update the other guests' `serverAddr` if its IP changes.

Key handling: [Secrets and backups](secrets-and-backups.md). Recovery and resets: [Upgrading](upgrading.md).
