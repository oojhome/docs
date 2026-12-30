# oojhome docs

Documentation site for the `oojhome` homelab, built with [Zensical](https://zensical.org/) and published to GitHub Pages.

## Preview locally

```sh
python3 -m venv .venv
. .venv/bin/activate
pip install zensical
zensical serve
```

Then open <http://localhost:8000>.

## Build

```sh
zensical build --clean
```

The site is built from `docs/` into `site/`. Pushes to `main` deploy via `.github/workflows/docs.yml`.
