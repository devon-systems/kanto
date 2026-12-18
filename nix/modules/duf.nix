_: {
  flake.nixosModules.duf = {pkgs, ...}: {
    users.users.aly.packages = [pkgs.duf];
  };
}
