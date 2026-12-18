_: {
  flake.nixosModules.dust = {pkgs, ...}: {
    users.users.aly.packages = [pkgs.dust];
  };
}
