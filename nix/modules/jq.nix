_: {
  flake.nixosModules.jq = {pkgs, ...}: {
    users.users.aly.packages = [pkgs.jq];
  };
}
