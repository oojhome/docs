# Upgrading

## NixOS hosts and VMs

Normal updates flow through `gitops` `main` and comin:

- risky changes: push a `testing-<hostname>` branch first; comin applies it with `switch-to-configuration test`, so a reboot returns to the previous generation
- normal rollout: merge to `main`; comin applies `switch` on the next poll
- manual host recovery: `just switch homelab-wsl` runs the guarded host switch, and `just bootstrap` switches the host and waits for k3s, Flux, and `hello`
- manual guest recovery: from the gitops dev shell run `nixos-rebuild switch --flake .#kube-1 --target-host root@10.0.0.11`, adjusting the attribute and IP for `kube-2` (`10.0.0.12`) or `kube-3` (`10.0.0.13`)
- restart-required host changes (VM memory/CPU, QEMU args): host switches do not restart running VMs (`restartIfChanged = false`); restart each affected VM service deliberately, one VM at a time. VM memory uses `MemoryHigh` as a soft throttle, so guests reclaim memory under pressure instead of being hard-killed
- kernel/bootloader updates: schedule a manual rolling reboot; drain/cordon, reboot, wait for Ready and etcd health, then uncordon one kube node at a time

There is no deploy-rs or Colmena. `comin` pull is the normal deploy path, with the manual commands above for bootstrap and recovery.

## k3s / etcd

Comin updates all three kube VMs independently. A k3s package/config bump restarts `k3s` on every node, so do not let all three apply simultaneously.

1. Test the bump on one node with a `testing-kube-1` branch; verify it is healthy and reboot-safe.
2. On the other two nodes, suspend comin (`ssh root@10.0.0.12 comin suspend` and `ssh root@10.0.0.13 comin suspend`) before merging the bump to `main`.
3. Let `kube-1` apply `main`; wait until it is Ready and etcd has quorum.
4. Resume comin on `kube-2`; wait for Ready/etcd health.
5. Resume comin on `kube-3`; wait for Ready/etcd health.
6. `comin resume` is per-node; check `comin status` on each node.

## Rollback notes

Comin has no automatic post-deploy rollback yet. For a bad `main` change, recover with a follow-up commit, console/boot-menu generation selection, `just switch homelab-wsl` for the host, or `nixos-rebuild switch --flake .#kube-N --target-host root@10.0.0.11` for a guest.

## Flux and application updates

Flux upgrades and application rollouts are covered in [Kubernetes and Flux](kubernetes.md) and [Adding an application](adding-an-application.md).
