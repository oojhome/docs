# Secrets and backups

This page covers SOPS/age key handling and secret operations. k3s periodic local embedded-etcd snapshots are enabled by default under `/var/lib/rancher/k3s/server/db/snapshots` on each server, but they are not an off-host backup and are lost with the VM disk; no off-host or retained etcd backup is configured. There is no tested in-repo snapshot restore runbook; restoring requires the complete official k3s procedure at <https://docs.k3s.io/datastore/backup-restore> and <https://docs.k3s.io/datastore/ha-embedded>. PVC or other Kubernetes state backups and `k3s_cluster_token` rotation are also not implemented yet. The full `flux_sops_age_key` rotation runbook is documented below; the [`gitops` README](https://github.com/oojhome/gitops#flux-bootstrap) only carries a summary and link.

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

This section is the full rotation runbook for `flux_sops_age_key`; the [`gitops` README](https://github.com/oojhome/gitops#flux-bootstrap) only summarizes it and links here. `age` is available in the `gitops` dev shell (or use `nix shell nixpkgs#age -c ...`). Run the steps in the same shell so the temporary variables stay set, keep all private keys outside the repositories, and do not print them.

1. Generate a new classic X25519 age identity in a mode `0600` temporary file outside the repos and capture its public recipient. Use `-pq=false` to match SOPS and the existing `age1...` recipient format in `k8s`:

   ```sh
   cd ~/gitops
   umask 077
   new_key="$(mktemp)"
   chmod 600 "$new_key"
   nix develop . --command age-keygen -pq=false > "$new_key"
   new_public="$(nix develop . --command age-keygen -y "$new_key")"
   ```

2. Add `$new_public` to the `k8s` `.sops.yaml` alongside the old recipient. Keep both recipients through verification, for example:

   ```yaml
   keys:
     - &flux-old age1...
     - &flux-new age1...
   creation_rules:
     - path_regex: clusters/.*secret\.yaml$
       encrypted_regex: ^(data|stringData)$
       age:
         - *flux-old
         - *flux-new
   ```

   Extract the current (to-be-removed) `flux_sops_age_key` to `$old_key`, then rekey each encrypted `k8s` secret with `SOPS_AGE_KEY_FILE="$old_key"` so both old and new recipients can decrypt it:

   ```sh
   cd ~/gitops
   old_key="$(mktemp)"
   chmod 600 "$old_key"
   nix develop . --command sops -d --extract '["flux_sops_age_key"]' secrets/homelab.yaml > "$old_key"
   cd ~/k8s
   SOPS_AGE_KEY_FILE="$old_key" nix develop --command sops updatekeys --yes clusters/homelab/apps/<app>/secret.yaml
   ```

   Run the `updatekeys` command for every encrypted secret, then commit and merge the `k8s` PR. `SOPS_AGE_KEY` with the key value works as an alternative to `SOPS_AGE_KEY_FILE`; use the old key for this pass.

3. Update `flux_sops_age_key` in `gitops/secrets/homelab.yaml` to the new private key from `$new_key`. Copy only the single `AGE-SECRET-KEY-...` line, with no comments or extra newlines, so it stays a single-line value for the rendered Secret YAML:

   ```sh
   cd ~/gitops
   nix develop . --command just edit-secrets
   ```

   Replace `flux_sops_age_key` with that single line, then commit and merge the `gitops` PR. Wait for comin on `kube-1` to apply the new closure (it polls every 60 seconds); the sops template sets `restartUnits = [ "k3s.service" ]`, so k3s restarts and re-reads the rendered `flux-system/sops-age` Secret. No host switch or manual VM restart is normally needed; if a manual re-read is required, run `ssh root@kube-1 systemctl restart k3s`.

4. Verify the `flux-system/sops-age` Secret contains the new private key before removing the old recipient. This loop decodes `age.agekey` into a `0600` temporary file without printing it, derives its public key with `age-keygen -y`, and waits until it matches `$new_public`:

   ```sh
   cd ~/gitops
   export KUBECONFIG="$HOME/.kube/homelab.yaml"
   until (
     secret_key="$(mktemp)"
     trap 'rm -f "$secret_key"' EXIT
     chmod 600 "$secret_key"
     nix develop . --command kubectl -n flux-system get secret sops-age \
       -o jsonpath='{.data.age\.agekey}' | base64 -d > "$secret_key"
     printf '\n' >> "$secret_key"
     derived="$(nix develop . --command age-keygen -y "$secret_key")"
     [ "$derived" = "$new_public" ]
   ); do sleep 5; done
   ```

   A trailing newline is handled by appending one before deriving. Once the loop exits, reconcile and check Flux is Ready and workloads can consume their secrets, for example confirm a Deployment using a SOPS-encrypted Secret starts or rolls out:

   ```sh
   nix develop . --command flux reconcile kustomization flux-system --with-source
   nix develop . --command kubectl -n flux-system wait kustomization/flux-system --for=condition=Ready --timeout=120s
   ```

5. Only after verification succeeds, remove the old recipient from the `k8s` `.sops.yaml` (leave only `&flux-new`/`age: *flux-new`) and run `sops updatekeys --yes` again using the new key. Commit and merge the `k8s` PR:

   ```sh
   cd ~/k8s
   SOPS_AGE_KEY_FILE="$new_key" nix develop --command sops updatekeys --yes clusters/homelab/apps/<app>/secret.yaml
   ```

   Then remove the temporary key files and variables:

   ```sh
   rm -f "$old_key" "$new_key"
   unset old_key new_key new_public
   ```

## Security caveats

- All listed guest recipients share the same encrypted `secrets/homelab.yaml`. Every kube guest can decrypt both `k3s_cluster_token` and `flux_sops_age_key`; compromise of any guest host key exposes both. This is broad trust rather than least privilege. Split secrets or use separate recipient sets if guest trust levels diverge.
- K3s secrets-at-rest encryption is not configured. Kubernetes Secrets are stored in etcd without an encryption provider config; enable k3s secrets encryption and manage the encryption key separately if stronger at-rest protection is needed.
- k3s periodic embedded-etcd snapshots are enabled by default and stored locally under `/var/lib/rancher/k3s/server/db/snapshots` on each server, but they are not an off-host backup, are lost with the VM disk, and no off-host or retained etcd backup is configured. There is no tested in-repo restore runbook; restoring requires the complete official k3s backup/restore and HA procedures at <https://docs.k3s.io/datastore/backup-restore> and <https://docs.k3s.io/datastore/ha-embedded>. PVC or other Kubernetes state backups are not implemented; take a manual k3s etcd snapshot and copy it off-host before a k3s upgrade if you need a rollback point, and treat PVC data as unbacked-up.

## Key recovery and rotation

The admin SSH key (`~/.ssh/id_ed25519`) is the only SOPS recipient outside the VMs. An offline off-host backup of this key is required before bootstrap, host recovery, or key rotation. Copies or archives kept only on this local workspace are not sufficient or authoritative and can be lost with the workspace or VM disk. The admin key can decrypt every secret and rekey recipients. Guest SSH host keys are also recipients and can decrypt and rekey secrets from inside their guest, but they live on the VM disks. If the admin key is lost, recovery requires a surviving guest host key that is listed in `.sops.yaml` and still present on its VM disk; if the admin key and all guest host keys are lost, encrypted secrets cannot be recovered.

If you keep an encrypted archive of keys or secrets, note that this repo's SOPS/age archives are encrypted to SSH-derived recipients, not passphrase-encrypted, so restoring an archive still requires one of those recipient private keys.

Guest SSH host keys live on each VM's writable disk under `/etc/ssh/` and persist across reboots. The admin key can recover or rekey secrets, but each guest still needs its own enrolled host key on disk to decrypt secrets at activation. Back up guest host keys separately and off-host if you need the same SSH host identity or a recovery recipient after restoring a disk.

Never commit private keys to git or bake them into disk images.

### Rotating to a new guest identity

Resetting a disk/state is only a normal recovery path for joiners `kube-2` and `kube-3`. Reset one joiner at a time only after confirming the other two servers are healthy, and never start a replacement while its old Kubernetes Node or old embedded-etcd member remains.

1. On the host, stop the VM service and verify it is inactive before deleting files:

   ```sh
   sudo systemctl stop vm-kube-2.service
   systemctl is-active vm-kube-2.service
   ```

   `is-active` must report `inactive` before continuing.

2. Delete the old Kubernetes Node from a surviving server context:

   ```sh
   export KUBECONFIG="$HOME/.kube/homelab.yaml"
   kubectl delete node kube-2
   ```

   K3s normally removes the Node's etcd member when the Node object is deleted. On a surviving server (for example `kube-3`), verify the embedded-etcd member list before starting the replacement. `etcdctl` is not bundled by k3s here; provide a matching `etcdctl` on the surviving server and use the k3s etcd certificates:

   ```sh
   etcdctl --endpoints=https://127.0.0.1:2379 \
     --cacert=/var/lib/rancher/k3s/server/tls/etcd/server-ca.crt \
     --cert=/var/lib/rancher/k3s/server/tls/etcd/client.crt \
     --key=/var/lib/rancher/k3s/server/tls/etcd/client.key \
     member list
   ```

   If the old `kube-2` member is still listed, remove it with the same connection flags using `member remove <member-id>`, then repeat `member list` to verify only the remaining healthy servers remain. Do not start the fresh joiner until the stale member is gone. See <https://docs.k3s.io/datastore/ha-embedded> and <https://docs.k3s.io/datastore/backup-restore>.

3. With the VM still stopped, delete its state directory so both disk and EFI vars are regenerated from the current base image: `sudo rm -rf /var/lib/vms/kube-2`.

4. Start `sudo systemctl start vm-kube-2.service`. The fresh guest generates a new SSH host key; comin and k3s may fail until it is rekeyed.

5. Clear stale known-hosts entries (`ssh-keygen -R kube-2` and `ssh-keygen -R 10.0.0.12`), read the new guest key, and replace the existing `&kube-2` anchor value in `.sops.yaml` with the new public key. Keep the admin and all other guest recipients; replace only the `&kube-2` value and do not copy placeholders literally. Do not append duplicate anchors; the `key_groups` reference stays. Add a new anchor only when adding a new node, and remove old anchors/references when removing a node. The complete file keeps all existing anchors and references, for example:

   ```yaml
   keys:
     - &admin ssh-ed25519 AAAA... admin
     - &kube-1 ssh-ed25519 AAAA... kube-1
     - &kube-2 ssh-ed25519 AAAA... kube-2
     - &kube-3 ssh-ed25519 AAAA... kube-3
   creation_rules:
     - path_regex: secrets/.*\.yaml$
       key_groups:
         - age:
             - *admin
             - *kube-1
             - *kube-2
             - *kube-3
   ```

6. Re-wrap the secrets from the dev shell using the admin key or another current recipient key, commit the updated `.sops.yaml` and `secrets/homelab.yaml`, and merge the PR. Comin applies the updated secret and k3s joins using its configured `serverAddr`:

   ```sh
   nix develop . --command sops updatekeys --yes secrets/homelab.yaml
   ```

7. Verify `kubectl get nodes`, verify the etcd member list shows three healthy members again, and verify Flux and workloads are healthy before touching another server. A manual guest switch, if needed, runs on a NixOS host from the `gitops` checkout (not inside `nix develop`):

   ```sh
   nixos-rebuild switch --flake .#kube-2 --target-host root@10.0.0.12
   ```

Do not reset `kube-1` standalone. `kube-1` has `clusterInit = true` and no `serverAddr`; wiping its disk starts a fresh embedded-etcd cluster and breaks `kube-2` and `kube-3`. Deleting a VM disk does not remove that node's etcd member from the remaining cluster.

There is no tested in-repo snapshot restore runbook yet. Local k3s snapshots under `/var/lib/rancher/k3s/server/db/snapshots` live on the guest disk, are lost with the VM disk, and are not an off-host backup. Restoring from an embedded-etcd snapshot requires the complete official k3s backup/restore and HA procedure (coordinated stopping of all servers, token handling, restoring on `kube-1` with `--cluster-reset --cluster-reset-restore-path`, and peer state handling for other servers) at <https://docs.k3s.io/datastore/backup-restore> and <https://docs.k3s.io/datastore/ha-embedded>. Do not improvise a partial restore from this repo.

The documented fallback for a lost `kube-1` is rebuilding all three nodes together: stop all three VM services and verify they are inactive, remove all three `/var/lib/vms/kube-*` state directories, clear stale known_hosts entries for the guest names and IPs before booting the wiped VMs (or use `ssh -o UserKnownHostsFile=/dev/null -o StrictHostKeyChecking=no`), boot each VM briefly to collect new SSH host keys, and stop all three again. Replace the values of the existing `&kube-1`, `&kube-2`, and `&kube-3` anchors in `.sops.yaml` (do not append duplicates), run `sops updatekeys --yes secrets/homelab.yaml`, and merge the PR. Host comin and base-image changes do not update existing copy-once VM disks; each guest converges when its own comin pulls the merged repo and switches the guest closure. Start `vm-kube-1.service` first and wait for Ready and Flux Ready, then start `kube-2` and `kube-3` one at a time and verify nodes, etcd members, Flux, and workloads. See [Upgrading](upgrading.md#kube-1-and-etcd-restore) and the `gitops` README for the full sequence. There is no host recipient to rotate because the host has no SOPS secrets.
