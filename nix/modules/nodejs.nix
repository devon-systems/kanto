_: {
  flake.nixosModules.nodejs = {pkgs, ...}: {
    users.users.aly.packages = [pkgs.nodejs];
  };
}
