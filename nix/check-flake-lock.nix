{inputs, ...}: {
  perSystem = {
    lib,
    pkgs,
    ...
  }: {
    checks.flake-lock-hygiene = inputs.dvnpkgs.lib.hygiene.mkFlakeLockCheck {
      inherit inputs lib pkgs;
      flakeLockPath = ../flake.lock;
      standaloneCachedInputs = [
        "determinate"
        "dvnpkgs"
        "lanzaboote"
        "nix-amd-ai"
      ];
    };
  };
}
