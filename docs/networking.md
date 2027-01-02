# Networking

The network is deliberately small: one isolated host bridge with NAT for the microVMs, static addressing matched by MAC, and no per-guest host network devices. `network.nix` is the single source for the shared `gateway` (`10.0.0.1`), `prefixLength` (`24`), and `dns` (`1.1.1.1`, `8.8.8.8`).

## Host side

`hosts/homelab/default.nix` calls the WAN interface `eno1` as a placeholder. Change it to the real interface name before installing if your NIC differs. Traffic from the guest bridge is masqueraded out that interface through host NAT.

Guests attach to `virbr0`, an isolated bridge on the host with address `10.0.0.1/24`. The host does not declare tap netdevs or per-guest host networkd configs for the microVMs. Each guest is just a virtio NIC on `virbr0` with a fixed MAC address. `modules/microvm-host.nix` owns the bridge, NAT, and host `/etc/hosts` entries mapping guest names to their IPs. Because `virbr0` is isolated, guests can talk to each other and reach the internet through NAT, but the LAN cannot initiate connections to guests unless a host forward is added later.

The host firewall is enabled; `services.openssh` opens SSH for admin access, and NAT rules have to load on boot. Guests also have the NixOS firewall enabled, with the k3s ports open: TCP `2379`, `2380`, `6443`, `10250`, `10256`, and UDP `8472`. This replaces the old WSL setup, where WSL masked the firewall and NAT came from Windows.

## Guest side

Each guest's systemd-networkd matches its interface by MAC address and applies a static address, gateway, and DNS list from `network.nix`. Matching by MAC is stable across boots and interface naming changes; there is no DHCP handshake and no per-guest DNS or gateway override.

| Guest | IP | MAC |
| --- | --- | --- |
| `kube-1` | `10.0.0.11` | `02:00:00:00:00:11` |
| `kube-2` | `10.0.0.12` | `02:00:00:00:00:12` |
| `kube-3` | `10.0.0.13` | `02:00:00:00:00:13` |

Per-guest `homelab.vm` holds only IP, MAC, and resources. Do not add per-guest gateway, prefix, or DNS options back; changing `network.nix` should move the bridge and every guest together. Adding a guest means a unique IP and MAC and an entry in `homelab.guests`.

`just kubeconfig` and `nixos-rebuild --target-host` rely on guest names resolving on `homelab` itself via host `/etc/hosts`. They are not expected to resolve on your laptop. SSH to guests is root with the admin key; guest host keys are not verified by kubeconfig because they live in the persistent `/etc` volume and change on reset.

## Firewall boundary

The host is the only machine with a WAN-facing interface. Guests have no public addresses and no inbound path from the LAN beyond what the host forwards. Do not expose the k3s API, etcd, or kubelet ports on the WAN side. The cluster is intended for outbound image pulls, host comin's HTTPS poll to GitHub, and operator access from the host.

## Future NetBird

NetBird is a future overlay, not implemented yet. The intended shape is one NetBird client inside each microVM plus a piece of the self-hosted server spread across the microVMs, so the cluster can reach itself and selected peers without exposing k3s directly. The current scaffolding is the TUN-capable guest kernel and the clean isolated bridge.

Design constraints before adding it:

- **Do not hijack `10.0.0.0/24` or the k3s subnets.** The overlay must not claim the bridge subnet or the k3s service/pod CIDRs (defaults are `10.42.0.0/16` and `10.43.0.0/16`; confirm the configured values first). Use a non-overlapping overlay range, policy routing, and firewall rules so NetBird routes do not capture bridge, pod, service, or host NAT traffic.
- **Keep underlay and overlay separate.** Bridge traffic and NAT stay the underlay. If an overlay route disappears, k3s and SSH on the bridge should keep working; do not make the default route or API endpoint depend on NetBird.
- **Open only what the overlay needs.** WireGuard traffic needs a UDP port on the host or forwarded path if peers connect inbound; do not open etcd or the kubelet to the overlay. Keep host and guest firewalls enabled.
- **Plan for partial failure.** If every microVM runs a client and part of the server, a guest restart or host reboot takes its NetBird piece down too. Decide which pieces need redundancy across microVMs and which are acceptable to lose on a single-host outage. The single physical host remains a single failure domain either way.
- **Keep guest TUN.** The guest kernel includes TUN for this reason; do not drop it when changing guest kernel config.
