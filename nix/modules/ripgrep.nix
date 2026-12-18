_: {
  flake.nixosModules.ripgrep = {pkgs, ...}: {
    users.users.aly.packages = [pkgs.ripgrep];
  };
}
