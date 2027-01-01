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

  The VMs run `-nographic`, so there is no interactive VM console or boot menu. If guest networking or boot is broken, remote `nixos-rebuild` and guest-side generation selection are unavailable; use host-level recovery on `homelab-wsl`, including stopping the `vm-kube-N` service and resetting `/var/lib/vms/<name>/` if needed. Resetting a joiner (`kube-2` or `kube-3`) is the normal reset path: it is destructive, removes its disk state, and generates a new SSH host key that must be enrolled before it can rejoin. Deleting a VM disk does not remove that node's etcd member from the remaining cluster; clean up the old etcd membership separately before rejoining. Do not reset `kube-1` standalone: `kube-1` has `clusterInit = true` and no `serverAddr`, so wiping its disk starts a fresh embedded-etcd cluster and breaks `kube-2` and `kube-3`. Recover `kube-1` by restoring an etcd snapshot with `k3s server --cluster-reset --cluster-reset-restore-path <snapshot>` or by rebuilding all three nodes together; deleting a disk never removes a member from remaining etcd membership, so membership cleanup or restore must be handled explicitly. See the `gitops` README for the full procedure.

- Restart-required host changes (VM memory/CPU, QEMU args): host switches do not restart running VMs (`restartIfChanged = false`). Each VM runs as a `vm-kube-N` systemd unit on the host; restart the affected unit deliberately, one VM at a time, for example `sudo systemctl restart vm-kube-1`. VM base images are copied into each VM disk once.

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

Before rebooting `kube-1` last, point kubeconfig at `kube-2`:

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

Comin updates all three kube VMs independently. A k3s package or config bump restarts `k3s` on every node, so do not let all three apply simultaneously. k3s periodic embedded-etcd snapshots are enabled by default and stored locally on each server, but there is no configured off-host or retained backup and no full etcd backup/restore runbook yet. The `gitops` README notes manual restore with `k3s server --cluster-reset --cluster-reset-restore-path <snapshot>`, but snapshot availability is not guaranteed; take a manual k3s etcd snapshot and copy it off-host before starting a k3s upgrade if you need a rollback point.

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

Comin has no automatic post-deploy rollback yet. With healthy guest networking, recover with a follow-up commit, `just switch` for the host, or the guest `nixos-rebuild` recovery command above. For a guest that cannot boot or reach the network, there is no interactive console or boot menu; recover from the host by stopping its `vm-kube-N` service and resetting `/var/lib/vms/<name>/` if needed, then re-enroll its new SSH host key before rejoining. Deleting a VM disk does not remove its etcd member from the remaining cluster, so remove the old membership separately. Resetting a disk is only the normal path for joiners `kube-2` and `kube-3`; do not reset `kube-1` standalone because `clusterInit = true` starts a fresh etcd cluster and breaks the joiners. Recover `kube-1` by restoring an etcd snapshot through `k3s server --cluster-reset --cluster-reset-restore-path <snapshot>` or by rebuilding all three nodes together; disk deletion alone does not clean up etcd membership.

## Flux and application updates

Flux upgrades and application rollouts are covered in [Kubernetes and Flux](kubernetes.md) and [Adding an application](adding-an-application.md).
