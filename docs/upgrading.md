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

- Restart-required host changes (VM memory/CPU, QEMU args): host switches do not restart running VMs (`restartIfChanged = false`). Each VM runs as a `vm-kube-N` systemd unit on the host; restart the affected unit deliberately, one VM at a time, for example `sudo systemctl restart vm-kube-1`. VM base images are copied into each VM disk once.
- Kernel/bootloader updates: schedule a manual rolling reboot, one node at a time:

  ```sh
  export KUBECONFIG="$HOME/.kube/homelab.yaml"
  kubectl drain kube-1 --ignore-daemonsets --delete-emptydir-data
  ssh root@10.0.0.11 reboot
  kubectl wait --for=condition=Ready node/kube-1 --timeout=300s
  ssh root@10.0.0.11 systemctl is-active k3s
  kubectl get --raw='/readyz?verbose'
  kubectl uncordon kube-1
  ```

  Confirm the node is Ready and etcd is healthy before uncordoning. Repeat for `kube-2` (`10.0.0.12`) and `kube-3` (`10.0.0.13`).

## k3s / etcd

Comin updates all three kube VMs independently. A k3s package/config bump restarts `k3s` on every node, so do not let all three apply simultaneously.

1. Test the bump on one node with a `testing-kube-1` branch; verify it is healthy and reboot-safe, then merge and delete the testing branch as above.
2. On the other two nodes, suspend comin (`ssh root@10.0.0.12 comin suspend` and `ssh root@10.0.0.13 comin suspend`) before merging the bump to `main`.
3. Let `kube-1` apply `main`; wait until it is Ready and etcd has quorum.
4. Resume comin on `kube-2`; wait for Ready/etcd health.
5. Resume comin on `kube-3`; wait for Ready/etcd health.
6. `comin resume` is per-node; check `comin status` on each node.

## Rollback notes

Comin has no automatic post-deploy rollback yet. For a bad `main` change, recover with a follow-up commit, console/boot-menu generation selection, `just switch` for the host, or the guest recovery command above.

## Flux and application updates

Flux upgrades and application rollouts are covered in [Kubernetes and Flux](kubernetes.md) and [Adding an application](adding-an-application.md).
