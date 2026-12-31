# Upgrading

## NixOS hosts and VMs

Normal updates flow through `gitops` `main` and comin:

- risky changes: push a `testing-<hostname>` branch first; comin applies it with `switch-to-configuration test`, so a reboot returns to the previous generation
- normal rollout: merge to `main`; comin applies `switch` on the next poll
- restart-required host changes (VM memory/CPU, QEMU args): host switches do not restart running VMs (`restartIfChanged = false`); restart each affected `vm-<name>` service deliberately, one VM at a time
- kernel/bootloader updates: schedule a manual rolling reboot; drain/cordon, reboot, wait for Ready and etcd health, then uncordon one kube node at a time

## k3s / etcd

Comin updates all three kube VMs independently. A k3s package/config bump restarts `k3s` on every node, so do not let all three apply simultaneously.

1. Test the bump on one node with a `testing-kube-1` branch; verify it is healthy and reboot-safe.
2. On the other two nodes, suspend comin (`comin suspend`) before merging the bump to `main`.
3. Let `kube-1` apply `main`; wait until it is Ready and etcd has quorum.
4. Resume comin on `kube-2`; wait for Ready/etcd health.
5. Resume comin on `kube-3`; wait for Ready/etcd health.
6. `comin resume` is per-node; check `comin status` on each node.

## Rollback notes

Comin has no automatic post-deploy rollback yet. For a bad `main` change, recover with a follow-up commit, console/boot-menu generation selection, or the `deploy-rs` break-glass path (`just deploy <node>`).
