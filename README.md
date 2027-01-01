# oojhome docs

Documentation site for the `oojhome` homelab, built with [Zensical](https://zensical.org/) and published to GitHub Pages.

## Preview locally

```sh
nix develop
zensical serve
```

Then open <http://localhost:8000>.

## Build

```sh
nix build
```

The built site is exposed as the `site` package in `result/`. The flake pins Nixpkgs and Zensical in `flake.lock`; the dev shell provides `zensical` and `nix fmt` formats the flake. Pushes to `main` deploy via `.github/workflows/docs.yml`.
