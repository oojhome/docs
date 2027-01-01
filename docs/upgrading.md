# Upgrading

Normal updates go through `gitops` `main`. No deploy-rs, no Colmena.

- comin on the host and guests polls every 60s and applies the matching `nixosConfigurations.<hostname>`.
- For risky changes, push a `testing-<hostname>` branch. comin applies it with `switch-to-configuration test`, so a reboot goes back to the previous generation. Merge to `main` and delete the testing branch when you're happy.
- `main` applies with `switch`. comin doesn't reboot for you.

Manual recovery:

```sh
# host, on homelab-wsl
just switch
just bootstrap

# guest, run on homelab-wsl
nixos-rebuild switch --flake .#kube-1 --target-host root@10.0.0.11
```

The VMs are `-nographic`, so no console or boot menu. If a guest can't boot or reach SSH, fix it from the host.

VM CPU/memory/MAC/disk changes are host unit changes. Host switches don't restart running VMs, so restart one at a time:

```sh
sudo systemctl restart vm-kube-1.service
```

`diskSize` only affects new base images. Existing disks are copied once and never resized.

## Rolling reboots

Reboot `kube-2`, then `kube-3`, and `kube-1` last. Before `kube-1`, point a copy of kubeconfig at `kube-2`:

```sh
sed 's#https://10.0.0.11:6443#https://10.0.0.12:6443#' ~/.kube/homelab.yaml > /tmp/kube-2.yaml
chmod 600 /tmp/kube-2.yaml
export KUBECONFIG=/tmp/kube-2.yaml
```

Then per node:

```sh
kubectl drain kube-2 --ignore-daemonsets --delete-emptydir-data
ssh root@10.0.0.12 reboot
# wait for it to leave and rejoin Ready
ssh root@10.0.0.12 systemctl is-active k3s
kubectl uncordon kube-2
```

One at a time. Don't uncordon until `k3s` and the API are healthy. Run `just kubeconfig` when done.

## Resetting a joiner

Only `kube-2` and `kube-3` are normal reset candidates, one at a time with the other two healthy. Stop and verify the VM is down, delete the old Node, make sure its etcd member is gone from a surviving server, wipe `/var/lib/vms/<name>`, start it, re-enroll the new key, rekey, merge, and let comin apply.

`etcdctl` isn't bundled with k3s. Use a matching binary on a surviving server with the k3s etcd certs and check `member list` before starting the replacement. Exact commands are in the `gitops` README.

## kube-1 and etcd

Don't reset `kube-1` alone. It's `clusterInit`; a wiped disk starts a new etcd cluster and breaks `kube-2/3`. Deleting a VM disk also doesn't remove its etcd member.

There's no tested in-repo restore runbook. Local k3s snapshots live under `/var/lib/rancher/k3s/server/db/snapshots`, but they're on the VM disk and nothing copies them off-host. If you need a restore, use the full official [k3s backup/restore](https://docs.k3s.io/datastore/backup-restore) and [HA](https://docs.k3s.io/datastore/ha-embedded) docs. Don't improvise half of it.

If `kube-1` is gone, rebuild all three: stop all VMs, wipe all state, boot each briefly to get new host keys, collect them, stop, rekey, start `kube-1` first, then `kube-2`/`kube-3` one at a time. Full sequence in the `gitops` README.

## k3s upgrades

Don't restart all three at once.

1. Test on `kube-1` with a `testing-kube-1` branch. `test` mode checks runtime health, not reboot safety.
2. Suspend comin on `kube-2` and `kube-3`.
3. Merge to `main` and delete the testing branch. Let `kube-1` apply it and check.
4. If a reboot is needed, rolling reboot and resume comin on each joiner one at a time. Otherwise resume them one at a time and check health.
5. Check `comin status` on all three.

Want a rollback point? Take a manual etcd snapshot and copy it off-host. Local snapshots aren't backups.

## Rollback

Comin doesn't auto rollback. Fix forward with a commit, or use `just switch` / guest `nixos-rebuild` if the node still has network. If it doesn't, use the recovery notes above.
