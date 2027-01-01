{
  description = "oojhome documentation site";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs =
    { self, nixpkgs }:
    let
      system = "x86_64-linux";
      pkgs = nixpkgs.legacyPackages.${system};

      site = pkgs.stdenvNoCC.mkDerivation {
        pname = "oojhome-docs";
        version = "0.1.0";

        src = pkgs.lib.fileset.toSource {
          root = ./.;
          fileset = pkgs.lib.fileset.unions [
            ./docs
            ./zensical.toml
          ];
        };

        nativeBuildInputs = [ pkgs.zensical ];

        buildPhase = ''
          runHook preBuild
          export HOME="$TMPDIR"
          zensical build --clean --strict
          runHook postBuild
        '';

        installPhase = ''
          runHook preInstall
          mkdir -p "$out"
          cp -r site/. "$out/"
          runHook postInstall
        '';
      };
    in
    {
      packages.${system} = {
        default = site;
        site = site;
      };

      checks.${system}.site = site;

      devShells.${system}.default = pkgs.mkShell {
        packages = [ pkgs.zensical ];
      };

      formatter.${system} = pkgs.nixfmt-tree;
    };
}
