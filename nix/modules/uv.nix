_: {
  flake.nixosModules.uv = {pkgs, ...}: {
    users.users.aly.packages = [pkgs.uv];
  };
}
