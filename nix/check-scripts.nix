_: {
  perSystem = {
    lib,
    pkgs,
    ...
  }: let
    source = lib.fileset.toSource {
      root = ../.;
      fileset = lib.fileset.unions [
        ./modules/_halogen.py
        ./modules/comfyui/_fetch-models.py
        ../scripts/ci-paths.py
        ../scripts/ci-plan.py
        ../scripts/tests/test_fetch_models.py
        ../scripts/tests/test_kanto_scripts.py
      ];
    };
  in {
    checks.kanto-scripts =
      pkgs.runCommand "kanto-scripts-tests" {
        nativeBuildInputs = [pkgs.python3];
      } ''
        python3 -m unittest discover -s ${source}/scripts/tests -p 'test_fetch_models.py' -v
        python3 -m unittest discover -s ${source}/scripts/tests -p 'test_kanto_scripts.py' -v
        touch "$out"
      '';
  };
}
