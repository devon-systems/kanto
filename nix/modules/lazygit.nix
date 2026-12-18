_: {
  flake.nixosModules.lazygit = {pkgs, ...}: {
    users.users.aly.packages = [pkgs.lazygit];
  };
}
