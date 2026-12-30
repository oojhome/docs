# Secrets and backups

## How secrets are managed

Host secrets are managed with `sops-nix` in `oojhome/gitops`. Encrypted secrets live in `secrets/homelab.yaml`, and `.sops.yaml` declares the age recipients:

- **host** — derived from the host's `/etc/ssh/ssh_host_ed25519_key`
- **admin** — derived from the admin user's `~/.ssh/id_ed25519`

On the host, `sops-nix` decrypts using `sops.age.sshKeyPaths = [ "/etc/ssh/ssh_host_ed25519_key" ]`. No `/var/lib/sops-nix` key is created.

Get an age recipient from an SSH public key:

```sh
ssh-to-age < /etc/ssh/ssh_host_ed25519_key.pub
ssh-to-age < ~/.ssh/id_ed25519.pub
```

## Editing secrets

Convert your admin SSH key to an age key once, then edit with `sops` from the gitops dev shell:

```sh
mkdir -p ~/.config/sops/age
cd ~/gitops
nix develop . --command bash -c \
  'ssh-to-age -private-key -i ~/.ssh/id_ed25519 > ~/.config/sops/age/keys.txt'
chmod 600 ~/.config/sops/age/keys.txt
nix develop . --command sops secrets/homelab.yaml
```

Declare each secret in a NixOS module with `sops.secrets.<name> = { ... };` and reference `config.sops.secrets.<name>.path`.

`secrets/homelab.yaml` currently contains `k3s_cluster_token`, used by the three k3s nodes. The host stages it as a regular file at `/run/k3s-token/token` and shares only that directory read-only with the guests (via virtiofs). Never mount the full `/run/secrets` tree into a guest.

## Backups and recovery

The host SSH key and admin SSH key are bootstrap identities; they must be backed up out of band. Never commit private keys to git or bake them into disk images.

Archives are encrypted to the other identity so either key can recover the other:

- host key archive — encrypted to the admin age recipient
- admin key archive — encrypted to the host age recipient

Store them in a password manager or encrypted offline media, and keep at least one of the private keys outside the host. If the host is lost and neither private key exists off-host, the archives cannot be decrypted.

Basic backup commands (run on the host):

```sh
umask 077
tar -C /etc/ssh -czf - ssh_host_ed25519_key ssh_host_ed25519_key.pub \
  | age -r <admin-age-recipient> -o homelab-host-identity.tar.gz.age
```

Recovery on a new host:

- **Keep the old identity:** restore `ssh_host_ed25519_key` and `.pub` into `/etc/ssh/` as `root:root` with modes `0600`/`0644` before deploying secrets.
- **Rotate to a new host identity:** derive the new age recipient with `ssh-to-age`, add it to `.sops.yaml`, and run:

  ```sh
  nix develop . --command sops updatekeys secrets/homelab.yaml
  ```

  Commit the updated files, then deploy.
