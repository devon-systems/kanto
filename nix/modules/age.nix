_: {
  flake.nixosModules.age = {pkgs, ...}: {
    users.users.aly.packages = [pkgs.age];
  };
}
