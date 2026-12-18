_: {
  flake.nixosModules.imagemagick = {pkgs, ...}: {
    users.users.aly.packages = [pkgs.imagemagick];
  };
}
