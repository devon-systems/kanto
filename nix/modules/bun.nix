_: {
  flake.nixosModules.bun = {pkgs, ...}: {
    users.users.aly.packages = [pkgs.bun];
  };
}
