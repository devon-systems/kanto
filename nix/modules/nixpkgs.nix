{sharedPackageSets, ...}: {
  flake.nixosModules.nixpkgs = {
    nixpkgs.pkgs = sharedPackageSets.x86_64-linux;
  };
}
