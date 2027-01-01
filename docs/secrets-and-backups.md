# Secrets and backups

SOPS/age for secrets. k3s makes local etcd snapshots by default, but that's not a backup: they live on the VM disk, die with it, and nothing copies them off-host. No PVC backups and no tested etcd restore runbook yet. If you need a restore, use the official [k3s backup/restore](https://docs.k3s.io/datastore/backup-restore) and [embedded etcd HA](https://docs.k3s.io/datastore/ha-embedded) docs.

## How secrets work

Guest secrets live in `gitops/secrets/homelab.yaml`, decrypted by `sops-nix` on the k3s guests with their SSH host keys. The host has no SOPS setup and isn't a recipient.

Recipients in `gitops/.sops.yaml`: your admin key and each guest host key. Any recipient can decrypt and rekey everything, so a compromised guest key exposes both the k3s token and the Flux age key. That's the current tradeoff.

`just edit-secrets` edits the guest secret file. It holds `k3s_cluster_token` and `flux_sops_age_key`. Keep `flux_sops_age_key` on one line so the rendered Secret YAML stays valid.

## Kubernetes secrets

`flux_sops_age_key` is the private key for `k8s` SOPS. The matching public key is in `k8s/.sops.yaml`. `kube-1` renders the private key into `flux-system/sops-age` via a sops template, and Flux uses that to decrypt Kubernetes secrets.

The `k8s` rule matches `clusters/.*secret\.yaml$` and encrypts only `data` and `stringData`. The file must end in `secret.yaml`.

```sh
cd ~/k8s
# create clusters/homelab/apps/<app>/secret.yaml first
nix develop --command sops --encrypt --in-place clusters/homelab/apps/<app>/secret.yaml
```

To edit it, extract the cluster key to a temp `0600` file and point SOPS at it. Don't print it.

```sh
cd ~/gitops
umask 077
age_key="$(mktemp)"
nix develop . --command sops -d --extract '["flux_sops_age_key"]' secrets/homelab.yaml > "$age_key"
cd ~/k8s
SOPS_AGE_KEY_FILE="$age_key" nix develop --command sops clusters/homelab/apps/<app>/secret.yaml
rm -f "$age_key"
```

After merging a secret change, let Flux reconcile before restarting pods; `envFrom` doesn't roll pods by itself.

```sh
export KUBECONFIG="$HOME/.kube/homelab.yaml"
nix develop --command flux reconcile kustomization flux-system --with-source
nix develop --command kubectl -n flux-system wait kustomization/flux-system --for=condition=Ready --timeout=120s
nix develop --command kubectl -n <app> rollout restart deployment/<app>
```

## Rotating `flux_sops_age_key`

Keep the old key working until the new one is verified. Roughly:

1. Generate a new classic age key (`age-keygen -pq=false`). Add both recipients to `k8s/.sops.yaml`, rekey the k8s secrets with the old key, merge.
2. Put the new single-line private key into `gitops/secrets/homelab.yaml` and merge. `kube-1` comin applies it, and the sops template restarts k3s.
3. Verify `flux-system/sops-age` now contains the new key and Flux is happy.
4. Only then remove the old recipient, rekey with the new key, and merge.

Don't remove the old recipient before step 3 succeeds. That's the whole point.

## Backups and key recovery

Your admin SSH key is the only recipient outside the VMs. Keep an offline copy somewhere real, not just in this workspace. If you lose it, you need a guest host key still on its VM disk and still in `.sops.yaml` to recover. Lose both and the secrets are gone.

Guest host keys live on the VM disks. Wiping a disk generates a new key, so re-enroll it.

Not done yet: k3s secrets-at-rest encryption, PVC backups, off-host etcd backups, and a tested `k3s_cluster_token` rotation runbook.

## Rotating a guest key

For a joiner reset, replace the existing `.sops.yaml` anchor value and keep its `key_groups` reference. Only remove an anchor and reference when you're actually removing a node.

1. Stop the VM and verify it's inactive.
2. Delete the old Kubernetes `Node` and make sure its etcd member is gone from a surviving server.
3. Delete `/var/lib/vms/<name>`.
4. Start the VM, clear stale `known_hosts`, read the new host key, replace the anchor value, run `sops updatekeys --yes secrets/homelab.yaml`, merge, and let comin apply it.
5. Check nodes, etcd members, Flux, and workloads before touching another server.

Exact commands are in [Resetting a joiner](upgrading.md#resetting-a-joiner).
