# Bootstrapping

Do this on `homelab-wsl`.

```sh
export NIX_CONFIG="experimental-features = nix-command flakes"
nix shell nixpkgs#git
git clone https://github.com/oojhome/gitops.git ~/gitops
exit
cd ~/gitops
nix develop
```

Before the first switch, set the static hostname to `homelab-wsl` (`sudo hostnamectl set-hostname homelab-wsl`) and restore your admin key to `~/.ssh/id_ed25519` with mode `0600`. You need it for guest keys and SOPS.

```sh
just switch
```

`just switch` only runs on `homelab-wsl`, asks for confirmation, and installs comin plus the VM base image. New disks get copied once. Existing disks are never overwritten.

## Fresh cluster keys

Grab the guest host keys:

```sh
for h in kube-1 kube-2 kube-3; do
  ssh -o UserKnownHostsFile=/dev/null -o StrictHostKeyChecking=no root@$h \
    cat /etc/ssh/ssh_host_ed25519_key.pub
done
```

Replace the values of the existing `&kube-1/2/3` anchors in `.sops.yaml` with those keys. Don't append duplicates, and keep the existing `key_groups` references. Then:

```sh
nix develop . --command sops updatekeys --yes secrets/homelab.yaml
```

Commit `.sops.yaml` and `secrets/homelab.yaml`, PR, merge, and let guest comin pick it up. The host has no SOPS secrets.

Don't run `just bootstrap` yet. It waits for nodes and Flux, and the guests can't decrypt the k3s token until they're rekeyed.

Once it's up:

```sh
just kubeconfig
export KUBECONFIG="$HOME/.kube/homelab.yaml"
just status
```

`just kubeconfig` finds the bootstrap guest (`clusterInit = true`, currently `kube-1`) and its IP from the flake config. It skips SSH host-key checks because guest keys live on the VM disks.

`kube-1` applies Flux from the pinned `k8s` input via k3s manifests and a sops template for `flux-system/sops-age`. No guest-side bootstrap script. `scripts/bootstrap.sh` is just the helper behind `just bootstrap`.

## Adding a VM

- Add the name to `homelab.guests` in `hosts/homelab-wsl/default.nix`.
- Add `guests/kube-N.nix` importing `./kube.nix`, set `networking.hostName` and the `homelab.vm` fields, and add the matching `nixosConfigurations` entry in `flake.nix`. No per-VM host service block; `vm-host.nix` derives it.
- Keep the etcd server count odd. Three is fine; adding one gives four, which is worse. Add control planes in pairs. There's no agent role right now.
- Two PRs: first add the config and merge so the host creates the VM. Then grab its host key, add a new `&kube-N` anchor and `key_groups` reference, run `sops updatekeys --yes secrets/homelab.yaml`, and merge. Keep `clusterInit` only on the bootstrap guest and update the other guests' `serverAddr` if its IP changes.

Key handling: [Secrets and backups](secrets-and-backups.md).
