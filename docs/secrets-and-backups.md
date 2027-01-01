# Secrets and backups

This page covers SOPS/age key handling and secret operations. Automated etcd snapshots, documented etcd restore, PVC or other Kubernetes state backups, and `k3s_cluster_token` rotation are not implemented or documented yet. `flux_sops_age_key` rotation is summarized below and documented in the `gitops` README.

## How secrets are managed

Secrets are managed with `sops-nix` on the k3s guests in `oojhome/gitops`. Encrypted secrets live in `secrets/homelab.yaml`, and `.sops.yaml` lists raw SSH public-key recipients:

- **admin**: `~/.ssh/id_ed25519.pub`
- **kube-1/2/3 guests**: each VM's `/etc/ssh/ssh_host_ed25519_key.pub`

Every recipient key can decrypt secrets and rekey recipients. The admin key is the only recipient outside the VMs. The `homelab-wsl` host has no `sops-nix` configuration and is not a SOPS recipient.

`modules/secrets.nix` derives the ed25519 key path from `config.services.openssh.hostKeys` and passes it to `sops.age.sshKeyFile` (native SSH support in age). No key conversion and no `/var/lib/sops-nix` age key is created.

On k3s guests, `sops-nix` decrypts `secrets/homelab.yaml` during activation using the guest's own SSH host key. `k3s_cluster_token` is consumed at `/run/secrets/k3s_cluster_token`; the host does not stage or share guest secrets. `flux_sops_age_key` is decrypted on `kube-1` for the Flux sops template.

The public `gitops` repo is read by `comin` over HTTPS and needs no Git credentials. Never commit a token or place it directly in Nix.

## Editing gitops secrets

From the gitops dev shell, SOPS automatically uses `~/.ssh/id_ed25519`:

```sh
cd ~/gitops
nix develop . --command just edit-secrets
# or directly:
nix develop . --command sops secrets/homelab.yaml
```

Declare each secret in a NixOS module with `sops.secrets.<name> = { ... };` and reference `config.sops.secrets.<name>.path`.

`secrets/homelab.yaml` contains `k3s_cluster_token` for the three k3s nodes and `flux_sops_age_key` for Flux. Keep `flux_sops_age_key` a single-line private key, not a multi-line age key file with comments, so the rendered Secret YAML stays valid.

## Kubernetes secrets with Flux

`secrets/homelab.yaml` contains `flux_sops_age_key`, the age private key used to decrypt SOPS-encrypted Kubernetes secrets. The matching public recipient is in `oojhome/k8s` `.sops.yaml`. `kube-1` renders the private key into the `flux-system/sops-age` Secret through a sops-nix template deployed by k3s manifests; Flux uses it via `decryption.provider: sops` on the root Kustomization.

The `k8s` `.sops.yaml` creation rule matches `clusters/.*secret\.yaml$` and sets `encrypted_regex: ^(data|stringData)$`. Secret files must end in `secret.yaml` under `clusters/`; `.yml` secrets are not selected by that rule. Keep only `data` and `stringData` encrypted so API version, kind, and metadata stay readable. Validation requires every `Secret` manifest to have a valid top-level `sops` block.

Create a plaintext YAML file at `clusters/homelab/apps/<app>/secret.yaml` with a `Secret` manifest, then encrypt it in place. Initial encryption uses the public recipient in the `k8s` `.sops.yaml`; never commit the plaintext file:

```sh
cd ~/k8s
nix develop --command sops --encrypt --in-place clusters/homelab/apps/<app>/secret.yaml
```

To edit or update an existing encrypted secret, extract `flux_sops_age_key` from `gitops` to a mode `0600` temporary file without printing it:

```sh
cd ~/gitops
umask 077
age_key="$(mktemp)"
chmod 600 "$age_key"
nix develop . --command sops -d --extract '["flux_sops_age_key"]' secrets/homelab.yaml > "$age_key"
```

In the same shell, use `SOPS_AGE_KEY_FILE` for SOPS commands in the `k8s` repo:

```sh
cd ~/k8s
SOPS_AGE_KEY_FILE="$age_key" nix develop --command sops clusters/homelab/apps/<app>/secret.yaml
```

Remove the temporary key file when finished, and never echo or commit its contents:

```sh
rm -f "$age_key"
unset age_key
```

Commit and merge the secret update, then wait for Flux to reconcile before restarting the Deployment because `envFrom` Secret changes do not roll pods automatically:

```sh
export KUBECONFIG="$HOME/.kube/homelab.yaml"
nix develop --command flux reconcile kustomization flux-system --with-source
nix develop --command kubectl -n flux-system wait kustomization/flux-system --for=condition=Ready --timeout=120s
nix develop --command kubectl -n <app> rollout restart deployment/<app>
```

Back up the cluster age key along with the rest of `secrets/homelab.yaml`; the admin key or a guest host key can decrypt and rekey it. Never commit plaintext Kubernetes secrets.

