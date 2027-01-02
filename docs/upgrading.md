# Upgrading

Normal updates go through `gitops` `main`. There is no deploy-rs and no Colmena. Only the host runs comin; guests have no comin and pick up new closures when their microVM is restarted.

## Update model

- Host comin on `homelab` polls every 60 seconds and applies `nixosConfigurations.homelab`.
- For risky changes, push a `testing-homelab` branch. Comin applies it with `switch-to-configuration test`, so the host bootloader is left untouched and a host reboot returns to the previous host generation. Merge to `main` and delete the testing branch when you are happy. Remember that a host switch also stages guest runners; running guests still do not change until restarted.
- `main` applies with `switch`. Comin does not reboot the host for you.

A host switch updates host services and writes new guest runners under `/var/lib/microvms/<name>/current`. The guest units have `restartIfChanged = false`, so a host switch never restarts running guests. That is why guest closure updates, resource changes, MAC changes, and rekeyed secrets need a rollout or restart.

## Rolling out microVMs

Use `just rollout-microvms` on `homelab` after host comin has staged the new runners. The script restarts `kube-2`, then `kube-3`, then `kube-1` one at a time. Before each restart it drains the node, and it waits for the Node to be Ready and the API to answer before continuing. `kube-1` is last because kubeconfig currently points at its API server.

```sh
just rollout-microvms
```

Never restart all three guests at once. One at a time keeps etcd quorum and lets you stop if the first node does not come back healthy. Resource changes, MAC changes, and guest closure changes are all staged-only until the matching guest restarts. A changed `vcpu`, `mem`, `cpuQuota`, `memoryHigh`, or `mac` therefore needs a rollout too. Keep the etcd server count odd; even-sized groups do not improve failure tolerance.

After `kube-1` restarts, refresh kubeconfig and check health:

```sh
just kubeconfig
export KUBECONFIG="$HOME/.kube/homelab.yaml"
just status
```

## Manual recovery

Host recovery, on `homelab`:

```sh
just switch
just bootstrap
```

`just switch` checks that the current static hostname is `homelab`, asks for confirmation, and switches the host. It refuses other hostnames. `just bootstrap` runs that switch and then waits for the configured guest count to be Ready and Flux to be Ready. Both are bootstrap/recovery paths; normal changes come from merging to `main`.

Guest recovery happens from the host. Guests are headless microVMs with a read-only shared `/nix/store` and no guest comin, so `nixos-rebuild --target-host` cannot switch them in place. A host switch stages the new runner under `/var/lib/microvms/<name>/current`; restart the affected guest with `sudo systemctl restart microvm@<name>.service` (or use `just rollout-microvms` on a healthy cluster). If a guest cannot boot or its networking is broken, recover from the host, including a joiner reset if needed. Do not reset `kube-1` standalone; it needs the full three-node rebuild or the official snapshot-restore procedure.

Host reboot is the big caveat: `homelab` is a single physical failure domain. A host reboot, kernel update, power loss, or host disk failure stops all three guests together. Host kernel and bootloader changes need a controlled host reboot that comin will not perform. Guests come back from the staged runners, but expect downtime and a full etcd/API restart. Plan host reboots during a quiet window, and remember that guest workloads need their own replication and disruption budgets if they should survive a node restart.

Host Nix GC is automatic: weekly, deleting generations older than 14 days, with store auto-optimisation. Because guests mount the host store read-only, host GC also removes old guest closures. Do not pin old guest generations indefinitely on the host.

## Rollback

Comin does not auto-rollback. Fix forward with a commit, or use `just switch` for the host while it still has network access. If a guest cannot boot, recover from the host, including a reset as below.

For host changes tested on `testing-homelab`, `test` mode leaves the bootloader alone, so a host reboot returns to the previous host generation. That does not roll back a guest that was already restarted onto a staged runner; revert the commit and roll the guest again, or fix forward. A root filesystem or kernel regression that leaves the host unreachable needs console recovery, not comin.

## Resetting a joiner

Only `kube-2` and `kube-3` are normal reset candidates. Reset one at a time, and only after confirming the other two servers are healthy. A reset destroys that guest's `/var` and `/etc` volumes, so its etcd data and old SSH host key are gone. Never start a replacement while its old Kubernetes Node or old embedded-etcd member remains.

1. On `homelab`, stop the guest unit and verify it is inactive before deleting files:

   ```sh
   sudo systemctl stop microvm@kube-2.service
   systemctl is-active microvm@kube-2.service
   ```

   `is-active` must report `inactive` before continuing. Unit names follow the guest name; list `microvm*` units if yours differ.

