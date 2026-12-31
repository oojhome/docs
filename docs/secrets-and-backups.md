# Secrets and backups

## How secrets are managed

Secrets are managed with `sops-nix` in `oojhome/gitops`. Encrypted secrets live in `secrets/homelab.yaml`, and `.sops.yaml` lists raw SSH public-key recipients:

- **homelab host** — `/etc/ssh/ssh_host_ed25519_key.pub` (kept for future host secrets)
- **admin** — `~/.ssh/id_ed25519.pub`
- **kube-1/2/3 guest** — each VM's `/etc/ssh/ssh_host_ed25519_key.pub`

`modules/secrets.nix` derives the ed25519 key path from `config.services.openssh.hostKeys` and passes it to `sops.age.sshKeyFile` (native SSH support in age). No key conversion and no `/var/lib/sops-nix` age key is created.

On k3s guests, `sops-nix` decrypts `secrets/homelab.yaml` during activation using the guest's own SSH host key. `k3s_cluster_token` is consumed at `/run/secrets/k3s_cluster_token`; the host does not stage or share it.

`comin` reads the public `gitops` repo over HTTPS and needs no Git credentials. If the repo ever becomes private, store a read token as a `sops-nix` secret and reference its runtime path from `services.comin.remotes.*.auth.access_token_path`; never commit the token or place it directly in Nix.

## Kubernetes secrets with Flux

`secrets/homelab.yaml` also contains `flux_sops_age_key`, the age private key used to decrypt SOPS-encrypted Kubernetes secrets. The matching public recipient is in `oojhome/k8s` `.sops.yaml`. `kube-1`'s bootstrap service writes the private key into the `flux-system/sops-age` Secret, which Flux uses via `decryption.provider: sops` on the root Kustomization.

Encrypt Kubernetes secrets in the `k8s` repo with its dev shell:

```sh
cd ~/k8s
nix develop --command sops --encrypt --in-place clusters/homelab/apps/<app>/secret.yaml
```

Back up the cluster age key along with the rest of `secrets/homelab.yaml`; the admin key can decrypt/rekey it. Never commit plaintext Kubernetes secrets.

## Editing secrets

From the gitops dev shell, SOPS automatically uses `~/.ssh/id_ed25519`:

```sh
cd ~/gitops
nix develop . --command just edit-secrets
# or directly:
nix develop . --command sops secrets/homelab.yaml
```

Declare each secret in a NixOS module with `sops.secrets.<name> = { ... };` and reference `config.sops.secrets.<name>.path`.

`secrets/homelab.yaml` currently contains `k3s_cluster_token`, used by the three k3s nodes. The host no longer mounts `/run/k3s-token` or `/run/secrets` into guests.

## Backups and recovery

The admin SSH key (`~/.ssh/id_ed25519`) is the critical key: it can decrypt every secret and is the only key that can rekey recipients. Back it up offline in a password manager or encrypted media. If it is lost and no other admin recipient exists, encrypted secrets cannot be recovered.

Guest SSH host keys live on each VM's writable disk under `/etc/ssh/` and persist across reboots. Back up host keys separately if you need the same SSH host identity after restoring a disk; they are not required to decrypt secrets if the admin key is available.

Never commit private keys to git or bake them into disk images.

### Rotating to a new guest identity

A fresh VM or one whose `/var/lib/vms/<name>/` disk was deleted generates a new host SSH key on first boot. To let a k3s VM decrypt secrets again:

1. On the new VM, read `/etc/ssh/ssh_host_ed25519_key.pub`.
2. Add that `ssh-ed25519 ...` line to the `creation_rules` section for `secrets/homelab.yaml` in `.sops.yaml`.
3. Re-wrap the existing encrypted data key without re-entering secrets:

   ```sh
   nix develop . --command sops updatekeys --yes secrets/homelab.yaml
   ```

4. Commit the updated `.sops.yaml` and `secrets/homelab.yaml` through the normal PR flow.
5. Deploy the updated closure to the VM so it picks up the re-encrypted file. This is a manual break-glass deploy because the new host key is not yet able to decrypt the old secret on its own:

   ```sh
   nix develop . --command just deploy kube-1
   ```

Repeat the deploy for each k3s node whose key changed. The host key can be rotated the same way if future host secrets need it.