### Rotating flux_sops_age_key

The [`gitops` README](https://github.com/oojhome/gitops#flux-bootstrap) documents the full rotation flow in its Flux bootstrap section. Summary:

1. Generate a new age identity and keep its private key out of git until the gitops step.
2. Add the new public key to the `k8s` `.sops.yaml` alongside the current recipient, then rekey each encrypted `k8s` secret so both recipients can decrypt it. With the current key extracted as `age_key`, run `sops updatekeys --yes` on each encrypted secret:

   ```sh
   cd ~/k8s
   SOPS_AGE_KEY_FILE="$age_key" nix develop --command sops updatekeys --yes clusters/homelab/apps/<app>/secret.yaml
   ```

3. Update `flux_sops_age_key` in `gitops/secrets/homelab.yaml` to the new single-line private key and merge the PR. `comin` applies it on `kube-1`; the sops template restarts `k3s` so the rendered `flux-system/sops-age` Secret is re-read. No host switch or manual VM restart is needed.
4. Verify Flux can decrypt with the new key, for example by checking the Flux Kustomization is Ready and workloads can consume their secrets. Only then remove the old recipient from `k8s` `.sops.yaml` and run `sops updatekeys --yes` again on the encrypted secrets. A manual re-read fallback is `ssh root@kube-1 systemctl restart k3s`.

## Security caveats

- All listed guest recipients share the same encrypted `secrets/homelab.yaml`. Every kube guest can decrypt both `k3s_cluster_token` and `flux_sops_age_key`; compromise of any guest host key exposes both. This is broad trust rather than least privilege. Split secrets or use separate recipient sets if guest trust levels diverge.
- K3s secrets-at-rest encryption is not configured. Kubernetes Secrets are stored in etcd without an encryption provider config; enable k3s secrets encryption and manage the encryption key separately if stronger at-rest protection is needed.
- Automated etcd snapshots, documented etcd restore, and PVC or other Kubernetes state backups are not implemented. Take a manual k3s etcd snapshot before a k3s upgrade if you need a rollback point, and treat PVC data as unbacked-up.

## Key recovery and rotation

The admin SSH key (`~/.ssh/id_ed25519`) is the only SOPS recipient outside the VMs, so back it up offline in a password manager or encrypted media. It can decrypt every secret and rekey recipients. Guest SSH host keys are also recipients and can decrypt and rekey secrets from inside their guest, but they live on the VM disks. If the admin key is lost, recovery requires a surviving guest host key that is listed in `.sops.yaml` and still present on its VM disk; if the admin key and all guest host keys are lost, encrypted secrets cannot be recovered.

Guest SSH host keys live on each VM's writable disk under `/etc/ssh/` and persist across reboots. The admin key can recover or rekey secrets, but each guest still needs its own enrolled host key on disk to decrypt secrets at activation. Back up guest host keys separately if you need the same SSH host identity or a recovery recipient after restoring a disk.

Never commit private keys to git or bake them into disk images.

### Rotating to a new guest identity

A fresh VM or one whose disk was deleted generates a new host SSH key on first boot. The host copies the VM base image into a new disk once; existing disks are reused. After resetting a VM disk, remove any stale known_hosts entry for the guest and its IP, for example:

```sh
ssh-keygen -R kube-1
ssh-keygen -R 10.0.0.11
```

To let a k3s VM decrypt secrets again:

1. On the new VM, read `/etc/ssh/ssh_host_ed25519_key.pub`.
2. In `.sops.yaml`, replace the old guest anchor value under `keys` with the new public key (or add a new anchor and remove the old one). Update the `creation_rules` entry for `secrets/.*\.yaml$` so `key_groups[].age` references the new anchor and no longer lists the old guest recipient. Leaving the old recipient listed keeps the old key able to decrypt, and appending the new key without updating `key_groups` is insufficient. For example:

   ```yaml
   keys:
     - &admin ssh-ed25519 AAAA... admin
     - &kube-1 ssh-ed25519 AAAA... kube-1
   creation_rules:
     - path_regex: secrets/.*\.yaml$
       key_groups:
         - age:
             - *admin
             - *kube-1
   ```

3. Re-wrap the existing encrypted data key for the remaining recipients without re-entering secrets. Run this from the dev shell using the admin key or another current recipient key:

   ```sh
   nix develop . --command sops updatekeys --yes secrets/homelab.yaml
   ```

4. Commit the updated `.sops.yaml` and `secrets/homelab.yaml` through the normal PR flow. `comin` on the guest picks up the change on its next poll.
5. If the guest still needs a manual switch, run this on a NixOS host from the `gitops` checkout (not inside `nix develop`):

   ```sh
   nixos-rebuild switch --flake .#kube-1 --target-host root@10.0.0.11
   ```

Repeat for each k3s node whose key changed, and run `just kubeconfig` again if the cluster kubeconfig needs refreshing. There is no host recipient to rotate because the host has no SOPS secrets.