2. Remove the old Kubernetes Node using a surviving server context:

   ```sh
   export KUBECONFIG="$HOME/.kube/homelab.yaml"
   kubectl delete node kube-2
   ```

   k3s normally removes the Node's etcd member when the Node object is deleted. On a surviving server (for example `kube-3`), verify the embedded-etcd member list before starting the replacement. `etcdctl` is not bundled with k3s in this repo; provide a matching binary on the surviving server and use the k3s etcd certificates:

   ```sh
   etcdctl --endpoints=https://127.0.0.1:2379 \
     --cacert=/var/lib/rancher/k3s/server/tls/etcd/server-ca.crt \
     --cert=/var/lib/rancher/k3s/server/tls/etcd/client.crt \
     --key=/var/lib/rancher/k3s/server/tls/etcd/client.key \
     member list
   ```

   If the old `kube-2` member is still listed, remove it with the same connection flags using `member remove <member-id>`, then run `member list` again and verify only the remaining healthy servers are listed. If unsure, read the official [k3s embedded etcd HA](https://docs.k3s.io/datastore/ha-embedded) and [backup/restore](https://docs.k3s.io/datastore/backup-restore) docs before proceeding. Do not start the fresh joiner until the stale member is gone.

3. With the guest still stopped, delete its microVM state directory so both persistent ext4 volumes and the runner state are recreated:

   ```sh
   sudo rm -rf /var/lib/microvms/kube-2
   ```

   A host switch stages `/var/lib/microvms/kube-2/current` again, so run `just switch` on `homelab` after removing the directory (comin only runs when `main` changes). Remember that a host switch does not restart guests.

4. Start the guest:

   ```sh
   sudo systemctl start microvm@kube-2.service
   ```

   The fresh `/etc` volume generates a new SSH host key. The guest cannot decrypt `k3s_cluster_token` yet; sshd is still available.

5. Remove stale known-hosts entries (`ssh-keygen -R kube-2` and `ssh-keygen -R 10.0.0.12`), read the new key from `root@kube-2`, replace the value of the existing `&kube-2` anchor in `.sops.yaml` (do not append duplicates; the `key_groups` reference stays), run `sops updatekeys --yes secrets/homelab.yaml`, and merge the PR. Host comin stages the updated runner. Guests have no comin, so restart `kube-2` once more so it boots the closure with the rekeyed secret and joins `kube-1` using its configured `serverAddr`. Restarting only the reset guest is fine here; the normal `just rollout-microvms` health gate assumes a healthy cluster.

6. Verify `kubectl get nodes`, verify the etcd member list shows three healthy members again, and verify Flux and workloads are healthy before touching another server.

## kube-1 and etcd

Do not reset `kube-1` standalone. It has `clusterInit = true` and no `serverAddr`; wiping its volume starts a fresh embedded-etcd cluster and breaks `kube-2`/`kube-3`. Deleting a volume also does not remove its etcd member.

There is no tested in-repo snapshot restore runbook. k3s default local snapshots live under `/var/lib/rancher/k3s/server/db/snapshots` inside the guest's persistent `/var` volume, so they survive a guest restart, but they live on the single host and nothing copies them off-host. They are not a backup. If you need a restore, use the complete official [k3s backup/restore](https://docs.k3s.io/datastore/backup-restore) and [embedded etcd HA](https://docs.k3s.io/datastore/ha-embedded) docs end-to-end, including coordinated stopping of all servers, token handling, restoring on `kube-1` with `--cluster-reset --cluster-reset-restore-path`, and peer state handling. Do not improvise a partial restore.

The documented fallback for a lost `kube-1` is rebuilding all three nodes together:

1. Stop all three guest units on `homelab` and verify each reports `inactive`:

   ```sh
   sudo systemctl stop microvm@kube-1.service microvm@kube-2.service microvm@kube-3.service
   systemctl is-active microvm@kube-1.service microvm@kube-2.service microvm@kube-3.service
   ```

2. Remove all three microVM state directories while stopped: `sudo rm -rf /var/lib/microvms/kube-1 /var/lib/microvms/kube-2 /var/lib/microvms/kube-3`. This destroys all etcd data and old SSH host keys in the `/var` and `/etc` volumes. Run `just switch` on `homelab` to re-stage the runner link for each guest.

3. Clear stale known-hosts entries for all three guest names and addresses. Start each guest briefly so the fresh `/etc` volume generates its new SSH host key, collect `root@kube-1`, `root@kube-2`, and `root@kube-3` keys using `-o UserKnownHostsFile=/dev/null -o StrictHostKeyChecking=no`, then stop all three again. During this window the guests cannot decrypt the old secrets; sshd is still available.

4. Replace the values of the existing `&kube-1`, `&kube-2`, and `&kube-3` anchors in `.sops.yaml` (do not append duplicates), run `sops updatekeys --yes secrets/homelab.yaml`, and merge the PR. Host comin stages the rekeyed runners.

5. Start `kube-1` first and wait for it to be Ready and Flux to be Ready on the fresh cluster:

   ```sh
   sudo systemctl start microvm@kube-1.service
   ```

6. Start `kube-2` and then `kube-3`, one at a time, verifying nodes, the etcd member list, Flux, and hello workloads after each.

Do not delete or reseed the volumes after rekeying or the SSH host keys change again. Because guests have no comin, each guest must be started or restarted after its updated runner is staged; a host switch alone does not switch a running guest.

## k3s upgrades

K3s upgrades still skip no minor versions and restart one server at a time. All guest runners can be staged together by a host switch, but none take effect until that guest restarts, so you control the rollout order.

1. Test risky bumps on `kube-1` first using a `testing-homelab` branch. Host comin stages the test runners in test mode; restart only `kube-1` and verify the API, etcd, and workloads before continuing. If it fails, revert the branch and re-stage the previous runner. Remember that test mode protects the host bootloader, not a guest you have already restarted.
2. Merge to `main` and let host comin stage the stable runners. On `kube-1` the closure may already match the test runner.
3. Restart the remaining servers one at a time with health checks. For an already healthy cluster, `just rollout-microvms` does the standard `kube-2`, `kube-3`, `kube-1` order with drain and Ready/API checks. If a k3s bump needs `kube-1` first, restart each guest individually with the same drain and health checks, never all at once.
4. Check nodes, etcd members, Flux, workloads, and host `comin status` after each restart. Guests have no comin, so do not look for guest-side comin status.

If you want a rollback point, take a manual etcd snapshot and copy it off-host before risking an upgrade. Local snapshots on the persistent `/var` volume are not backups.
