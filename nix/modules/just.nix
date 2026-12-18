_: {
  flake.nixosModules.just = {pkgs, ...}: {
    users.users.aly.packages = [pkgs.just];
  };
}
