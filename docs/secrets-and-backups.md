# Secrets and backups

SOPS/age handles secrets. k3s makes local etcd snapshots by default, but that is not a backup: they live in the guest's persistent `/var` volume on the single host, nothing copies them off-host, and a host disk or volume loss takes them with it. There are no PVC backups, no host disk backup, and no tested etcd restore runbook yet. If you need a restore, use the official [k3s backup/restore](https://docs.k3s.io/datastore/backup-restore) and [embedded etcd HA](https://docs.k3s.io/datastore/ha-embedded) docs end-to-end.

## How secrets work

Guest secrets live in `gitops/secrets/homelab.yaml`, decrypted by `sops-nix` on the k3s guests with their SSH host keys. Each guest host key lives in the persistent ext4 `/etc` volume under `/var/lib/microvms/<name>/`, so it survives guest restarts and runner updates, but not deleting the guest state directory or losing the host disk. The host has no SOPS setup and is not a recipient.

Recipients in `gitops/.sops.yaml` are your admin key and each guest host key. Any recipient can decrypt and rekey everything, so a compromised guest key exposes both the k3s token and the Flux age key. That is the current tradeoff, not least privilege.

`just edit-secrets` edits the guest secret file. It holds `k3s_cluster_token` and `flux_sops_age_key`. Keep `flux_sops_age_key` on one line so the rendered Secret YAML stays valid. `modules/secrets.nix` derives the ed25519 host key path from `services.openssh.hostKeys` and passes it to `sops.age.sshKeyFile`; there is no key conversion and no `/var/lib/sops-nix` age key.

Guests do not run comin. A merged change to `secrets/homelab.yaml` reaches a guest because host comin switches the host and stages a new guest runner, and the running guest decrypts the new closure only after it restarts. Use `just rollout-microvms` for normal secret updates on a healthy cluster. On a fresh cluster, the guest SSH host keys must be enrolled and rekeyed before the token can be decrypted; see [Bootstrapping](bootstrapping.md#fresh-cluster-keys).

## Kubernetes secrets

`flux_sops_age_key` is the private key for `k8s` SOPS. The matching public key is in `k8s/.sops.yaml`. `kube-1` renders the private key into `flux-system/sops-age` via a sops template, and Flux uses that to decrypt Kubernetes secrets.

The `k8s` rule matches `clusters/.*secret\.yaml$` and encrypts only `data` and `stringData`. The file must end in `secret.yaml`.

```sh
cd ~/k8s
# create clusters/homelab/apps/<app>/secret.yaml first
nix develop --command sops --encrypt --in-place clusters/homelab/apps/<app>/secret.yaml
```

To edit it, extract the cluster key to a temp `0600` file and point SOPS at it. Do not print it.

```sh
cd ~/gitops
umask 077
age_key="$(mktemp)"
nix develop . --command sops -d --extract '["flux_sops_age_key"]' secrets/homelab.yaml > "$age_key"
cd ~/k8s
SOPS_AGE_KEY_FILE="$age_key" nix develop --command sops clusters/homelab/apps/<app>/secret.yaml
rm -f "$age_key"
```

After merging a secret change, let Flux reconcile before restarting pods; `envFrom` does not roll pods by itself.

```sh
export KUBECONFIG="$HOME/.kube/homelab.yaml"
nix develop --command flux reconcile kustomization flux-system --with-source
nix develop --command kubectl -n flux-system wait kustomization/flux-system --for=condition=Ready --timeout=120s
nix develop --command kubectl -n <app> rollout restart deployment/<app>
```

## Rotating `flux_sops_age_key`

Keep the old key working until the new one is verified. Roughly:

1. Generate a new classic age key (`age-keygen -pq=false`). Add both recipients to `k8s/.sops.yaml`, rekey the k8s secrets with the old key, merge.
2. Put the new single-line private key into `gitops/secrets/homelab.yaml` and merge. Host comin stages the updated `kube-1` runner; roll out the microVMs (`just rollout-microvms`, with `kube-1` last) so `kube-1` boots the new closure, the sops template re-renders, and k3s restarts. There is no guest comin to apply it by itself.
3. Verify `flux-system/sops-age` now contains the new key and Flux is happy.
4. Only then remove the old recipient, rekey with the new key, and merge.

Do not remove the old recipient before step 3 succeeds. That is the whole point.

## Backups and key recovery

Your admin SSH key is the only recipient outside the guests. Keep an offline copy somewhere real, not just in this workspace. If you lose it, you need a guest host key still in its `/etc` volume and still in `.sops.yaml` to recover. Lose both and the secrets are gone.

Guest host keys live in the persistent `/etc` volumes. Reinstalling the host or deleting a guest state directory wipes them and generates a new key, so re-enroll it. The cluster's etcd data and local snapshots live in the same guest state directories on the same host disk; there is no off-host copy, so host disk loss means rebuilding the cluster from Git and re-enrolling keys.

Admin-key rotation has no tested runbook. It requires generating and rolling a new admin key, updating `adminKey` in `flake.nix`, guest authorized keys, the `&admin` anchor and `key_groups` entry in `.sops.yaml`, rekeying `secrets/homelab.yaml`, updating the offline backup, and rolling out the guests so they pick up the new authorized key.

Not done yet: k3s secrets-at-rest encryption, PVC backups, off-host etcd backups, host disk backups, and a tested `k3s_cluster_token` rotation runbook. Changing `k3s_cluster_token` requires coordinated updates and rejoin or rebuild of all servers, not just a secret edit and rolling restart.

If the repo is ever made private, comin's remote `auth.access_token_path` needs a sops-nix secret path. The host currently has no sops wiring: re-add `inputs.sops-nix.nixosModules.sops`, import `modules/secrets.nix` on the host, and add a host SSH public key recipient to `.sops.yaml` `keys` and `key_groups`, then run `sops updatekeys --yes secrets/homelab.yaml` before enabling token auth.

## Rotating a guest key

For a joiner reset, replace the existing `.sops.yaml` anchor value and keep its `key_groups` reference. Only remove an anchor and reference when you are actually removing a node.

1. Stop the guest unit on `homelab` and verify it is inactive.
2. Delete the old Kubernetes `Node` and make sure its etcd member is gone from a surviving server.
3. Delete `/var/lib/microvms/<name>` (both persistent volumes and runner state), then run `just switch` on the host to re-stage the runner link.
4. Start the guest, clear stale `known_hosts`, read the new host key, replace the anchor value, run `sops updatekeys --yes secrets/homelab.yaml`, merge, and let host comin stage the updated runner. Because guests have no comin, restart the reset guest so it boots the rekeyed closure and can decrypt the token.
5. Check nodes, etcd members, Flux, and workloads before touching another server.

Exact commands are in [Resetting a joiner](upgrading.md#resetting-a-joiner).
