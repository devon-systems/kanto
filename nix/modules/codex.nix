_: {
  flake.nixosModules.codex = {pkgs, ...}: {
    users.users.aly.packages = [pkgs.codex];
  };
}
