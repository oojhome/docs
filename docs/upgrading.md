# Upgrading

## NixOS hosts and VMs

Normal updates flow through `gitops` `main` and comin; there is no deploy-rs or Colmena:

- `comin` on the host and all kube VMs polls the public `gitops` repo every 60 seconds and applies the matching `nixosConfigurations.<hostname>`.
- Risky changes: push a `testing-<hostname>` branch first; comin applies it with `switch-to-configuration test`, so a reboot returns to the previous generation. After testing, merge to `main` and delete or reset the testing branch (for example `git push origin --delete testing-kube-1`) so comin stops tracking it and returns to `main`.
- Normal rollout: merge to `main`; comin applies `switch` on the next poll.
- Manual host recovery: `just switch` manually switches `homelab-wsl` with a warning and confirmation prompt, and `just bootstrap` switches the host and waits for k3s nodes and Flux. `homelab-wsl` is the only host.
- Manual guest recovery: run on a NixOS host (for example `homelab-wsl`) from the `gitops` checkout. `nixos-rebuild` is a NixOS command and is not provided by the `gitops` dev shell:

  ```sh
  nixos-rebuild switch --flake .#kube-1 --target-host root@10.0.0.11
  nixos-rebuild switch --flake .#kube-2 --target-host root@10.0.0.12
  nixos-rebuild switch --flake .#kube-3 --target-host root@10.0.0.13
  ```

  The VMs run `-nographic`, so there is no interactive VM console or boot menu. Remote `nixos-rebuild` requires the guest to boot and reach the local bridge over SSH. If guest networking or boot is broken, use host-level recovery on `homelab-wsl` as described in [Reset and recovery](#reset-and-recovery).

- Restart-required host changes (VM memory/CPU, QEMU args): host switches do not restart running VMs (`restartIfChanged = false`). Each VM runs as a `vm-kube-N` systemd unit on the host; restart the affected unit deliberately, one VM at a time, for example `sudo systemctl restart vm-kube-1`. VM base images are copied into each VM disk once.

## Reset and recovery

### Resetting a joiner

Resetting a VM is destructive and is only a normal recovery path for joiners `kube-2` and `kube-3`. Reset one joiner at a time only after confirming the other two servers are healthy, and never start a replacement while its old Kubernetes Node or old embedded-etcd member remains:

1. On the host, stop the VM service and verify it is inactive before deleting any files:

   ```sh
   sudo systemctl stop vm-kube-2.service
   systemctl is-active vm-kube-2.service
   ```

   `is-active` must report `inactive` before continuing.

2. Remove the old Kubernetes Node from a surviving server context:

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

   If the old `kube-2` member is still listed, remove it with the same connection flags using `member remove <member-id>`, then repeat `member list` to verify only the remaining healthy servers remain. Do not start the fresh joiner until the stale member is gone. Consult the official k3s docs at <https://docs.k3s.io/datastore/ha-embedded> and <https://docs.k3s.io/datastore/backup-restore> before proceeding if unsure.

3. With the VM still stopped, delete its state directory so both disk and EFI vars are regenerated from the current base image:

   ```sh
   sudo rm -rf /var/lib/vms/kube-2
   ```

4. Start `sudo systemctl start vm-kube-2.service`. The fresh guest generates a new SSH host key; comin and k3s may fail until it is rekeyed.

5. Clear stale known-hosts entries, read the new guest key, replace the existing `&kube-2` anchor value in `.sops.yaml` (do not append duplicate anchors; the `key_groups` reference stays), run `nix develop . --command sops updatekeys --yes secrets/homelab.yaml`, commit and merge the PR, and let comin apply the updated secret. The guest then joins using its configured `serverAddr`. See [Rotating to a new guest identity](secrets-and-backups.md#rotating-to-a-new-guest-identity).

6. Verify `kubectl get nodes`, verify the etcd member list shows three healthy members again, and verify Flux and workloads are healthy before touching another server.

### kube-1 and etcd restore

Do not reset `kube-1` standalone. `kube-1` has `clusterInit = true` and no `serverAddr`; wiping its disk starts a fresh embedded-etcd cluster and breaks `kube-2` and `kube-3`. Deleting a VM disk does not remove that node's etcd member from the remaining cluster, so membership cleanup or restore must be handled separately.

There is no tested in-repo snapshot restore runbook yet. K3s default local snapshots live under `/var/lib/rancher/k3s/server/db/snapshots` on the guest disk; they are not a backup, are lost with the VM disk, and no off-host backup is configured. If restoring from an embedded-etcd snapshot, use the complete official k3s backup/restore procedure end-to-end, including coordinated stopping of all servers, token handling, restoring on `kube-1` with `--cluster-reset --cluster-reset-restore-path`, and peer state handling for the other servers. See <https://docs.k3s.io/datastore/backup-restore> and <https://docs.k3s.io/datastore/ha-embedded>. Do not improvise a partial restore from this repo.

The documented fallback for a lost `kube-1` is rebuilding all three nodes together:

1. Stop all three VM services on the host and verify each reports `inactive`: `sudo systemctl stop vm-kube-1.service vm-kube-2.service vm-kube-3.service`, then `systemctl is-active vm-kube-1.service vm-kube-2.service vm-kube-3.service`.
2. Remove all three state directories `/var/lib/vms/kube-1`, `/var/lib/vms/kube-2`, and `/var/lib/vms/kube-3` while all VMs are stopped. This destroys all etcd data and old SSH host keys.
3. Clear stale known_hosts entries for all three guest names and IPs before booting the wiped VMs (or use the ephemeral SSH options below when collecting):

   ```sh
   for h in kube-1 kube-2 kube-3; do ssh-keygen -R "$h"; done
   ssh-keygen -R 10.0.0.11
   ssh-keygen -R 10.0.0.12
   ssh-keygen -R 10.0.0.13
   ```

4. Start each VM briefly so the fresh image generates its new SSH host key, then collect the keys using `-o UserKnownHostsFile=/dev/null -o StrictHostKeyChecking=no`:

   ```sh
   for h in kube-1 kube-2 kube-3; do
     ssh -o UserKnownHostsFile=/dev/null -o StrictHostKeyChecking=no root@$h \
       cat /etc/ssh/ssh_host_ed25519_key.pub
   done
   ```

   During this window comin and k3s may fail or retry because the new keys cannot decrypt the old secrets; sshd is still available.

5. Stop all three VM services again after collecting the keys.
6. Replace the values of the existing `&kube-1`, `&kube-2`, and `&kube-3` anchors in `.sops.yaml` (do not append duplicates), run `nix develop . --command sops updatekeys --yes secrets/homelab.yaml`, and merge the PR. Host comin and base-image changes do not update existing copy-once VM disks; once a wiped guest is started, its own comin pulls the merged repo and switches the guest closure with the rekeyed secret.
7. Start only `vm-kube-1.service` first and wait for `kube-1` to be Ready and Flux to be Ready on the fresh cluster.
8. Start `vm-kube-2.service` and then `vm-kube-3.service`, one at a time; verify nodes, the etcd member list, Flux, and `hello` workloads.

See the `gitops` README for the full three-node rebuild sequence and current host commands.

## Rolling reboot

Schedule kernel or bootloader reboots one node at a time in the order `kube-2`, `kube-3`, then `kube-1` last. `~/.kube/homelab.yaml` from `just kubeconfig` points at the configured bootstrap guest (`kube-1`, currently `10.0.0.11`), so do not reboot that guest until kubeconfig points at another healthy server.

For `kube-2`:

```sh
export KUBECONFIG="$HOME/.kube/homelab.yaml"
kubectl drain kube-2 --ignore-daemonsets --delete-emptydir-data
ssh root@10.0.0.12 reboot
# Wait for the node to actually leave Ready before waiting for it to return.
until [ "$(kubectl get node kube-2 -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}')" != "True" ]; do sleep 2; done
kubectl wait --for=condition=Ready node/kube-2 --timeout=300s
ssh root@10.0.0.12 systemctl is-active k3s
kubectl get --raw='/readyz?verbose'
kubectl uncordon kube-2
```

Repeat the same steps for `kube-3` using IP `10.0.0.13`. Confirm the node is Ready and `k3s` and etcd are healthy before uncordoning.

Before rebooting `kube-1` last, point kubeconfig at `kube-2`. Adjust the source and destination URLs in `sed` if your bootstrap guest IP is not `10.0.0.11`:

```sh
sed 's#https://10.0.0.11:6443#https://10.0.0.12:6443#' ~/.kube/homelab.yaml > /tmp/homelab-kube-2.yaml
chmod 600 /tmp/homelab-kube-2.yaml
export KUBECONFIG=/tmp/homelab-kube-2.yaml
kubectl drain kube-1 --ignore-daemonsets --delete-emptydir-data
ssh root@10.0.0.11 reboot
until [ "$(kubectl get node kube-1 -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}')" != "True" ]; do sleep 2; done
kubectl wait --for=condition=Ready node/kube-1 --timeout=300s
ssh root@10.0.0.11 systemctl is-active k3s
kubectl get --raw='/readyz?verbose'
kubectl uncordon kube-1
rm -f /tmp/homelab-kube-2.yaml
just kubeconfig
export KUBECONFIG="$HOME/.kube/homelab.yaml"
```

The SSH connection closing with a non-zero status during reboot is expected. The readiness loop prevents `kubectl wait` from returning on the stale Ready condition, and the `/readyz?verbose` check uses the alternate API endpoint while `kube-1` is down.

## k3s / etcd

Comin updates all three kube VMs independently. A k3s package or config bump restarts `k3s` on every node, so do not let all three apply simultaneously. k3s periodic embedded-etcd snapshots are enabled by default and stored locally on each server, but they are not an off-host backup: snapshots live on the guest disk, are lost with the VM disk, and no off-host or retained backup is configured. There is no tested in-repo restore runbook; restoring requires the complete official k3s procedure at <https://docs.k3s.io/datastore/backup-restore>. If you need a rollback point, take a manual k3s etcd snapshot and copy it off-host before starting a k3s upgrade.

1. Test the bump on `kube-1` with a `testing-kube-1` branch. comin applies it with `switch-to-configuration test`, so this checks k3s health only; test mode does not stage the bootloader and does not verify reboot-safety.
2. Suspend comin on the other nodes before merging:

   ```sh
   ssh root@10.0.0.12 comin suspend
   ssh root@10.0.0.13 comin suspend
   ```

3. Merge the bump to `main` and delete or reset `testing-kube-1` so `kube-1` stops tracking the test branch and applies `main` with `switch`. Wait until `kube-1` is Ready and etcd has quorum.
4. If the bump changes boot or kernel behavior, verify reboot-safety with the rolling reboot procedure, `kube-2` then `kube-3` then `kube-1` last. Resume comin on `kube-2` before its turn, wait for it to apply `main` and return Ready and healthy, then reboot and verify it; do the same for `kube-3`; reboot `kube-1` last with kubeconfig pointed at another node.
5. If no reboot is needed, resume comin on `kube-2` and `kube-3` one at a time and wait for each to apply `main` and return Ready and healthy before continuing.
6. Check `comin status` on each node.

## Rollback notes

Comin has no automatic post-deploy rollback yet. With healthy guest networking, recover with a follow-up commit, `just switch` for the host, or the guest `nixos-rebuild` recovery command above. For a guest that cannot boot or reach the network, use [Reset and recovery](#reset-and-recovery); there is no interactive console or boot menu. Resetting a joiner is normal, but never reset `kube-1` standalone.

## Flux and application updates

Flux upgrades and application rollouts are covered in [Kubernetes and Flux](kubernetes.md) and [Adding an application](adding-an-application.md).
