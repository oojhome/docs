# Secrets and backups

## How secrets are managed

Host secrets are managed with `sops-nix` in `oojhome/gitops`. Encrypted secrets live in `secrets/homelab.yaml`, and `.sops.yaml` lists raw SSH public-key recipients:

- **host** — `/etc/ssh/ssh_host_ed25519_key.pub`
- **admin** — `~/.ssh/id_ed25519.pub`

So `.sops.yaml` stays in the `gitops` repo (it configures the SOPS CLI recipients); `modules/secrets.nix` is the NixOS/sops-nix runtime configuration.

On the host, `sops-nix` decrypts using `sops.age.sshKeyFile` set to the ed25519 path from `config.services.openssh.hostKeys` (native SSH support in age). No key conversion and no `/var/lib/sops-nix` age key is created. The same SSH key is used for SSH and SOPS decryption, which is intentional for this homelab.

## Editing secrets

From the gitops dev shell, SOPS automatically uses `~/.ssh/id_ed25519`:

```sh
cd ~/gitops
nix develop . --command just edit-secrets
# or directly:
nix develop . --command sops secrets/homelab.yaml
```

Declare each secret in a NixOS module with `sops.secrets.<name> = { ... };` and reference `config.sops.secrets.<name>.path`.

`secrets/homelab.yaml` currently contains `k3s_cluster_token`, used by the three k3s nodes. The host stages it as a regular file at `/run/k3s-token/token` and shares only that directory read-only with the guests (via virtiofs). Never mount the full `/run/secrets` tree into a guest.

## Backups and recovery

The admin SSH key (`~/.ssh/id_ed25519`) is the critical key: it can decrypt every secret and is the only key that can rekey recipients. Back it up offline in a password manager or encrypted media. If it is lost and no other admin recipient exists, encrypted secrets cannot be recovered.

Host SSH keys are needed for SSH host identity and `deploy-rs` trust. They are not required to recover secrets if the admin key is available: a fresh host can generate a new host key and be enrolled as a new recipient.

Never commit private keys to git or bake them into disk images.

### Rotating to a new host identity

A fresh or rebuilt host generates a new host SSH key automatically. To let it decrypt host secrets:

1. On the new host, read `/etc/ssh/ssh_host_ed25519_key.pub`.
2. Add that `ssh-ed25519 ...` line to the `creation_rules` section for `secrets/homelab.yaml` in `.sops.yaml`.
3. Re-wrap the existing encrypted data key without re-entering secrets:

   ```sh
   nix develop . --command sops updatekeys secrets/homelab.yaml
   ```

4. Commit the updated `.sops.yaml` and `secrets/homelab.yaml` through the normal PR flow, then deploy.

You can also restore an old host key archive into `/etc/ssh/` (`root:root`, modes `0600`/`0644`) if you want to preserve the old SSH identity; the new-key rekey flow does not require it.
