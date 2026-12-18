_: {
  flake.nixosModules.opencode = {pkgs, ...}: {
    users.users.aly.packages = [pkgs.opencode];
  };
}
