{self, ...}: let
  alyKeys = self.lib.keyFiles "aly";
in {
  flake.nixosModules.authorizedKeys.users.users = {
    aly.openssh.authorizedKeys.keyFiles = alyKeys;
    root.openssh.authorizedKeys.keyFiles = alyKeys;
  };
}
