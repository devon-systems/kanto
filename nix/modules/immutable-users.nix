_: {
  flake.nixosModules.immutableUsers = {
    users.mutableUsers = false;
  };
}
