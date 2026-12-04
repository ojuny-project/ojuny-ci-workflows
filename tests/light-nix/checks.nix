{
  self,
  pkgs,
  system,
}:
let
  inherit (pkgs) lib;

  package = self.packages.${system}.ojuny-ci;
  app = self.apps.${system}.ci;
  systems = [
    "aarch64-linux"
    "x86_64-linux"
  ];
  sortedSystems = builtins.sort (a: b: a < b) systems;
  devShellInputs = self.devShells.${system}.default.nativeBuildInputs;

  mkEvalCheck =
    name: condition:
    pkgs.runCommand "check-${name}" { } ''
      ${if condition then "" else "echo 'check ${name} failed' >&2; exit 1"}
      touch $out
    '';

  mkScriptCheck =
    name: extraInputs: script:
    pkgs.runCommand "check-${name}" {
      nativeBuildInputs = [
        pkgs.coreutils
        pkgs.diffutils
        pkgs.findutils
        pkgs.gnugrep
      ]
      ++ extraInputs;
    } script;
in
{
  # INVENTORY: flake.1.1
  flake-1-1 = mkEvalCheck "flake-1-1" (
    builtins.attrNames self.packages == sortedSystems
    && builtins.attrNames self.apps == sortedSystems
    && builtins.attrNames self.checks == sortedSystems
    && builtins.attrNames self.devShells == sortedSystems
  );

  # INVENTORY: flake.1.2
  flake-1-2 = mkEvalCheck "flake-1-2" (
    builtins.all (
      s:
      self.packages.${s} ? default
      && self.apps.${s} ? default
      && self.checks.${s} ? default
      && self.apps.${s}.default ? program
      && self.apps.${s}.default.program != ""
    ) systems
  );

  # INVENTORY: flake.1.3
  flake-1-3 = mkEvalCheck "flake-1-3" (
    let
      packageDrv = self.packages.aarch64-linux.default.drvPath;
      checkDrv = self.checks.aarch64-linux.default.drvPath;
    in
    lib.hasPrefix "/nix/store/" packageDrv
    && lib.hasSuffix ".drv" packageDrv
    && lib.hasPrefix "/nix/store/" checkDrv
    && lib.hasSuffix ".drv" checkDrv
  );

  # INVENTORY: flake.1.4
  flake-1-4 = mkEvalCheck "flake-1-4" (
    !(self.packages ? aarch64-darwin)
    && !(self.apps ? aarch64-darwin)
    && !(self.checks ? aarch64-darwin)
    && !(self.devShells ? aarch64-darwin)
  );

  # INVENTORY: flake.2.2
  flake-2-2 = mkScriptCheck "flake-2-2" [ ] ''
    test -x ${package}/bin/ojuny-ci
    test -f ${package}/bin/.ojuny-ci-wrapped
    shebang="$(head -n1 ${package}/bin/.ojuny-ci-wrapped)"
    printf '%s\n' "$shebang" | grep -Eq '^#!/nix/store/[^/]+-python3-[^/]+/bin/python3(\.[0-9]+)?$'
    touch $out
  '';

  # INVENTORY: flake.3.1
  flake-3-1 = mkEvalCheck "flake-3-1" (
    self.packages.${system}.default.drvPath == self.packages.${system}.ojuny-ci.drvPath
  );

  # INVENTORY: flake.3.2
  flake-3-2 = mkEvalCheck "flake-3-2" (
    builtins.all (s: self.packages.${s}.default.drvPath == self.packages.${s}.ojuny-ci.drvPath) systems
  );

  # INVENTORY: flake.4.1
  flake-4-1 = mkEvalCheck "flake-4-1" (
    self.apps.${system}.ci.type == "app"
    && lib.hasPrefix "/nix/store/" self.apps.${system}.ci.program
    && lib.hasSuffix "/bin/ojuny-ci" self.apps.${system}.ci.program
  );

  # INVENTORY: flake.4.2
  flake-4-2 = mkEvalCheck "flake-4-2" (
    builtins.all (s: self.apps.${s}.default.program == self.apps.${s}.ci.program) systems
  );

  # INVENTORY: flake.4.3
  flake-4-3 = mkScriptCheck "flake-4-3" [ ] ''
    output="$(${app.program} --version)"
    test "$output" = "ojuny-ci 0.1.0"
    touch $out
  '';

  # INVENTORY: flake.5.2
  flake-5-2 = mkEvalCheck "flake-5-2" (
    self.checks.${system}.runner.drvPath == self.packages.${system}.ojuny-ci.drvPath
  );

  # INVENTORY: flake.8.1
  flake-8-1 = mkScriptCheck "flake-8-1" devShellInputs ''
    python3 --version | grep -Eq '^Python 3\.'
    touch $out
  '';

  # INVENTORY: flake.8.2
  flake-8-2 = mkScriptCheck "flake-8-2" devShellInputs ''
    pytest --version | grep -Eq '^pytest'
    touch $out
  '';

  # INVENTORY: flake.8.3
  flake-8-3 = mkScriptCheck "flake-8-3" devShellInputs ''
    if command -v ojuny-ci >/dev/null 2>&1; then
      echo "ojuny-ci is on the dev shell PATH" >&2
      exit 1
    fi
    touch $out
  '';

  # INVENTORY: flake.9.1
  flake-9-1 = mkScriptCheck "flake-9-1" [ ] ''
    test -f ${package}/share/ojuny-ci/repos.json
    test -r ${package}/share/ojuny-ci/repos.json
    echo present
    touch $out
  '';

  # INVENTORY: flake.9.2
  flake-9-2 = mkScriptCheck "flake-9-2" [ ] ''
    cmp ${package}/share/ojuny-ci/repos.json ${../../repos.json}
    touch $out
  '';

  # INVENTORY: flake.9.3
  flake-9-3 = mkScriptCheck "flake-9-3" [ ] ''
    diff <(cd ${../../schemas} && ls *.json) <(ls ${package}/share/ojuny-ci/schemas)
    test "$(find ${package}/share/ojuny-ci/schemas -maxdepth 1 -type f -name '*.json' | wc -l)" -eq 5
    touch $out
  '';

  # INVENTORY: flake.10.2
  flake-10-2 = mkEvalCheck "flake-10-2" (
    lib.hasInfix "python -m unittest discover -s tests -v" package.installCheckPhase
  );

  # INVENTORY: flake.10.4
  flake-10-4 = mkScriptCheck "flake-10-4" [ ] ''
    test -z "$(find ${package} \( -name 'test_*.py' -o -name fixtures \) -print)"
    touch $out
  '';

  # INVENTORY: cli.1.1
  cli-1-1 = mkScriptCheck "cli-1-1" [ ] ''
    matches="$(grep -c 'from ojuny_ci.cli import main' ${package}/bin/.ojuny-ci-wrapped || true)"
    test "$matches" -eq 1
    touch $out
  '';

  # INVENTORY: cli.1.2
  cli-1-2 = mkScriptCheck "cli-1-2" [ ] ''
    app_version="$(${package}/bin/ojuny-ci --version)"
    module_version="$(PYTHONPATH=${../../src} ${pkgs.python3}/bin/python3 -m ojuny_ci --version)"
    test "$app_version" = "ojuny-ci 0.1.0"
    test "$module_version" = "$app_version"
    touch $out
  '';

  # INVENTORY: reusable.2.4
  reusable-2-4 = mkScriptCheck "reusable-2-4" [ ] ''
    set +e
    ${app.program} run --tier slow --repo alpha --repos-file ${../../repos.json} >output 2>&1
    status=$?
    set -e
    test "$status" -eq 2
    grep -q "invalid choice: 'slow'" output
    touch $out
  '';

  # INVENTORY: matrix.5.3
  matrix-5-3 = mkEvalCheck "matrix-5-3" (builtins.attrNames self.packages == sortedSystems);

  # INVENTORY: covmatrix.4.2
  covmatrix-4-2 = mkEvalCheck "covmatrix-4-2" (
    builtins.all (name: self.checks.${system} ? ${name}) [
      "default"
      "runner"
      "schemas"
    ]
  );
}
