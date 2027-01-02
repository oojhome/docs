# Architecture

One bare-metal NixOS host, `homelab`, runs three microvm.nix QEMU guests that form a three-node k3s cluster with embedded etcd. The host is a hypervisor and comin controller. It does not run k3s, and the guests do not run comin.

```text
homelab (bare metal, NixOS, disko ext4 root + ESP, systemd-boot)
  host comin: polls gitops main, switches host, stages guest runners
  microvm.nix host:
    kube-1, kube-2, kube-3
      /nix/store shared read-only from host via virtiofs
      tmpfs root
      ext4 /var volume: k3s and etcd state
      ext4 /etc volume: SSH host keys, machine-id
    virbr0 bridge + host NAT, static guest addressing by MAC
```

Full details live in [Bootstrapping](bootstrapping.md), [Upgrading](upgrading.md), [Networking](networking.md), and [Kubernetes and Flux](kubernetes.md).

## Why bare metal instead of WSL

The old host was `homelab-wsl`, a NixOS-WSL box running QEMU VMs. That worked, but the whole cluster depended on Windows staying up, Windows updates not rebooting, WSL's networking and firewall behavior, and enough spare RAM/CPU for WSL, Windows, and three VMs. Nested virtualization and WSL lifecycle quirks are fine for a demo and annoying for something meant to stay up.

A bare-metal NixOS host removes the Windows layer: KVM is direct, boot and networking are normal NixOS, and recovery means rebooting the machine instead of debugging WSL. The cost is one physical machine to own and install. `homelab-wsl` is kept on the `archive` branch, and there is no state migration: the new host starts a fresh cluster.

The host layout is deliberately small: disko gives it an ext4 root plus ESP with systemd-boot, `hosts/homelab/default.nix` wires up the host, and modules cover comin, Nix GC, and the microVM host. The WAN interface is a placeholder `eno1` until the actual NIC name is known. Host comin is the only reconciler on the machine.

## Why microvm.nix

The previous guests were full qcow2 disk images with UEFI, copied once per VM. Every guest duplicated its own Nix store and OS, disk images grew and drifted from the host config, and changing guest resources or the image meant manual VM restart rituals.

microvm.nix changes the boundary:

- **Shared read-only store.** Each guest mounts the host `/nix/store` read-only through virtiofs. There is one store to build and cache, not four. Host GC also trims old guest closures, so old generations do not live forever on a guest disk.
- **Stateless OS, explicit state.** The guest root is tmpfs, recreated on every boot. Only `/var` (k3s and etcd state) and `/etc` (SSH host keys and machine-id) are persistent ext4 volumes under `/var/lib/microvms/<name>/`. This makes the guest OS disposable and the state we care about obvious. It also explains why resetting a guest is deleting its state directory: the OS comes back from the host, the volumes do not.
- **Staged runners.** A host switch writes the new runner under `/var/lib/microvms/<name>/current` but does not restart running guests (`restartIfChanged = false`). That gives us a clean split: host comin applies the host closure, and `just rollout-microvms` restarts guests one at a time with health checks. The tradeoff is that a new guest closure does nothing until its guest is restarted.
- **No guest comin.** Only the host polls git and applies NixOS. Guests cannot race each other on different commits or hold their own deploy credentials, and there is one place to check deployment state. The cost is that guest closures are staged by the host and applied by restart, not by guest-side pull.

Because the store is shared read-only, guests depend on the host store and host GC. The guest kernel includes TUN so a future NetBird client can be added without rebuilding the kernel at that point.

## Why host comin only

Comin on every node meant four pollers, four places to check, and guest-side secret decryption and activation happening independently. With the host as the sole reconciler, a merged commit causes one host switch that stages all guest runners, then a deliberate health-gated rollout. Guests still decrypt their own `sops-nix` secrets with their persistent `/etc` SSH host keys, but they do not decide when to pull or switch.

This is also why the fresh-cluster rekey flow has an extra restart step compared with the old setup: host comin can stage a rekeyed runner, but the running guest must boot it before it can decrypt the new secret.

## Why no Cachix or Attic yet

The three guests share the host store, so a binary cache would not reduce duplication inside this machine. CI checks evaluate closures but do not need to serve them back to the host; the host builds what it needs. Adding Cachix or Attic now would add another account, token, and secret to rotate for little benefit. If rebuild times or a second physical host make it worthwhile, a cache can be added later without changing the cluster shape.

## Why no separate images repo or GHCR for firmware

Container images live in `containers` because they are app-adjacent and are pushed to GHCR for k3s to pull. Router firmware is different: it is built from the same `nixpkgs` and `nix-openwrt-imagebuilder` inputs as the infra flake, consumed by a human or a script over SSH, and is not a container. Keeping the OpenWrt definition in `gitops` avoids a fourth flake and input version skew, and publishing firmware as versioned GitHub Releases with a `SHA256SUMS` asset gives a simple download and integrity story without GHCR.

Public firmware images never contain WiFi PSKs or other secrets. The initial flash from stock firmware stays manual and variant-specific because Xiaomi AX3000T stock layouts and bootloaders differ and a bad automated first flash is hard to recover remotely. Updates after that are a command (`just update-router`), not an automatic deployment.

## Why no installer ISO

The host is installed once. Booting a generic NixOS minimal image, cloning `gitops`, running disko, and `nixos-install --flake .#homelab` is enough and keeps the install path honest: disko and the flake are the source of truth. A custom Ventoy or installer ISO would be another artifact to build, test, and keep in sync for a one-time step. There is no existing state migration to preserve either.

## HA reality

Three etcd microVMs on one physical host give control-plane quorum and let one guest restart while the cluster keeps serving. They do not make the cluster highly available. Host reboot, kernel panic, power loss, host disk failure, or a bad host network change takes all three guests down together. True HA needs three physical failure domains (power, network, and hardware separated), not three VMs on one box.

The current kubeconfig points at `kube-1`; a stable VIP is future work. That means losing `kube-1` also means fixing kubeconfig before normal `kubectl` use. Inside the cluster, workloads need multiple replicas, topology spread, and PodDisruptionBudgets to survive a planned guest rollout. `local-path` storage is node-local and not replicated or backed up, so stateful apps are single-replica and not HA. More in [Kubernetes and Flux](kubernetes.md).

## Tidbits and tradeoffs

- The host is not disposable in practice because the persistent guest volumes live on its disk. Host reinstall means fresh cluster.
- Guest `/etc` volumes hold SSH host keys; wiping the volume changes the key and requires a `.sops.yaml` rekey.
- Nix GC on the host runs weekly and deletes generations older than 14 days, with store auto-optimisation. Because guests share the store, old guest closures disappear with it.
- No automatic post-deploy rollback exists: comin applies, it does not revert. Fix forward, use `testing-homelab`, or recover manually.
- `local-path` is fine for small non-critical state, but it is not a backup and not HA.
- Future NetBird would run a client in each microVM plus part of the server; the overlay must stay out of `10.0.0.0/24` and the k3s subnets. See [Networking](networking.md).
