{
  description = "Ojuny CI runner and shared workflows";

  inputs.nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";

  outputs =
    { self, nixpkgs }:
    let
      systems = [
        "x86_64-linux"
        "aarch64-linux"
      ];

      forAllSystems = nixpkgs.lib.genAttrs systems;
    in
    {
      packages = forAllSystems (
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
          python = pkgs.python3;
        in
        {
          ojuny-ci = python.pkgs.buildPythonApplication {
            pname = "ojuny-ci";
            version = "0.1.0";
            pyproject = true;
            src = ./.;
            build-system = [ python.pkgs.setuptools ];
            preCheck = ''
              export PYTHONPATH="$PWD/src"
            '';
            checkPhase = ''
              python -m unittest discover -s tests -v
            '';
            postInstall = ''
              mkdir -p $out/share/ojuny-ci/schemas
              install -Dm644 repos.json $out/share/ojuny-ci/repos.json
              install -Dm644 schemas/*.json $out/share/ojuny-ci/schemas/
            '';
          };

          default = self.packages.${system}.ojuny-ci;
        }
      );

      apps = forAllSystems (system: {
        ci = {
          type = "app";
          program = "${self.packages.${system}.ojuny-ci}/bin/ojuny-ci";
        };
        default = self.apps.${system}.ci;
      });

      checks = forAllSystems (
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
        in
        {
          runner = self.packages.${system}.ojuny-ci;

          schemas = pkgs.runCommand "check-schemas" {
            nativeBuildInputs = [ pkgs.python3 ];
          } ''
            cd ${./.}
            python3 -m unittest tests.test_schemas -v
            touch $out
          '';

          default = pkgs.runCommand "check-ojuny-ci" { } ''
            echo ${self.checks.${system}.runner} >/dev/null
            echo ${self.checks.${system}.schemas} >/dev/null
            touch $out
          '';

          compiler-builder = pkgs.runCommand "check-compiler-builder" {
            nativeBuildInputs = [
              pkgs.bash
              pkgs.python3
            ];
          } ''
            cd ${./.}
            python3 tests/compiler-builder/test_compiler_builder.py -v
            touch $out
          '';

          hydra-jobs =
            assert builtins.attrNames self.hydraJobs == [ "x86_64-linux" ];
            assert self.hydraJobs.x86_64-linux ? full;
            pkgs.runCommand "check-hydra-jobs" { } ''
              touch $out
            '';
        }
        // (import ./tests/light-nix/checks.nix { inherit self pkgs system; })
      );

      devShells = forAllSystems (system: {
        default = nixpkgs.legacyPackages.${system}.mkShell {
          packages = [
            nixpkgs.legacyPackages.${system}.python3
            nixpkgs.legacyPackages.${system}.python3Packages.pytest
          ];
        };
      });

      hydraJobs =
        let
          pkgs = nixpkgs.legacyPackages.x86_64-linux;
          lib = nixpkgs.lib;
          hydraPackages = lib.filterAttrs (_: lib.isDerivation) self.packages.x86_64-linux;
          hydraToplevels =
            lib.mapAttrs'
              (name: configuration: lib.nameValuePair "system-${name}" configuration.config.system.build.toplevel)
              (
                lib.filterAttrs (
                  _: configuration:
                  (configuration.pkgs.stdenv.hostPlatform.system or null) == "x86_64-linux"
                  && configuration.config.system.build ? toplevel
                ) (self.nixosConfigurations or { })
              );
        in
        {
          x86_64-linux =
            hydraPackages
            // hydraToplevels
            // {
              full = pkgs.linkFarm "ojuny-ci-workflows-full" (
                lib.mapAttrsToList (name: path: { inherit name path; }) (hydraPackages // hydraToplevels)
              );
              checks = self.checks.x86_64-linux;
            };
        };
    };
}
