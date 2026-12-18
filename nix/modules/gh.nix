_: {
  flake.nixosModules.gh = {pkgs, ...}: {
    users.users.aly.packages = [pkgs.gh];
  };
}
