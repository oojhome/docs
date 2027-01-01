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

The built site is exposed as the default package (also `packages.site`) in `result/`. `flake.lock` pins Nixpkgs, which provides Zensical; there is no separate Zensical input. The build runs `zensical build --clean --strict`, so warnings fail the build. The dev shell provides `zensical` and `nix fmt` formats the flake. Pushes to `main` deploy via `.github/workflows/docs.yml`.

To add a page, create a Markdown file under `docs/` and add it to the `nav` list in `zensical.toml`.
