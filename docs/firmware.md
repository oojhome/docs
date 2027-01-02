# Firmware

The supported router is the Xiaomi AX3000T running OpenWrt. The previous Linksys MX2000 target is deprecated. The OpenWrt image is built in `gitops` with `nix-openwrt-imagebuilder` (`mediatek/filogic`, profile `xiaomi_mi-router-ax3000t`) and published as GitHub Releases.

## Why this shape

The image definition lives in `gitops` because it uses the same `nixpkgs` and `nix-openwrt-imagebuilder` flake inputs as the rest of the infra. There is no separate images repo and no GHCR for firmware: router firmware is a release asset consumed by a person or an update script over SSH, not a container image. Keeping it in `gitops` avoids another flake and lockfile drifting from the infrastructure inputs.

Releases are versioned GitHub Releases tagged `firmware-v*` with a `SHA256SUMS` asset, so a download can be verified and an older build can be fetched again. Public firmware images never contain WiFi PSKs, admin passwords, keys, or other secrets. Configure WiFi and credentials on the router after flashing, or keep them in a private config outside this repo.

## Build and release

OpenWrt package evaluation hits IFD in `nix-openwrt-imagebuilder` on Linux, so `just check` and the general CI check workflow skip evaluating the OpenWrt package. Building it directly still works:

```sh
nix develop
just build openwrt-ax3000t
```

The firmware workflow, `.github/workflows/firmware.yml`, builds the image on pull requests and pushes to `main`, and publishes a versioned GitHub Release when a `firmware-v*` tag is pushed. Release assets include the image and `SHA256SUMS`. All builds run on GitHub-hosted runners; there is no self-hosted runner and no Cachix or Attic cache.

## Initial flash

The first flash from stock Xiaomi firmware is manual and depends on the AX3000T hardware and stock firmware variant. Download the release image and `SHA256SUMS`, verify the checksum locally, and follow the OpenWrt device page instructions for your exact variant. Do not assume the initial flash or stock recovery procedure is the same across variants.

The repo does not automate the stock-to-OpenWrt flash. A failed first flash can leave the router unreachable, so keep the stock recovery method for the variant available before starting. There is no Ventoy or installer ISO involved, and no automatic first-flash tooling.

## Updates

After OpenWrt is installed and SSH access is working, updates are a deliberate command:

```sh
nix develop
just update-router
```

`just update-router` runs `scripts/update-router.sh`, which verifies the image checksum and runs `sysupgrade` over SSH. You stay in control of when the router reboots and its network drops; the update is not pushed by comin, CI, or a tag.

Automatic router deployment is deferred. The router is the network edge: a bad automated push can cut off the very access needed to fix it, and OpenWrt upgrades can reset or migrate configuration. A command that verifies checksums and shows output is the right amount of automation for now. If automatic updates are added later, they should keep a known-good image and a manual recovery path.

## Notes and recovery

- Verify `SHA256SUMS` before flashing; do not flash a truncated or unverified download.
- Keep a copy of a known-good firmware image and the router configuration export off the router.
- OpenWrt `sysupgrade` behavior and config retention depend on the image and options; check what the update script preserves before depending on it.
- There is no tested in-repo unbrick runbook. Recovery from a bad flash is variant-specific and may require stock recovery tools, so keep those handy alongside the stock firmware.
- The Linksys MX2000 image is deprecated and kept only in history; do not treat it as a supported target.
